import Foundation
import Security

/// Stores one locally imported identity in this device's Keychain only.
///
/// The validated three-part identity is kept in a single Keychain item so a replacement is one
/// atomic update: an invalid file or a failed Keychain write leaves the previous identity usable.
/// The legacy three-item layout and the bundled resources remain readable for existing installs.
enum AccessoryIdentityStore {
    private static let service = "local.tds.carkit.mfi-identity"
    private static let chainAccount = "certificate-chain"
    private static let leafAccount = "leaf-certificate"
    private static let identityAccount = "identity-bundle"
    private static let keyTag = Data("local.tds.carkit.mfi-identity.private-key".utf8)
    private static let maximumIdentityFileSize = 65_536
    private static let expectedFileNames: Set<String> = ["certificate.p7b", "leaf.cer", "private.x963"]

    static func load() throws -> AccessoryIdentity {
        if let stored = try readDataIfPresent(account: identityAccount) {
            return try decodeStoredIdentity(stored)
        }
        return try loadLegacy()
    }

    /// Loads an MFi identity bundled inside the app (certificate.p7b, leaf.cer, private.x963).
    /// Used so a sideloaded build works without a per-device import step.
    static func loadFromBundle() throws -> AccessoryIdentity {
        guard let urls = bundledIdentityURLs() else { throw StoreError.identityMissing }
        let chain = try readBounded(urls.chain)
        let leaf = try readBounded(urls.leaf)
        var keyData = try readBounded(urls.key)
        defer { keyData.resetBytes(in: 0..<keyData.count) }
        return try AccessoryIdentity(certificateChain: chain, leafCertificate: leaf, privateKeyX963: keyData)
    }

    static func hasBundledIdentity() -> Bool { bundledIdentityURLs() != nil }

    /// Any imported item, even one that no longer passes the self-check, still needs removal.
    static func hasStoredIdentity() -> Bool {
        itemExists(dataQuery(account: identityAccount)) || itemExists(dataQuery(account: chainAccount))
            || itemExists(dataQuery(account: leafAccount)) || itemExists(privateKeyQuery())
    }

    static func storedIdentityIsUsable() -> Bool { (try? load()) != nil }

    /// Imports the three files chosen in the Files picker. Reads are security scoped and bounded;
    /// the sources are never copied, moved or modified.
    static func importIdentity(from urls: [URL]) throws -> AccessoryIdentity {
        let matched = try matchIdentityFiles(urls)
        let chain = try readIdentityFile(matched.chain)
        let leaf = try readIdentityFile(matched.leaf)
        var keyData = try readIdentityFile(matched.key)
        defer { keyData.resetBytes(in: 0..<keyData.count) }
        return try importIdentity(chain: chain, leaf: leaf, privateKeyX963: keyData)
    }

    /// Keeps the legacy --import-mfi-identity Documents/IdentityImport flow working.
    static func importFromDocuments() throws -> AccessoryIdentity {
        let directory = try stagingDirectory()
        let chainURL = directory.appendingPathComponent("certificate.p7b")
        let leafURL = directory.appendingPathComponent("leaf.cer")
        let keyURL = directory.appendingPathComponent("private.x963")
        // Best effort only for the staged key on failure; unrelated files stay untouched.
        defer { try? FileManager.default.removeItem(at: keyURL) }
        let chain = try readBounded(chainURL)
        let leaf = try readBounded(leafURL)
        var keyData = try readBounded(keyURL)
        defer { keyData.resetBytes(in: 0..<keyData.count) }
        let identity = try importIdentity(chain: chain, leaf: leaf, privateKeyX963: keyData)
        for url in [chainURL, leafURL, keyURL] { try? FileManager.default.removeItem(at: url) }
        return identity
    }

    /// Removes what this app imported from the Keychain. Bundled resources are never touched.
    static func removeImportedIdentity() throws {
        var firstError: Error?
        for query in [dataQuery(account: identityAccount), dataQuery(account: chainAccount),
                      dataQuery(account: leafAccount), privateKeyQuery()] {
            do { try deleteItem(query) } catch { if firstError == nil { firstError = error } }
        }
        if let firstError { throw firstError }
    }

    // MARK: - Validation and storage

    private static func importIdentity(chain: Data, leaf: Data, privateKeyX963: Data) throws -> AccessoryIdentity {
        // The self-check signs a challenge with the imported key and verifies it with the leaf key.
        let identity = try AccessoryIdentity(certificateChain: chain, leafCertificate: leaf,
                                             privateKeyX963: privateKeyX963)
        try verifyCertificateBundle(chain, contains: leaf)
        try storeIdentity(chain: chain, leaf: leaf, privateKeyX963: privateKeyX963)
        return identity
    }

    /// One generic-password item holds the whole validated identity, so replacement is atomic.
    private static func storeIdentity(chain: Data, leaf: Data, privateKeyX963: Data) throws {
        let propertyList: [String: Data] = ["chain": chain, "leaf": leaf, "key": privateKeyX963]
        let payload = try PropertyListSerialization.data(fromPropertyList: propertyList, format: .binary, options: 0)
        let base = dataQuery(account: identityAccount)
        // The item is always created with this-device-only accessibility; updates only replace data.
        let updates: [CFString: Any] = [kSecValueData: payload]
        let status = SecItemUpdate(base as CFDictionary, updates as CFDictionary)
        if status == errSecItemNotFound {
            var query = base
            query[kSecValueData] = payload
            query[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            try requireSuccess(SecItemAdd(query as CFDictionary, nil))
        } else {
            try requireSuccess(status)
        }
        // The new item now takes precedence; clean up the superseded three-item layout.
        for account in [chainAccount, leafAccount] {
            SecItemDelete(dataQuery(account: account) as CFDictionary)
        }
        SecItemDelete(privateKeyQuery() as CFDictionary)
    }

    private static func decodeStoredIdentity(_ payload: Data) throws -> AccessoryIdentity {
        guard let propertyList = try? PropertyListSerialization.propertyList(from: payload, format: nil),
              let stored = propertyList as? [String: Any],
              let chain = stored["chain"] as? Data,
              let leaf = stored["leaf"] as? Data,
              let key = stored["key"] as? Data else {
            throw StoreError.invalidStoredIdentity
        }
        var keyData = key
        defer { keyData.resetBytes(in: 0..<keyData.count) }
        guard let identity = try? AccessoryIdentity(certificateChain: chain, leafCertificate: leaf,
                                                    privateKeyX963: keyData) else {
            throw StoreError.invalidStoredIdentity
        }
        return identity
    }

    private static func loadLegacy() throws -> AccessoryIdentity {
        let chain = try readData(account: chainAccount)
        let leaf = try readData(account: leafAccount)
        let key = try readPrivateKey()
        return try AccessoryIdentity(certificateChain: chain, leafCertificate: leaf, privateKey: key)
    }

    /// Checks that certificate.p7b is a well-formed DER PKCS#7 signed-data bundle containing the
    /// selected leaf certificate. This is a local plausibility check, not MFi server authorization.
    private static func verifyCertificateBundle(_ bundle: Data, contains leaf: Data) throws {
        guard let total = derSequenceLength(bundle), total <= bundle.count else {
            throw StoreError.invalidCertificateBundle
        }
        let trailingWhitespace: [UInt8] = [0x00, 0x09, 0x0A, 0x0D, 0x20]
        guard bundle.dropFirst(total).allSatisfy({ trailingWhitespace.contains($0) }) else {
            throw StoreError.invalidCertificateBundle
        }
        guard let certificate = SecCertificateCreateWithData(nil, leaf as CFData),
              SecCertificateCopyData(certificate) as Data == leaf,
              bundle.range(of: leaf) != nil else {
            throw StoreError.leafNotInBundle
        }
        // 1.2.840.113549.1.7.2 id-signedData: certs-only .p7b bundles carry this OID.
        let signedDataOID = Data([0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x07, 0x02])
        guard bundle.range(of: signedDataOID) != nil else {
            throw StoreError.invalidCertificateBundle
        }
    }

    /// Total byte length of an outer DER SEQUENCE (header plus content), if well formed.
    private static func derSequenceLength(_ data: Data) -> Int? {
        let header = [UInt8](data.prefix(6))
        guard header.count >= 2, header[0] == 0x30 else { return nil }
        if header[1] < 0x80 { return 2 + Int(header[1]) }
        let byteCount = Int(header[1] & 0x7F)
        guard byteCount > 0, byteCount <= 4, header.count >= 2 + byteCount else { return nil }
        var contentLength = 0
        for byte in header[2..<(2 + byteCount)] {
            contentLength = (contentLength << 8) | Int(byte)
        }
        guard contentLength > 0 else { return nil }
        return 2 + byteCount + contentLength
    }

    // MARK: - Picked files

    private static func matchIdentityFiles(_ urls: [URL]) throws -> (chain: URL, leaf: URL, key: URL) {
        var matched: [String: URL] = [:]
        for url in urls {
            let name = url.lastPathComponent.lowercased()
            guard expectedFileNames.contains(name) else {
                throw StoreError.unexpectedFile(url.lastPathComponent)
            }
            guard matched[name] == nil else {
                throw StoreError.duplicateFile(url.lastPathComponent)
            }
            matched[name] = url
        }
        guard matched.count == expectedFileNames.count,
              let chain = matched["certificate.p7b"],
              let leaf = matched["leaf.cer"],
              let key = matched["private.x963"] else {
            throw StoreError.expectedFiles
        }
        return (chain, leaf, key)
    }

    private static func readIdentityFile(_ url: URL) throws -> Data {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        return try readBounded(url)
    }

    private static func bundledIdentityURLs() -> (chain: URL, leaf: URL, key: URL)? {
        guard let chain = Bundle.main.url(forResource: "certificate", withExtension: "p7b"),
              let leaf = Bundle.main.url(forResource: "leaf", withExtension: "cer"),
              let key = Bundle.main.url(forResource: "private", withExtension: "x963") else {
            return nil
        }
        return (chain, leaf, key)
    }

    private static func stagingDirectory() throws -> URL {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            throw StoreError.documentsUnavailable
        }
        return documents.appendingPathComponent("IdentityImport", isDirectory: true)
    }

    private static func readBounded(_ url: URL) throws -> Data {
        let name = url.lastPathComponent
        if let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]) {
            if values.isRegularFile == false { throw StoreError.invalidIdentityFile(name) }
            if let size = values.fileSize, size <= 0 || size > maximumIdentityFileSize {
                throw StoreError.invalidIdentityFile(name)
            }
        }
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            throw StoreError.unreadableIdentityFile(name)
        }
        defer { try? handle.close() }
        let data: Data
        do {
            data = try handle.read(upToCount: maximumIdentityFileSize + 1) ?? Data()
        } catch {
            throw StoreError.unreadableIdentityFile(name)
        }
        guard !data.isEmpty, data.count <= maximumIdentityFileSize else {
            throw StoreError.invalidIdentityFile(name)
        }
        return data
    }

    // MARK: - Keychain

    private static func readPrivateKey() throws -> SecKey {
        var query = privateKeyQuery()
        query[kSecReturnRef] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        guard status != errSecItemNotFound else { throw StoreError.identityMissing }
        try requireSuccess(status)
        guard let key = value as! SecKey? else { throw StoreError.invalidPrivateKey }
        return key
    }

    private static func readData(account: String) throws -> Data {
        var query = dataQuery(account: account)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        guard status != errSecItemNotFound else { throw StoreError.identityMissing }
        try requireSuccess(status)
        guard let data = value as? Data else { throw StoreError.invalidStoredIdentity }
        return data
    }

    private static func readDataIfPresent(account: String) throws -> Data? {
        var query = dataQuery(account: account)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        try requireSuccess(status)
        guard let data = value as? Data else { throw StoreError.invalidStoredIdentity }
        return data
    }

    private static func itemExists(_ query: [CFString: Any]) -> Bool {
        var query = query
        query[kSecMatchLimit] = kSecMatchLimitOne
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    private static func deleteItem(_ query: [CFString: Any]) throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw StoreError.keychain(status)
        }
    }

    private static func privateKeyQuery() -> [CFString: Any] {
        [
            kSecClass: kSecClassKey,
            kSecAttrApplicationTag: keyTag,
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate
        ]
    }

    private static func dataQuery(account: String) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account
        ]
    }

    private static func requireSuccess(_ status: OSStatus) throws {
        guard status == errSecSuccess else { throw StoreError.keychain(status) }
    }

    private enum StoreError: LocalizedError {
        case documentsUnavailable
        case identityMissing
        case invalidIdentityFile(String)
        case unreadableIdentityFile(String)
        case unexpectedFile(String)
        case duplicateFile(String)
        case expectedFiles
        case invalidCertificateBundle
        case leafNotInBundle
        case invalidPrivateKey
        case invalidStoredIdentity
        case keychain(OSStatus)

        var errorDescription: String? {
            switch self {
            case .documentsUnavailable: return CWL("App 的 Documents 目录不可用")
            case .identityMissing: return CWL("Keychain 中未存储 MFi 身份")
            case .invalidIdentityFile(let name): return CWL("身份文件缺失或无效：{1}", [String(describing: name)])
            case .unreadableIdentityFile(let name): return CWL("无法读取身份文件：{1}", [String(describing: name)])
            case .unexpectedFile(let name): return CWL("多选了不需要的文件：{1}", [String(describing: name)])
            case .duplicateFile(let name): return CWL("同一个文件被选择了多次：{1}", [String(describing: name)])
            case .expectedFiles: return CWL("请一次选择 certificate.p7b、leaf.cer 和 private.x963 三个文件")
            case .invalidCertificateBundle: return CWL("certificate.p7b 未通过本地的 PKCS#7 结构检查")
            case .leafNotInBundle: return CWL("certificate.p7b 未通过本地检查：未找到所选的 leaf.cer")
            case .invalidPrivateKey: return CWL("导入的 P-256 私钥无效")
            case .invalidStoredIdentity: return CWL("已存储的 MFi 身份无效")
            case .keychain(let status):
                return (SecCopyErrorMessageString(status, nil) as String?) ?? CWL("Keychain 错误 {1}", [String(describing: status)])
            }
        }
    }
}
