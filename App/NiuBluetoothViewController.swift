import CoreBluetooth
import UIKit

private enum NiuBLENotificationPhase: Equatable {
    case off
    case subscribing
    case listening
    case stopping
    case stopped
    case timedOut
    case error(String)
}

/// Explicitly injected, already-authorized navigation provider. There is no
/// default implementation in this app; it must describe the live peer/epoch and
/// encode only semantic navigation messages.
protocol NiuBLEAuthorizedNavigationProvider: AnyObject {
    var isReady: Bool { get }
    var peerUUID: UUID { get }
    var connectionEpoch: Int { get }
    var protocolVersion: Int { get }
    var mtu: Int { get }
    func encodeNavigationMessage(_ message: NiuBLEProjectionMessage) throws -> Data
    func receiveNavigationNotification(_ data: Data)
}

enum NiuBLEAuthorizedNavigationError: Error, Equatable {
    case noProvider
    case notListening
    case notReady
    case notAuthorized
    case transportClosed
}

private enum NiuBLECoreBluetoothNavigationChannelError: Error, Equatable {
    case notReady
    case busy
    case invalidFrame
    case invalidated
}

/// One bound CoreBluetooth write channel. It is created only for an explicitly
/// injected provider, validates the live peer/epoch/role on every call, and
/// completes exactly one outstanding `.withResponse` write.
private final class NiuBLECoreBluetoothNavigationChannel: NiuBLEProjectionNavigationChannel {
    let peripheral: CBPeripheral
    let characteristic: CBCharacteristic
    let provider: NiuBLEAuthorizedNavigationProvider
    let epoch: Int

    private let generation: UInt32
    private let validation: () -> Bool
    private var pendingCompletion: ((Result<Void, Error>) -> Void)?
    private var closed = false

    init(peripheral: CBPeripheral,
         characteristic: CBCharacteristic,
         provider: NiuBLEAuthorizedNavigationProvider,
         epoch: Int,
         generation: UInt32,
         validation: @escaping () -> Bool) {
        self.peripheral = peripheral
        self.characteristic = characteristic
        self.provider = provider
        self.epoch = epoch
        self.generation = generation
        self.validation = validation
    }

    var connectionGeneration: UInt32 { generation }
    var isReady: Bool { !closed && validation() }
    var protocolVersion: Int { provider.protocolVersion }
    var mtu: Int { provider.mtu }

    var maximumWriteLength: Int {
        guard isReady else { return 0 }
        return peripheral.maximumWriteValueLength(for: .withResponse)
    }

    func encodeNavigationFrame(_ message: NiuBLEProjectionMessage) throws -> Data {
        guard isReady else {
            throw NiuBLECoreBluetoothNavigationChannelError.notReady
        }
        return try provider.encodeNavigationMessage(message)
    }

    func writeNavigationFrame(_ frame: Data,
                              completion: @escaping (Result<Void, Error>) -> Void) {
        precondition(Thread.isMainThread)
        guard isReady else {
            completion(.failure(NiuBLECoreBluetoothNavigationChannelError.notReady))
            return
        }
        guard pendingCompletion == nil else {
            completion(.failure(NiuBLECoreBluetoothNavigationChannelError.busy))
            return
        }
        let limit = peripheral.maximumWriteValueLength(for: .withResponse)
        guard limit > 0, !frame.isEmpty, frame.count <= limit,
              characteristic.properties.contains(.write) else {
            completion(.failure(NiuBLECoreBluetoothNavigationChannelError.invalidFrame))
            return
        }
        pendingCompletion = completion
        peripheral.writeValue(frame, for: characteristic, type: .withResponse)
    }

    func didWriteValue(for characteristic: CBCharacteristic, error: Error?) {
        precondition(Thread.isMainThread)
        guard characteristic === self.characteristic,
              let completion = pendingCompletion else { return }
        pendingCompletion = nil
        if let error {
            completion(.failure(error))
            return
        }
        guard isReady else {
            completion(.failure(NiuBLECoreBluetoothNavigationChannelError.invalidated))
            return
        }
        completion(.success(()))
    }

    func invalidate() {
        precondition(Thread.isMainThread)
        closed = true
        guard let completion = pendingCompletion else { return }
        pendingCompletion = nil
        completion(.failure(NiuBLECoreBluetoothNavigationChannelError.invalidated))
    }
}

/// Foreground-only NIU Bluetooth browser.
///
/// It scans, connects and discovers GATT services. After an exact NIU service and
/// both characteristics are found, the user may explicitly enable or disable
/// notifications. The reviewed UI never writes or authenticates. An internal,
/// explicitly injected authorized provider may use a bound write adapter; no
/// default provider exists and an active notification is not a business session.
final class NiuBluetoothViewController: UIViewController, CBCentralManagerDelegate, CBPeripheralDelegate {
    /// Which entry opened the page. Diagnostics keeps the scan flow first; the experiment page
    /// leads with the offline preview and Bluetooth parameters. Neither mode auto-scans or sends.
    enum PresentationMode: Equatable {
        case diagnostics
        case projectionExperiment
    }
    var presentationMode: PresentationMode = .diagnostics

    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private let statusLabel = UILabel()
    private let noticeLabel = UILabel()
    private let scanButton = UIButton(type: .system)
    private let disconnectButton = UIButton(type: .system)
    private let settingsButton = UIButton(type: .system)
    private let devicesStack = UIStackView()
    private let servicesStack = UIStackView()
    private let characteristicsStack = UIStackView()
    private let radioDetailsLabel = UILabel()
    private let niuSummaryLabel = UILabel()
    private let previewStack = UIStackView()
    private let loopbackButton = UIButton(type: .system)
    private let loopbackStatusLabel = UILabel()
    private let localDashboardStatusLabel = UILabel()
    private let localDashboardGuidanceLabel = UILabel()
    private let localCapabilityControl = UISegmentedControl(items: NiuLocalCapability.allCases.map { $0.title })
    private let rememberDashboardButton = UIButton(type: .system)
    private let forgetDashboardButton = UIButton(type: .system)
    private let notificationStatusLabel = UILabel()
    private let notificationButton = UIButton(type: .system)

    private var central: CBCentralManager?
    private var scanWorkItem: DispatchWorkItem?
    private var connectWorkItem: DispatchWorkItem?
    private var discoveryWorkItem: DispatchWorkItem?
    private var characteristicWorkItem: DispatchWorkItem?
    private var backgroundObserver: NSObjectProtocol?
    private var pendingScanRequest = false
    private var isScanning = false
    private var isDisposed = false
    private var connectionEpoch = 0

    private var discoveredOrder: [UUID] = []
    private var discoveredPeripherals: [UUID: CBPeripheral] = [:]
    private var discoveredNames: [UUID: String] = [:]
    private var discoveredRSSI: [UUID: Int] = [:]

    private var connectingPeripheral: CBPeripheral?
    private var connectedPeripheral: CBPeripheral?
    private var selectedService: CBService?
    private var characteristics: [CBCharacteristic] = []
    private var niuMatch: NiuBluetoothServiceMatch?
    private var characteristicPairStatus: NiuBluetoothCharacteristicPairStatus = .notChecked
    private var inferredProtocolVersion: Int?
    private var controllerPhase: NiuBLEControllerPhase = .idle
    private var settings = NiuBluetoothSettings.load()
    private var isShowingSettings = false
    private var activeScanDeviceLimit = NiuBluetoothSettings().maximumDevices
    private var previewFirstJPEGData: Data?
    private var previewGeneration = 0
    private var isLoopbackRunning = false
    private var localProfile = NiuLocalDashboardProfile.load()
    private var pendingLocalCapability: NiuLocalCapability = .unknown
    private var connectedDeviceHash: String?

    private var roleResolution: NiuBLECharacteristicRoleResolution = .notChecked
    private var notifyCharacteristic: CBCharacteristic?
    private var transmitCharacteristic: CBCharacteristic?
    private var notificationPhase: NiuBLENotificationPhase = .off
    private var notificationPacketCount = 0
    private var notificationByteCount = 0
    private var notificationWorkItem: DispatchWorkItem?
    private var notificationRequestGeneration = 0
    private var notificationEpoch = 0

    private var navigationProvider: NiuBLEAuthorizedNavigationProvider?
    private var navigationProviderEpoch: Int?
    private var navigationChannel: NiuBLECoreBluetoothNavigationChannel?
    private var navigationTransport: NiuBLEProjectionNavigationTransport?
    private var navigationGeneration: UInt32 = 0

    private var maximumDevices: Int { activeScanDeviceLimit }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = presentationMode == .projectionExperiment ? CWL("蓝牙投屏（实验）") : CWL("蓝牙连接与调试")
        view.backgroundColor = .systemBackground
        settings = NiuBluetoothSettings.load()
        activeScanDeviceLimit = settings.maximumDevices
        buildLayout()
        buildOfflinePreview()
        updateLocalDashboardUI()
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.suspendForBackground()
        }
        setStatus(CWL("尚未开始扫描。点击“扫描附近蓝牙设备”后才会创建蓝牙管理器。"))
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadSettingsAfterSettingsPage()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        reloadSettingsAfterSettingsPage()
    }

    private func reloadSettingsAfterSettingsPage() {
        guard isShowingSettings else { return }
        isShowingSettings = false
        let loaded = NiuBluetoothSettings.load()
        if loaded != settings {
            settings = loaded
            buildOfflinePreview()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isShowingSettings { return }
        disposeBluetooth()
    }

    deinit {
        if let backgroundObserver {
            NotificationCenter.default.removeObserver(backgroundObserver)
        }
    }

    // MARK: - Layout

    private func buildLayout() {
        scrollView.alwaysBounceVertical = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)

        stack.axis = .vertical
        stack.spacing = 18
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -32)
        ])

        noticeLabel.text = presentationMode == .projectionExperiment
            ? CWL("蓝牙投屏仍是实验：这里先做离线导航图压缩、分片与本地回环演示，并集中查看蓝牙参数；不会自动扫描、不会连接车辆，也不会通过蓝牙发送画面或写入特征。实际投屏请用「小牛 Wi-Fi 投屏」，扫描、通知与调试在「蓝牙连接与调试」。")
            : CWL("仅连接蓝牙并查看服务，可在精确匹配的小牛服务中手动开启通知接收；未接入车辆授权，不能通过蓝牙投屏，也不会写入特征。Wi-Fi 投屏可独立使用。")
        noticeLabel.font = .preferredFont(forTextStyle: .subheadline)
        noticeLabel.textColor = .secondaryLabel
        noticeLabel.numberOfLines = 0

        statusLabel.font = .preferredFont(forTextStyle: .footnote)
        statusLabel.textColor = .secondaryLabel
        statusLabel.numberOfLines = 0

        scanButton.setTitle(CWL("扫描附近蓝牙设备"), for: .normal)
        scanButton.setTitleColor(.white, for: .normal)
        scanButton.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        scanButton.backgroundColor = .systemBlue
        scanButton.layer.cornerRadius = 8
        scanButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        scanButton.addAction(UIAction { [weak self] _ in self?.startScanRequested() }, for: .touchUpInside)

        disconnectButton.setTitle(CWL("断开连接"), for: .normal)
        disconnectButton.setTitleColor(.systemRed, for: .normal)
        disconnectButton.titleLabel?.font = .preferredFont(forTextStyle: .body)
        disconnectButton.layer.borderColor = UIColor.systemRed.cgColor
        disconnectButton.layer.borderWidth = 1
        disconnectButton.layer.cornerRadius = 8
        disconnectButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        disconnectButton.isHidden = true
        disconnectButton.addAction(UIAction { [weak self] _ in self?.disconnectRequested() }, for: .touchUpInside)

        settingsButton.setTitle(CWL("蓝牙参数"), for: .normal)
        settingsButton.setTitleColor(.systemBlue, for: .normal)
        settingsButton.titleLabel?.font = .preferredFont(forTextStyle: .body)
        settingsButton.layer.borderColor = UIColor.systemBlue.cgColor
        settingsButton.layer.borderWidth = 1
        settingsButton.layer.cornerRadius = 8
        settingsButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        settingsButton.addAction(UIAction { [weak self] _ in self?.openSettings() }, for: .touchUpInside)

        loopbackButton.setTitle(CWL("本地文件传输测试"), for: .normal)
        loopbackButton.setTitleColor(.systemBlue, for: .normal)
        loopbackButton.titleLabel?.font = .preferredFont(forTextStyle: .body)
        loopbackButton.layer.borderColor = UIColor.systemBlue.cgColor
        loopbackButton.layer.borderWidth = 1
        loopbackButton.layer.cornerRadius = 8
        loopbackButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        loopbackButton.addAction(UIAction { [weak self] _ in self?.runLocalLoopback() }, for: .touchUpInside)

        loopbackStatusLabel.font = .preferredFont(forTextStyle: .footnote)
        loopbackStatusLabel.textColor = .secondaryLabel
        loopbackStatusLabel.numberOfLines = 0
        loopbackStatusLabel.text = CWL("文件传输 · 仅本地回环：尚未运行（将模拟 1 片丢失）。")

        localDashboardStatusLabel.font = .preferredFont(forTextStyle: .footnote)
        localDashboardStatusLabel.textColor = .secondaryLabel
        localDashboardStatusLabel.numberOfLines = 0
        localDashboardGuidanceLabel.font = .preferredFont(forTextStyle: .caption1)
        localDashboardGuidanceLabel.textColor = .secondaryLabel
        localDashboardGuidanceLabel.numberOfLines = 0
        pendingLocalCapability = localProfile?.capability ?? .unknown
        localCapabilityControl.selectedSegmentIndex = NiuLocalCapability.allCases.firstIndex(of: pendingLocalCapability) ?? 0
        localCapabilityControl.addAction(UIAction { [weak self] _ in self?.localCapabilityChanged() }, for: .valueChanged)

        rememberDashboardButton.setTitle(CWL("记住当前仪表"), for: .normal)
        rememberDashboardButton.setTitleColor(.systemBlue, for: .normal)
        rememberDashboardButton.titleLabel?.font = .preferredFont(forTextStyle: .body)
        rememberDashboardButton.layer.borderColor = UIColor.systemBlue.cgColor
        rememberDashboardButton.layer.borderWidth = 1
        rememberDashboardButton.layer.cornerRadius = 8
        rememberDashboardButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        rememberDashboardButton.addAction(UIAction { [weak self] _ in self?.rememberLocalDashboard() }, for: .touchUpInside)

        forgetDashboardButton.setTitle(CWL("忘记仪表"), for: .normal)
        forgetDashboardButton.setTitleColor(.systemRed, for: .normal)
        forgetDashboardButton.titleLabel?.font = .preferredFont(forTextStyle: .body)
        forgetDashboardButton.layer.borderColor = UIColor.systemRed.cgColor
        forgetDashboardButton.layer.borderWidth = 1
        forgetDashboardButton.layer.cornerRadius = 8
        forgetDashboardButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        forgetDashboardButton.addAction(UIAction { [weak self] _ in self?.forgetLocalDashboard() }, for: .touchUpInside)

        notificationStatusLabel.font = .preferredFont(forTextStyle: .footnote)
        notificationStatusLabel.textColor = .secondaryLabel
        notificationStatusLabel.numberOfLines = 0
        notificationStatusLabel.text = CWL("尚未发现可订阅的小牛通知特征。默认关闭；仅精确匹配服务与特征后才可开启。")

        notificationButton.setTitle(CWL("开启通知"), for: .normal)
        notificationButton.setTitleColor(.systemBlue, for: .normal)
        notificationButton.titleLabel?.font = .preferredFont(forTextStyle: .body)
        notificationButton.layer.borderColor = UIColor.systemBlue.cgColor
        notificationButton.layer.borderWidth = 1
        notificationButton.layer.cornerRadius = 8
        notificationButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        notificationButton.isHidden = true
        notificationButton.addAction(UIAction { [weak self] _ in self?.notificationButtonTapped() }, for: .touchUpInside)

        for list in [devicesStack, servicesStack, characteristicsStack, previewStack] {
            list.axis = .vertical
            list.spacing = 8
        }
        devicesStack.addArrangedSubview(makePlaceholder(CWL("点击“扫描附近蓝牙设备”后显示结果。")))
        servicesStack.addArrangedSubview(makePlaceholder(CWL("连接设备后显示 GATT 服务。")))
        characteristicsStack.addArrangedSubview(makePlaceholder(CWL("点选服务后显示特征 UUID 与属性。")))

        radioDetailsLabel.font = .preferredFont(forTextStyle: .footnote)
        radioDetailsLabel.textColor = .secondaryLabel
        radioDetailsLabel.numberOfLines = 0
        radioDetailsLabel.text = CWL("未连接。连接后显示系统报告的有响应写入观察上限（不是 MTU）；仅显示，不会写入。")

        niuSummaryLabel.font = .preferredFont(forTextStyle: .footnote)
        niuSummaryLabel.textColor = .secondaryLabel
        niuSummaryLabel.numberOfLines = 0
        niuSummaryLabel.text = CWL("未识别到小牛服务。")

        let previewSection = makeSection(title: CWL("蓝牙导航图片 · 仅离线预览"), views: [previewStack])

        stack.addArrangedSubview(noticeLabel)
        if presentationMode == .projectionExperiment {
            // The experiment entry is only the offline preview plus its parameter page; scanning,
            // connecting and notifications stay in 蓝牙连接与调试.
            stack.addArrangedSubview(previewSection)
            stack.addArrangedSubview(makeSection(title: CWL("蓝牙参数"), views: [settingsButton]))
            return
        }
        stack.addArrangedSubview(makeSection(title: CWL("连接状态"), views: [statusLabel, scanButton, disconnectButton, settingsButton]))
        stack.addArrangedSubview(makeSection(title: CWL("本地仪表"), views: [
            localDashboardStatusLabel, localCapabilityControl, localDashboardGuidanceLabel,
            rememberDashboardButton, forgetDashboardButton
        ]))
        stack.addArrangedSubview(makeSection(title: CWL("附近设备"), views: [devicesStack]))
        stack.addArrangedSubview(makeSection(title: CWL("GATT 服务"), views: [niuSummaryLabel, servicesStack]))
        stack.addArrangedSubview(makeSection(title: CWL("服务特征"), views: [characteristicsStack]))
        stack.addArrangedSubview(makeSection(title: CWL("实时通知（可选）"), views: [
            notificationStatusLabel, notificationButton
        ]))
        stack.addArrangedSubview(makeSection(title: CWL("蓝牙参数"), views: [radioDetailsLabel]))
        stack.addArrangedSubview(previewSection)

        let footer = UILabel()
        footer.font = .preferredFont(forTextStyle: .caption1)
        footer.textColor = .tertiaryLabel
        footer.numberOfLines = 0
        footer.text = CWL("离开此页面会停止扫描、停止通知并断开连接。不保存设备、不记录设备标识、不联网、不请求定位，也不发送任何车辆指令。")
        stack.addArrangedSubview(footer)
    }

    private func makeSection(title: String, views: [UIView]) -> UIStackView {
        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.numberOfLines = 0

        let body = UIStackView(arrangedSubviews: views)
        body.axis = .vertical
        body.spacing = 8

        let section = UIStackView(arrangedSubviews: [titleLabel, body])
        section.axis = .vertical
        section.spacing = 8
        return section
    }

    private func clear(_ list: UIStackView) {
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
    }

    private func makePlaceholder(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: .footnote)
        label.textColor = .secondaryLabel
        label.numberOfLines = 0
        return label
    }

    private func makeRowButton(_ title: String) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.titleLabel?.numberOfLines = 0
        button.titleLabel?.lineBreakMode = .byWordWrapping
        button.titleLabel?.font = .preferredFont(forTextStyle: .body)
        button.contentHorizontalAlignment = .leading
        button.contentEdgeInsets = UIEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        button.backgroundColor = .secondarySystemBackground
        button.layer.cornerRadius = 8
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return button
    }

    private func setStatus(_ text: String) {
        statusLabel.text = text
    }

    private func setScanButtonTitle(_ text: String) {
        scanButton.setTitle(text, for: .normal)
    }

    private func openSettings() {
        let eligibleProfile = connectedDeviceHash == nil ? localProfile : nil
        let controller = NiuBluetoothSettingsViewController(
            settings: settings,
            detectedVersion: inferredProtocolVersion,
            eligibleLocalProfile: eligibleProfile
        ) { [weak self] updated in
            guard let self else { return }
            self.settings = updated
            self.buildOfflinePreview()
            self.setStatus(CWL("蓝牙参数已保存，将在下次扫描/连接时生效。"))
        }
        isShowingSettings = true
        if let navigationController {
            navigationController.pushViewController(controller, animated: true)
        } else {
            let navigation = UINavigationController(rootViewController: controller)
            navigation.modalPresentationStyle = .formSheet
            present(navigation, animated: true)
        }
    }

    // MARK: - Scan lifecycle

    private func startScanRequested() {
        isDisposed = false
        guard connectedPeripheral == nil, connectingPeripheral == nil else { return }
        pendingScanRequest = true
        if central == nil {
            central = CBCentralManager(delegate: self, queue: .main,
                                       options: [CBCentralManagerOptionShowPowerAlertKey: true])
            setStatus(CWL("正在检查蓝牙状态…"))
            return
        }
        if central?.state == .poweredOn {
            beginScan()
        } else {
            updateForCurrentState(statusPrefix: nil)
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        updateForCurrentState(statusPrefix: nil)
    }

    private func updateForCurrentState(statusPrefix: String?) {
        guard let central else { return }
        switch central.state {
        case .poweredOn:
            scanButton.isEnabled = connectedPeripheral == nil && connectingPeripheral == nil
            if pendingScanRequest {
                beginScan()
            } else if statusPrefix != nil {
                setStatus(statusPrefix!)
            } else if connectedPeripheral == nil, connectingPeripheral == nil {
                setStatus(CWL("蓝牙可用。点击“扫描附近蓝牙设备”开始。"))
            }
        case .poweredOff:
            scanButton.isEnabled = false
            pendingScanRequest = false
            resetAfterRadioLoss()
            setStatus(CWL("蓝牙已关闭，请在系统设置中打开蓝牙。"))
        case .unauthorized:
            scanButton.isEnabled = false
            pendingScanRequest = false
            resetAfterRadioLoss()
            setStatus(CWL("蓝牙权限被拒绝。请在系统设置中允许 CarWithin 使用蓝牙。"))
        case .unsupported:
            scanButton.isEnabled = false
            pendingScanRequest = false
            resetAfterRadioLoss()
            setStatus(CWL("此设备不支持蓝牙。"))
        case .resetting:
            scanButton.isEnabled = false
            pendingScanRequest = false
            resetAfterRadioLoss()
            setStatus(CWL("蓝牙正在重置，请稍后重试。"))
        case .unknown:
            scanButton.isEnabled = false
            setStatus(CWL("正在检查蓝牙状态…"))
        @unknown default:
            scanButton.isEnabled = false
            setStatus(CWL("蓝牙状态不可用。"))
        }
    }

    private func beginScan() {
        guard let central, central.state == .poweredOn else { return }
        pendingScanRequest = false
        guard connectedPeripheral == nil, connectingPeripheral == nil else { return }
        clearDevices()
        devicesStack.addArrangedSubview(makePlaceholder(CWL("正在扫描附近设备…")))
        activeScanDeviceLimit = settings.maximumDevices
        let duration = TimeInterval(settings.scanDurationSeconds)
        isScanning = true
        scanButton.isEnabled = false
        setScanButtonTitle(CWL("正在扫描…"))
        setStatus(CWL("正在扫描附近全部蓝牙设备（不限名称），最多显示 \(activeScanDeviceLimit) 个，约 \(Int(duration)) 秒后自动停止。"))
        central.scanForPeripherals(withServices: nil,
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        scanWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isScanning else { return }
            self.stopScan()
            if self.discoveredOrder.isEmpty {
                self.clear(self.devicesStack)
                self.devicesStack.addArrangedSubview(self.makePlaceholder(CWL("未发现设备。")))
            }
            self.setStatus(CWL("扫描已结束（约 \(Int(duration)) 秒）。可重新扫描或选择设备。"))
        }
        scanWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    private func clearDevices() {
        discoveredOrder.removeAll()
        discoveredPeripherals.removeAll()
        discoveredNames.removeAll()
        discoveredRSSI.removeAll()
        clear(devicesStack)
    }

    private func stopScan() {
        scanWorkItem?.cancel()
        scanWorkItem = nil
        if isScanning {
            central?.stopScan()
            isScanning = false
        }
        setScanButtonTitle(CWL("重新扫描附近蓝牙设备"))
        scanButton.isEnabled = central?.state == .poweredOn
            && connectedPeripheral == nil && connectingPeripheral == nil
    }

    func centralManager(_ central: CBCentralManager,
                        didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any],
                        rssi RSSI: NSNumber) {
        guard isScanning, !isDisposed else { return }
        let id = peripheral.identifier
        var shouldRebuild = false
        if discoveredPeripherals[id] == nil {
            guard discoveredOrder.count < maximumDevices else {
                setStatus(CWL("已达到 \(maximumDevices) 个设备的显示上限，继续扫描但不再添加。"))
                return
            }
            discoveredOrder.append(id)
            discoveredPeripherals[id] = peripheral
            let advertised = advertisementData[CBAdvertisementDataLocalNameKey] as? String
            let name = peripheral.name ?? advertised ?? CWL("未命名设备")
            discoveredNames[id] = name
            discoveredRSSI[id] = RSSI.intValue
            shouldRebuild = true
        } else {
            let oldName = discoveredNames[id]
            let oldRSSI = discoveredRSSI[id]
            if let advertised = advertisementData[CBAdvertisementDataLocalNameKey] as? String,
               !advertised.isEmpty {
                discoveredNames[id] = peripheral.name ?? advertised
            } else if let name = peripheral.name, !name.isEmpty {
                discoveredNames[id] = name
            }
            if RSSI.intValue != 127 {
                discoveredRSSI[id] = RSSI.intValue
            }
            shouldRebuild = discoveredNames[id] != oldName || discoveredRSSI[id] != oldRSSI
        }
        if shouldRebuild {
            rebuildDevices()
        }
    }

    private func rebuildDevices() {
        clear(devicesStack)
        guard !discoveredOrder.isEmpty else {
            devicesStack.addArrangedSubview(makePlaceholder(CWL("尚未发现设备。设备名称未知时显示“未命名设备”。")))
            return
        }
        let order = Dictionary(uniqueKeysWithValues: discoveredOrder.enumerated().map { ($1, $0) })
        let sorted = discoveredOrder.sorted { lhs, rhs in
            let leftRemembered = localProfile?.matches(identifier: lhs.uuidString) ?? false
            let rightRemembered = localProfile?.matches(identifier: rhs.uuidString) ?? false
            if leftRemembered != rightRemembered { return leftRemembered }
            return (order[lhs] ?? 0) < (order[rhs] ?? 0)
        }
        for id in sorted {
            guard let peripheral = discoveredPeripherals[id] else { continue }
            let name = discoveredNames[id] ?? CWL("未命名设备")
            let shortID = String(id.uuidString.prefix(8))
            let rssi = discoveredRSSI[id]
            let rssiText = (rssi == nil || rssi == 127) ? CWL("RSSI 未知") : "RSSI \(rssi!) dBm"
            var title = "\(name)\n\(shortID) · \(rssiText)"
            if localProfile?.matches(identifier: id.uuidString) == true {
                title += CWL("\n已记住 · 点按重连")
            }
            let button = makeRowButton(title)
            button.addAction(UIAction { [weak self] _ in self?.connect(peripheral) }, for: .touchUpInside)
            devicesStack.addArrangedSubview(button)
        }
    }

    // MARK: - Connection lifecycle

    private func updateNIUDetection(_ match: NiuBluetoothServiceMatch?) {
        let versionChanged = inferredProtocolVersion != match?.protocolVersion
        resetNotificationState(disable: true)
        niuMatch = match
        inferredProtocolVersion = match?.protocolVersion
        characteristicPairStatus = .notChecked
        roleResolution = .notChecked
        notifyCharacteristic = nil
        transmitCharacteristic = nil
        updateNIUSummary()
        updateNotificationUI()
        updateLocalDashboardUI()
        if versionChanged {
            buildOfflinePreview()
        }
    }

    private func updateNIUSummary() {
        guard let match = niuMatch else {
            niuSummaryLabel.text = CWL("未识别到小牛服务。")
            return
        }
        let pair: String
        switch characteristicPairStatus {
        case .notChecked: pair = CWL("配套特征还未检查")
        case .complete: pair = CWL("已找到配套特征")
        case .missing: pair = CWL("缺少配套特征")
        }
        let roleText: String
        switch roleResolution {
        case .notChecked:
            roleText = CWL("通知/TX 角色未检查")
        case .unavailable(let failure):
            roleText = CWL("通知/TX 角色不可用：\(failure.guidance)")
        case .resolved(let roles):
            let transmit: String
            if roles.transmitSupportsWrite {
                transmit = CWL("支持有响应写入")
            } else if roles.transmitSupportsWriteWithoutResponse {
                transmit = CWL("仅支持无响应写入")
            } else {
                transmit = CWL("无写入属性")
            }
            roleText = CWL("通知特征 ✓ · TX 特征 ✓（\(transmit)）")
        }
        let controller = NiuBLEControllerStateMapping.state(for: controllerPhase, authorizedSessionReady: false)
        niuSummaryLabel.text = CWL("服务 \(match.serviceUUID)\n协议版本 \(match.protocolVersion)（按服务推断）· \(pair)\n\(roleText)\n控制器：\(controller.title) · 业务会话未接入（未授权）；通知开启不代表业务就绪")
    }

    private func clearNIUDetection() {
        updateNIUDetection(nil)
    }

    private func updateNIUPairStatus(for service: CBService) {
        guard let match = niuMatch,
              service.uuid.uuidString.lowercased() == match.serviceUUID.lowercased() else { return }
        characteristicPairStatus = NiuBluetoothServiceIdentifier.pairStatus(
            for: match,
            characteristicUUIDs: characteristics.map { $0.uuid.uuidString }
        )
        updateNIUSummary()
        updateLocalDashboardUI()
    }

    // MARK: - Opt-in notifications (receive only)

    private func notificationButtonTapped() {
        switch notificationPhase {
        case .listening:
            stopNotifications()
        case .off, .stopped, .timedOut, .error:
            startNotifications()
        case .subscribing, .stopping:
            break
        }
    }

    private func startNotifications() {
        guard !isDisposed,
              let peripheral = connectedPeripheral,
              peripheral.state == .connected,
              let characteristic = notifyCharacteristic,
              roleResolution.roles != nil,
              characteristic.properties.contains(.notify) else {
            updateNotificationUI()
            return
        }
        invalidateNavigationTransport()
        notificationRequestGeneration += 1
        let generation = notificationRequestGeneration
        let epoch = connectionEpoch
        notificationEpoch = epoch
        notificationPacketCount = 0
        notificationByteCount = 0
        notificationPhase = .subscribing
        updateNotificationUI()
        setStatus(CWL("正在请求开启通知…（仅接收，不写入；业务会话仍未接入）"))
        peripheral.setNotifyValue(true, for: characteristic)
        scheduleNotificationTimeout(generation: generation,
                                    epoch: epoch,
                                    peripheral: peripheral,
                                    characteristic: characteristic)
    }

    private func stopNotifications() {
        guard let peripheral = connectedPeripheral,
              let characteristic = notifyCharacteristic else {
            resetNotificationState(disable: false)
            return
        }
        invalidateNavigationTransport()
        notificationRequestGeneration += 1
        let generation = notificationRequestGeneration
        let epoch = connectionEpoch
        notificationEpoch = epoch
        notificationPhase = .stopping
        updateNotificationUI()
        guard peripheral.state == .connected, characteristic.isNotifying else {
            notificationWorkItem?.cancel()
            notificationWorkItem = nil
            notificationPhase = .stopped
            notificationPacketCount = 0
            notificationByteCount = 0
            updateNotificationUI()
            return
        }
        peripheral.setNotifyValue(false, for: characteristic)
        scheduleNotificationTimeout(generation: generation,
                                    epoch: epoch,
                                    peripheral: peripheral,
                                    characteristic: characteristic)
    }

    private func scheduleNotificationTimeout(generation: Int,
                                             epoch: Int,
                                             peripheral: CBPeripheral,
                                             characteristic: CBCharacteristic) {
        notificationWorkItem?.cancel()
        let timeout = TimeInterval(max(3, settings.discoveryTimeoutSeconds))
        let work = DispatchWorkItem { [weak self, weak peripheral] in
            guard let self, let peripheral, !self.isDisposed,
                  self.connectionEpoch == epoch,
                  self.connectedPeripheral === peripheral,
                  self.notifyCharacteristic === characteristic,
                  self.notificationRequestGeneration == generation else { return }
            self.notificationWorkItem = nil
            switch self.notificationPhase {
            case .subscribing, .stopping:
                self.notificationPhase = .timedOut
                self.notificationPacketCount = 0
                self.notificationByteCount = 0
                self.notificationRequestGeneration += 1
                if peripheral.state == .connected, characteristic.isNotifying {
                    peripheral.setNotifyValue(false, for: characteristic)
                }
                self.setStatus(CWL("通知操作超时，已断开并清理连接，不会重试旧特征。"))
                self.central?.cancelPeripheralConnection(peripheral)
                self.finishConnectionState()
            default:
                break
            }
        }
        notificationWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: work)
    }

    private func resetNotificationState(disable: Bool) {
        invalidateNavigationTransport()
        notificationWorkItem?.cancel()
        notificationWorkItem = nil
        notificationRequestGeneration += 1
        if disable,
           let peripheral = connectedPeripheral,
           peripheral.state == .connected,
           let characteristic = notifyCharacteristic,
           characteristic.isNotifying {
            peripheral.setNotifyValue(false, for: characteristic)
        }
        notificationPhase = .off
        notificationPacketCount = 0
        notificationByteCount = 0
        notifyCharacteristic = nil
        transmitCharacteristic = nil
        updateNotificationUI()
    }

    private func updateNotificationUI() {
        guard isViewLoaded else { return }
        let hasRoles = roleResolution.roles != nil
        notificationButton.isHidden = !hasRoles
        let isBusy: Bool
        switch notificationPhase {
        case .subscribing, .stopping:
            isBusy = true
        default:
            isBusy = false
        }
        notificationButton.isEnabled = hasRoles && connectedPeripheral != nil && !isDisposed && !isBusy
        switch notificationPhase {
        case .listening:
            notificationButton.setTitle(CWL("停止通知"), for: .normal)
        default:
            notificationButton.setTitle(CWL("开启通知"), for: .normal)
        }
        notificationStatusLabel.text = notificationStatusText()
    }

    private func notificationStatusText() -> String {
        switch notificationPhase {
        case .off:
            if roleResolution.roles != nil {
                return CWL("通知未开启（默认关闭）。可手动开启接收；不写入。业务会话未接入（未授权）。")
            }
            if case .unavailable(let failure) = roleResolution {
                return CWL("通知不可用：\(failure.guidance) 仅显示，不写入。")
            }
            return CWL("尚未发现可订阅的小牛通知特征。默认关闭；仅精确匹配服务与特征后才可开启。")
        case .subscribing:
            return CWL("正在请求开启通知…（仅接收，不写入；业务会话仍未接入）")
        case .listening:
            return CWL("通知已开启 · 已接收 \(notificationPacketCount) 包 / \(notificationByteCount) 字节 · 仅计数，不显示内容或设备标识。业务会话未接入（未授权）。")
        case .stopping:
            return CWL("正在停止通知…（停止期间的旧回调不再计数）")
        case .stopped:
            return CWL("通知已停止。可重新开启；业务会话仍未接入（未授权）。")
        case .timedOut:
            return CWL("通知操作超时，已复位。业务会话仍未接入（未授权）。")
        case .error(let detail):
            return CWL("通知错误：\(detail)。已复位；业务会话仍未接入（未授权）。")
        }
    }

    private func failNotificationState(_ detail: String) {
        notificationWorkItem?.cancel()
        notificationWorkItem = nil
        notificationRequestGeneration += 1
        notificationPacketCount = 0
        notificationByteCount = 0
        invalidateNavigationTransport()
        if let peripheral = connectedPeripheral,
           peripheral.state == .connected,
           let characteristic = notifyCharacteristic,
           characteristic.isNotifying {
            // Keep the live handle until the connection is torn down instead of
            // dropping it while the radio may still be subscribed.
            notificationPhase = .error(detail)
            setStatus(CWL("通知状态失败：\(detail)。正在断开并复位；业务会话仍未接入。"))
            central?.cancelPeripheralConnection(peripheral)
            finishConnectionState()
            setStatus(CWL("通知状态失败：\(detail)。已断开并复位；业务会话仍未接入。"))
            return
        }
        notificationPhase = .error(detail)
        notifyCharacteristic = nil
        transmitCharacteristic = nil
        roleResolution = .notChecked
        updateNIUSummary()
        updateNotificationUI()
        setStatus(CWL("通知状态失败：\(detail)。已复位；业务会话仍未接入。"))
    }

    private func refreshCharacteristicRoles(for service: CBService, peripheral: CBPeripheral) {
        guard let match = niuMatch,
              service.uuid.uuidString.lowercased() == match.serviceUUID.lowercased() else { return }
        invalidateNavigationTransport()
        let exactServiceCount = peripheral.services?.filter {
            $0.uuid.uuidString.lowercased() == match.serviceUUID.lowercased()
        }.count ?? 0
        let serviceCharacteristics = service.characteristics ?? []
        let descriptors = serviceCharacteristics.map {
            NiuBLECharacteristicDescriptor(uuid: $0.uuid.uuidString,
                                           properties: pureProperties($0.properties))
        }
        let resolution = NiuBLECharacteristicRoleResolver.resolve(
            match: match,
            exactServiceCount: exactServiceCount,
            characteristics: descriptors
        )
        if resolution.roles == nil {
            notifyCharacteristic = nil
            transmitCharacteristic = nil
            if notificationPhase != .off {
                resetNotificationState(disable: true)
            }
        }
        roleResolution = resolution
        if let roles = resolution.roles {
            notifyCharacteristic = serviceCharacteristics.first {
                $0.uuid.uuidString.lowercased() == roles.notifyUUID.lowercased()
            }
            transmitCharacteristic = serviceCharacteristics.first {
                $0.uuid.uuidString.lowercased() == roles.transmitUUID.lowercased()
            }
        }
        updateNIUSummary()
        updateNotificationUI()
        updateRadioDetails(for: peripheral)
    }

    private func pureProperties(_ properties: CBCharacteristicProperties) -> NiuBLECharacteristicProperties {
        var result = NiuBLECharacteristicProperties(rawValue: 0)
        if properties.contains(.read) { result.insert(.read) }
        if properties.contains(.write) { result.insert(.write) }
        if properties.contains(.writeWithoutResponse) { result.insert(.writeWithoutResponse) }
        if properties.contains(.notify) { result.insert(.notify) }
        if properties.contains(.indicate) { result.insert(.indicate) }
        return result
    }

    // MARK: - Internal authorized navigation injection

    // No default provider exists. The app UI never calls these entry points; they
    // accept only typed semantic messages from an explicitly injected provider.

    func attachAuthorizedNavigationProvider(_ provider: NiuBLEAuthorizedNavigationProvider?) {
        precondition(Thread.isMainThread)
        navigationProvider = provider
        rebuildNavigationTransport()
    }

    func refreshAuthorizedNavigationBinding() {
        precondition(Thread.isMainThread)
        rebuildNavigationTransport()
    }

    func sendAuthorizedNavigationMessage(_ message: NiuBLEProjectionMessage) throws {
        precondition(Thread.isMainThread)
        guard let provider = navigationProvider else {
            throw NiuBLEAuthorizedNavigationError.noProvider
        }
        guard notificationPhase == .listening else {
            throw NiuBLEAuthorizedNavigationError.notListening
        }
        if navigationTransport == nil {
            rebuildNavigationTransport()
        }
        guard let transport = navigationTransport,
              navigationChannel?.epoch == connectionEpoch else {
            throw NiuBLEAuthorizedNavigationError.notReady
        }
        guard isNavigationProviderLive(provider) else {
            invalidateNavigationTransport()
            throw NiuBLEAuthorizedNavigationError.notAuthorized
        }
        switch transport.state {
        case .closed:
            throw NiuBLEAuthorizedNavigationError.transportClosed
        case .failed(let error):
            throw error
        case .idle, .writing:
            break
        }
        try transport.send(message)
    }

    private func isNavigationProviderLive(_ provider: NiuBLEAuthorizedNavigationProvider) -> Bool {
        let expectedProviderEpoch = navigationProviderEpoch ?? provider.connectionEpoch
        guard !isDisposed,
              notificationPhase == .listening,
              let peripheral = connectedPeripheral,
              peripheral.state == .connected,
              let match = niuMatch,
              let roles = roleResolution.roles,
              let notify = notifyCharacteristic,
              let transmit = transmitCharacteristic,
              navigationProvider === provider,
              roles.isAcknowledgedWriteAvailable,
              notify.properties.contains(.notify),
              transmit.properties.contains(.write),
              notify.service?.uuid.uuidString.lowercased() == match.serviceUUID.lowercased(),
              transmit.service?.uuid.uuidString.lowercased() == match.serviceUUID.lowercased(),
              notify.uuid.uuidString.lowercased() == roles.notifyUUID.lowercased(),
              transmit.uuid.uuidString.lowercased() == roles.transmitUUID.lowercased(),
              NiuBLENavigationBindingValidator.isReady(
                  providerReady: provider.isReady,
                  providerPeer: provider.peerUUID,
                  providerEpoch: provider.connectionEpoch,
                  providerProtocolVersion: provider.protocolVersion,
                  providerMTU: provider.mtu,
                  expectedPeer: peripheral.identifier,
                  expectedEpoch: expectedProviderEpoch,
                  expectedProtocolVersion: match.protocolVersion,
                  maximumWriteLength: peripheral.maximumWriteValueLength(for: .withResponse)
              ) else {
            return false
        }
        return true
    }

    private func isNavigationBindingLive(peripheral: CBPeripheral,
                                         characteristic: CBCharacteristic,
                                         provider: NiuBLEAuthorizedNavigationProvider,
                                         epoch: Int) -> Bool {
        guard connectedPeripheral === peripheral,
              connectionEpoch == epoch,
              transmitCharacteristic === characteristic,
              isNavigationProviderLive(provider) else {
            return false
        }
        return true
    }

    private func rebuildNavigationTransport() {
        precondition(Thread.isMainThread)
        invalidateNavigationTransport()
        guard let provider = navigationProvider,
              let peripheral = connectedPeripheral,
              let characteristic = transmitCharacteristic,
              let roles = roleResolution.roles,
              notificationPhase == .listening,
              roles.isAcknowledgedWriteAvailable,
              characteristic.properties.contains(.write),
              isNavigationProviderLive(provider) else {
            return
        }
        let epoch = connectionEpoch
        let generation = UInt32(truncatingIfNeeded: epoch)
        navigationProviderEpoch = provider.connectionEpoch
        let channel = NiuBLECoreBluetoothNavigationChannel(
            peripheral: peripheral,
            characteristic: characteristic,
            provider: provider,
            epoch: epoch,
            generation: generation,
            validation: { [weak self] in
                self?.isNavigationBindingLive(peripheral: peripheral,
                                              characteristic: characteristic,
                                              provider: provider,
                                              epoch: epoch) ?? false
            }
        )
        let transport = NiuBLEProjectionNavigationTransport(channel: channel, timeout: 5)
        transport.setNotificationObserver { [weak self, weak provider] data in
            guard let self, let provider else { return }
            self.deliverEphemeralNavigationNotification(data, to: provider, epoch: epoch)
        }
        navigationGeneration = generation
        navigationChannel = channel
        navigationTransport = transport
    }

    private func deliverEphemeralNavigationNotification(_ data: Data,
                                                       to provider: NiuBLEAuthorizedNavigationProvider,
                                                       epoch: Int) {
        precondition(Thread.isMainThread)
        guard !isDisposed,
              connectionEpoch == epoch,
              navigationProvider === provider,
              isNavigationProviderLive(provider) else { return }
        provider.receiveNavigationNotification(data)
    }

    private func invalidateNavigationTransport() {
        precondition(Thread.isMainThread)
        navigationTransport?.invalidate()
        navigationChannel?.invalidate()
        navigationTransport = nil
        navigationChannel = nil
        navigationProviderEpoch = nil
        navigationGeneration = 0
    }

    private func previewProtocolResolution() -> NiuProtocolVersionResolution {
        settings.resolveProtocolVersion(detectedVersion: inferredProtocolVersion,
                                         connectedDeviceHash: connectedDeviceHash,
                                         localProfile: localProfile)
    }

    private func setConnectedDeviceHash(_ hash: String?) {
        let changed = connectedDeviceHash != hash
        connectedDeviceHash = hash
        updateLocalDashboardUI()
        if changed {
            buildOfflinePreview()
        }
    }

    private func updateLocalDashboardUI() {
        let all = NiuLocalCapability.allCases
        let crossDevice = localProfile != nil
            && connectedDeviceHash != nil
            && connectedDeviceHash != localProfile?.deviceHash
        if crossDevice {
            pendingLocalCapability = .unknown
            localCapabilityControl.selectedSegmentIndex = 0
            localCapabilityControl.isEnabled = false
        } else if let profile = localProfile {
            pendingLocalCapability = profile.capability
            localCapabilityControl.selectedSegmentIndex = all.firstIndex(of: profile.capability) ?? 0
            localCapabilityControl.isEnabled = true
        } else {
            let index = max(0, min(localCapabilityControl.selectedSegmentIndex, all.count - 1))
            pendingLocalCapability = all[index]
            localCapabilityControl.isEnabled = true
        }
        localDashboardGuidanceLabel.text = pendingLocalCapability.guidance

        let canRemember = connectedPeripheral != nil
            && connectedDeviceHash != nil
            && niuMatch != nil
            && characteristicPairStatus == .complete
        rememberDashboardButton.isEnabled = canRemember
        forgetDashboardButton.isEnabled = localProfile != nil

        if let profile = localProfile {
            if connectedDeviceHash == profile.deviceHash {
                rememberDashboardButton.setTitle(CWL("更新本地仪表"), for: .normal)
            } else {
                rememberDashboardButton.setTitle(CWL("替换本地仪表"), for: .normal)
            }
            var text = CWL("本地仪表：\(profile.maskedDigest) · 协议 \(profile.protocolVersion) · \(profile.capability.title)\n")
            if let connectedDeviceHash {
                if connectedDeviceHash == profile.deviceHash {
                    text += CWL("当前设备摘要匹配；仅 GATT 记录，每次连接仍需重新验证服务与配套特征，业务会话仍需已授权适配器。")
                    if let match = niuMatch {
                        if match.protocolVersion != profile.protocolVersion {
                            text += CWL("\n本地档案协议 \(profile.protocolVersion) 与本次 \(match.protocolVersion) 不一致，请重新记住或忘记。")
                        }
                        if characteristicPairStatus == .missing {
                            text += CWL("\n本次缺少配套特征，本地档案可能已过期；请重新记住或忘记。")
                        }
                    } else if controllerPhase == .serviceDetected {
                        text += CWL("\n本次未识别到已保存的小牛服务，请重新扫描/验证。")
                    } else if connectedPeripheral != nil {
                        text += CWL("\n等待本次服务验证；本地档案不会替代授权或业务会话。")
                    }
                } else {
                    text += CWL("当前连接不是此本地仪表；不会复用其版本或能力。")
                }
            } else {
                text += CWL("仅本地档案，可离线用于扫描匹配与预览；不是车辆授权或业务会话。")
            }
            localDashboardStatusLabel.text = text
        } else {
            rememberDashboardButton.setTitle(CWL("记住当前仪表"), for: .normal)
            if canRemember {
                localDashboardStatusLabel.text = CWL("识别到完整小牛服务；点按“记住当前仪表”保存本地摘要、协议和能力。仅 GATT，不代表车辆授权。")
            } else {
                localDashboardStatusLabel.text = CWL("未记住。连接并确认小牛服务与配套特征后可记住；仅 GATT，不代表车辆授权。")
            }
        }
    }

    private func localCapabilityChanged() {
        guard localProfile == nil || localProfile?.canEditCapability(connectedDeviceHash: connectedDeviceHash) == true else {
            updateLocalDashboardUI()
            return
        }
        let all = NiuLocalCapability.allCases
        let index = max(0, min(localCapabilityControl.selectedSegmentIndex, all.count - 1))
        pendingLocalCapability = all[index]
        if var profile = localProfile {
            profile.capability = pendingLocalCapability
            profile.save()
            localProfile = profile
        }
        updateLocalDashboardUI()
    }

    private func rememberLocalDashboard() {
        guard let peripheral = connectedPeripheral,
              let match = niuMatch,
              connectedDeviceHash != nil,
              characteristicPairStatus == .complete,
              let profile = NiuLocalDashboardProfile.make(
                  identifier: peripheral.identifier.uuidString,
                  protocolVersion: match.protocolVersion,
                  capability: pendingLocalCapability
              ) else {
            updateLocalDashboardUI()
            return
        }
        profile.save()
        localProfile = profile
        updateLocalDashboardUI()
        rebuildDevices()
        buildOfflinePreview()
    }

    private func forgetLocalDashboard() {
        NiuLocalDashboardProfile.clear()
        localProfile = nil
        pendingLocalCapability = .unknown
        localCapabilityControl.selectedSegmentIndex = 0
        updateLocalDashboardUI()
        rebuildDevices()
        buildOfflinePreview()
    }

    private func connect(_ peripheral: CBPeripheral) {
        guard connectedPeripheral == nil, connectingPeripheral == nil else { return }
        stopScan()
        connectionEpoch += 1
        let epoch = connectionEpoch
        let timeout = TimeInterval(settings.connectTimeoutSeconds)
        controllerPhase = .connecting
        setConnectedDeviceHash(NiuLocalDashboardProfile.hashIdentifier(peripheral.identifier.uuidString))
        clearNIUDetection()
        updateLocalDashboardUI()
        connectingPeripheral = peripheral
        peripheral.delegate = self
        disconnectButton.isHidden = false
        scanButton.isEnabled = false
        setStatus(CWL("正在连接 \(displayName(peripheral))…（\(Int(timeout)) 秒超时）"))
        central?.connect(peripheral, options: nil)

        connectWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self, weak peripheral] in
            guard let self, let peripheral,
                  !self.isDisposed, self.connectionEpoch == epoch,
                  self.connectingPeripheral === peripheral else { return }
            self.setStatus(CWL("连接超时，已取消并清理连接。"))
            self.central?.cancelPeripheralConnection(peripheral)
            self.finishConnectionState()
        }
        connectWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: work)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard !isDisposed, connectingPeripheral === peripheral else {
            central.cancelPeripheralConnection(peripheral)
            return
        }
        connectWorkItem?.cancel()
        connectWorkItem = nil
        connectingPeripheral = nil
        connectedPeripheral = peripheral
        peripheral.delegate = self
        resetNotificationState(disable: false)
        roleResolution = .notChecked
        notifyCharacteristic = nil
        transmitCharacteristic = nil
        controllerPhase = .systemConnected
        setConnectedDeviceHash(NiuLocalDashboardProfile.hashIdentifier(peripheral.identifier.uuidString))
        servicesStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        characteristicsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        servicesStack.addArrangedSubview(makePlaceholder(CWL("正在发现 GATT 服务…")))
        characteristicsStack.addArrangedSubview(makePlaceholder(CWL("点选服务后显示特征 UUID 与属性。")))
        selectedService = nil
        characteristics.removeAll()
        let timeout = TimeInterval(settings.discoveryTimeoutSeconds)
        setStatus(CWL("已连接 \(displayName(peripheral))，正在发现 GATT 服务…（\(Int(timeout)) 秒超时）"))
        updateRadioDetails(for: peripheral)
        peripheral.discoverServices(nil)
        scheduleDiscoveryTimeout(for: peripheral)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard !isDisposed, connectingPeripheral === peripheral else { return }
        connectWorkItem?.cancel()
        connectWorkItem = nil
        let detail = error?.localizedDescription ?? CWL("未知错误")
        finishConnectionState()
        controllerPhase = .error
        setStatus(CWL("连接失败：\(detail)"))
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard !isDisposed,
              connectedPeripheral === peripheral || connectingPeripheral === peripheral else { return }
        let detail = error?.localizedDescription
        finishConnectionState()
        if let detail {
            setStatus(CWL("连接已断开：\(detail)"))
        } else {
            setStatus(CWL("连接已断开，可重新扫描。"))
        }
    }

    private func scheduleDiscoveryTimeout(for peripheral: CBPeripheral) {
        discoveryWorkItem?.cancel()
        let epoch = connectionEpoch
        let timeout = TimeInterval(settings.discoveryTimeoutSeconds)
        let work = DispatchWorkItem { [weak self, weak peripheral] in
            guard let self, let peripheral,
                  !self.isDisposed, self.connectionEpoch == epoch,
                  self.connectedPeripheral === peripheral else { return }
            self.setStatus(CWL("发现 GATT 服务超时，已断开并清理。"))
            self.central?.cancelPeripheralConnection(peripheral)
            self.finishConnectionState()
        }
        discoveryWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: work)
    }

    private func resetAfterRadioLoss() {
        stopScan()
        clearDevices()
        devicesStack.addArrangedSubview(makePlaceholder(CWL("蓝牙不可用，设备列表已清空。")))
        clearNIUDetection()
        if let peripheral = connectedPeripheral ?? connectingPeripheral {
            central?.cancelPeripheralConnection(peripheral)
        }
        finishConnectionState()
    }

    private func finishConnectionState() {
        connectionEpoch += 1
        connectWorkItem?.cancel(); connectWorkItem = nil
        discoveryWorkItem?.cancel(); discoveryWorkItem = nil
        characteristicWorkItem?.cancel(); characteristicWorkItem = nil
        resetNotificationState(disable: true)
        navigationProvider = nil
        roleResolution = .notChecked
        connectingPeripheral?.delegate = nil
        connectedPeripheral?.delegate = nil
        connectingPeripheral = nil
        connectedPeripheral = nil
        selectedService = nil
        characteristics.removeAll()
        controllerPhase = .disconnected
        setConnectedDeviceHash(nil)
        clearNIUDetection()
        updateLocalDashboardUI()
        disconnectButton.isHidden = true
        clear(servicesStack)
        clear(characteristicsStack)
        servicesStack.addArrangedSubview(makePlaceholder(CWL("连接设备后显示 GATT 服务。")))
        characteristicsStack.addArrangedSubview(makePlaceholder(CWL("点选服务后显示特征 UUID 与属性。")))
        radioDetailsLabel.text = CWL("未连接。连接后显示系统报告的有响应写入观察上限（不是 MTU）；仅显示，不会写入。")
        scanButton.isEnabled = central == nil || central?.state == .poweredOn
        setScanButtonTitle(CWL("重新扫描附近蓝牙设备"))
    }

    private func disconnectRequested() {
        guard let peripheral = connectedPeripheral ?? connectingPeripheral else { return }
        setStatus(CWL("正在断开并清理连接…"))
        resetNotificationState(disable: true)
        central?.cancelPeripheralConnection(peripheral)
        finishConnectionState()
        setStatus(CWL("已断开连接，可重新扫描。"))
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard !isDisposed, connectedPeripheral === peripheral else { return }
        discoveryWorkItem?.cancel()
        discoveryWorkItem = nil
        if let error {
            setStatus(CWL("发现 GATT 服务失败：\(error.localizedDescription)"))
            clear(servicesStack)
            servicesStack.addArrangedSubview(makePlaceholder(CWL("未发现 GATT 服务。")))
            clearNIUDetection()
            return
        }
        let services = peripheral.services ?? []
        clear(servicesStack)
        if services.isEmpty {
            controllerPhase = .serviceDetected
            servicesStack.addArrangedSubview(makePlaceholder(CWL("未发现 GATT 服务。")))
            setStatus(CWL("已连接，但未发现 GATT 服务。"))
            clearNIUDetection()
            return
        }
        for service in services {
            let button = makeRowButton("\(service.uuid.uuidString)\n\(service.isPrimary ? CWL("主服务") : CWL("次服务")) · 点击发现特征")
            button.addAction(UIAction { [weak self] _ in self?.discoverCharacteristics(of: service) }, for: .touchUpInside)
            servicesStack.addArrangedSubview(button)
        }
        let match = NiuBluetoothServiceIdentifier.match(serviceUUIDs: services.map { $0.uuid.uuidString })
        controllerPhase = .serviceDetected
        updateNIUDetection(match)
        if let match,
           let service = services.first(where: { $0.uuid.uuidString.lowercased() == match.serviceUUID.lowercased() }) {
            setStatus(CWL("已发现 \(services.count) 个 GATT 服务，自动检查小牛配套特征…"))
            discoverCharacteristics(of: service)
        } else {
            setStatus(CWL("已发现 \(services.count) 个 GATT 服务。点选服务只发现特征；通知需在小牛服务特征中手动开启，不写入。"))
        }
    }

    private func discoverCharacteristics(of service: CBService) {
        guard !isDisposed, let peripheral = connectedPeripheral else { return }
        if let match = niuMatch,
           service.uuid.uuidString.lowercased() == match.serviceUUID.lowercased() {
            switch notificationPhase {
            case .subscribing, .listening, .stopping:
                setStatus(CWL("通知已开启或正在切换，请先停止通知再重新发现小牛服务。"))
                return
            default:
                break
            }
        }
        selectedService = service
        characteristics.removeAll()
        clear(characteristicsStack)
        characteristicsStack.addArrangedSubview(makePlaceholder(CWL("正在发现特征…")))
        characteristicWorkItem?.cancel()
        let timeout = TimeInterval(settings.discoveryTimeoutSeconds)
        if let match = niuMatch,
           service.uuid.uuidString.lowercased() == match.serviceUUID.lowercased() {
            if notificationPhase != .off {
                resetNotificationState(disable: false)
            }
            characteristicPairStatus = .notChecked
            roleResolution = .notChecked
            notifyCharacteristic = nil
            transmitCharacteristic = nil
            updateNIUSummary()
            updateNotificationUI()
        }
        setStatus(CWL("正在发现服务 \(service.uuid.uuidString) 的特征…（\(Int(timeout)) 秒超时）"))
        peripheral.discoverCharacteristics(nil, for: service)
        let epoch = connectionEpoch
        let work = DispatchWorkItem { [weak self, weak peripheral] in
            guard let self, let peripheral,
                  !self.isDisposed, self.connectionEpoch == epoch,
                  self.connectedPeripheral === peripheral else { return }
            self.selectedService = nil
            self.clear(self.characteristicsStack)
            self.characteristicsStack.addArrangedSubview(self.makePlaceholder(CWL("发现特征超时。")))
            self.setStatus(CWL("发现特征超时，未继续读取或写入；通知未开启。"))
        }
        characteristicWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: work)
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didDiscoverCharacteristicsFor service: CBService,
                    error: Error?) {
        guard !isDisposed,
              connectedPeripheral === peripheral,
              selectedService?.uuid == service.uuid else { return }
        characteristicWorkItem?.cancel()
        characteristicWorkItem = nil
        if let error {
            setStatus(CWL("发现特征失败：\(error.localizedDescription)"))
            clear(characteristicsStack)
            characteristicsStack.addArrangedSubview(makePlaceholder(CWL("未发现特征。")))
            return
        }
        characteristics = service.characteristics ?? []
        clear(characteristicsStack)
        if characteristics.isEmpty {
            characteristicsStack.addArrangedSubview(makePlaceholder(CWL("该服务没有可发现的特征。")))
        } else {
            for characteristic in characteristics {
                let label = UILabel()
                label.font = .preferredFont(forTextStyle: .footnote)
                label.textColor = .secondaryLabel
                label.numberOfLines = 0
                label.text = "\(characteristic.uuid.uuidString)\n\(propertyText(characteristic.properties))"
                characteristicsStack.addArrangedSubview(label)
            }
        }
        updateNIUPairStatus(for: service)
        if let match = niuMatch,
           service.uuid.uuidString.lowercased() == match.serviceUUID.lowercased() {
            refreshCharacteristicRoles(for: service, peripheral: peripheral)
            setStatus(CWL("已发现 \(characteristics.count) 个特征。仅枚举 UUID 与属性；不读取、不写入，通知需手动开启。"))
        } else {
            updateRadioDetails(for: peripheral)
            updateNotificationUI()
            setStatus(CWL("已发现 \(characteristics.count) 个特征。仅枚举 UUID 与属性；不读取、不写入。"))
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard !isDisposed,
              connectedPeripheral === peripheral,
              connectionEpoch == notificationEpoch,
              let match = niuMatch,
              characteristic.service?.uuid.uuidString.lowercased() == match.serviceUUID.lowercased(),
              let notify = notifyCharacteristic,
              notify === characteristic else { return }
        notificationWorkItem?.cancel()
        notificationWorkItem = nil
        if let error {
            failNotificationState(error.localizedDescription)
            return
        }
        switch notificationPhase {
        case .subscribing:
            guard characteristic.isNotifying else {
                failNotificationState(CWL("设备未开启通知"))
                return
            }
            notificationPhase = .listening
            setStatus(CWL("通知已开启，仅显示包数与字节数；不写入，业务会话未接入。"))
        case .stopping:
            guard !characteristic.isNotifying else {
                failNotificationState(CWL("设备未停止通知"))
                return
            }
            notificationPhase = .stopped
            notificationPacketCount = 0
            notificationByteCount = 0
        case .listening:
            guard !characteristic.isNotifying else { return }
            notificationPhase = .stopped
            notificationPacketCount = 0
            notificationByteCount = 0
            invalidateNavigationTransport()
            setStatus(CWL("设备已停止通知；业务会话仍未接入。"))
        default:
            return
        }
        updateNotificationUI()
        if notificationPhase == .listening {
            rebuildNavigationTransport()
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard !isDisposed,
              connectedPeripheral === peripheral,
              connectionEpoch == notificationEpoch,
              notificationPhase == .listening,
              let match = niuMatch,
              characteristic.service?.uuid.uuidString.lowercased() == match.serviceUUID.lowercased(),
              let notify = notifyCharacteristic,
              notify === characteristic,
              characteristic.isNotifying else { return }
        if let error {
            failNotificationState(error.localizedDescription)
            return
        }
        notificationPacketCount += 1
        notificationByteCount += max(0, characteristic.value?.count ?? 0)
        updateNotificationUI()
        if let value = characteristic.value, let transport = navigationTransport {
            transport.deliverNotification(value, generation: navigationGeneration)
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didWriteValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        precondition(Thread.isMainThread)
        guard !isDisposed,
              connectedPeripheral === peripheral,
              notificationPhase == .listening,
              let channel = navigationChannel,
              channel.epoch == connectionEpoch,
              channel.characteristic === characteristic else { return }
        channel.didWriteValue(for: characteristic, error: error)
    }

    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard !isDisposed, connectedPeripheral === peripheral else { return }
        guard let match = niuMatch,
              invalidatedServices.contains(where: {
                  $0.uuid.uuidString.lowercased() == match.serviceUUID.lowercased()
              }) else { return }
        setStatus(CWL("小牛 GATT 服务已变化，已停止通知并断开连接。"))
        resetNotificationState(disable: true)
        central?.cancelPeripheralConnection(peripheral)
        finishConnectionState()
    }

    private func updateRadioDetails(for peripheral: CBPeripheral) {
        let withResponse = peripheral.maximumWriteValueLength(for: .withResponse)
        let withoutResponse = peripheral.maximumWriteValueLength(for: .withoutResponse)
        let withResponseText = withResponse > 0 ? "\(withResponse)" : CWL("未知")
        let withoutResponseText = withoutResponse > 0 ? "\(withoutResponse)" : CWL("未知")
        let transmitText: String
        if let roles = roleResolution.roles {
            if roles.transmitSupportsWrite {
                transmitText = CWL("TX 支持有响应写入")
            } else if roles.transmitSupportsWriteWithoutResponse {
                transmitText = CWL("TX 仅支持无响应写入（本页不使用）")
            } else {
                transmitText = CWL("TX 无写入属性")
            }
        } else if case .unavailable(let failure) = roleResolution {
            transmitText = CWL("TX 不可用：\(failure.guidance)")
        } else {
            transmitText = CWL("TX 未确认")
        }
        radioDetailsLabel.text = CWL("系统报告有响应写入观察上限 \(withResponseText) 字节（不是 MTU）；无响应写入 \(withoutResponseText) 字节。\(transmitText)。仅显示，不写入。")
    }

    private func propertyText(_ properties: CBCharacteristicProperties) -> String {
        var parts: [String] = []
        if properties.contains(.read) { parts.append(CWL("读")) }
        if properties.contains(.write) { parts.append(CWL("写")) }
        if properties.contains(.writeWithoutResponse) { parts.append(CWL("无响应写")) }
        if properties.contains(.notify) { parts.append(CWL("通知")) }
        if properties.contains(.indicate) { parts.append(CWL("指示")) }
        return parts.isEmpty ? CWL("无可枚举属性") : parts.joined(separator: " / ")
    }

    private func displayName(_ peripheral: CBPeripheral) -> String {
        peripheral.name ?? discoveredNames[peripheral.identifier] ?? CWL("未命名设备")
    }

    private func suspendForBackground() {
        stopScan()
        resetNotificationState(disable: true)
        if let peripheral = connectedPeripheral ?? connectingPeripheral {
            central?.cancelPeripheralConnection(peripheral)
        }
        finishConnectionState()
        setScanButtonTitle(CWL("重新扫描附近蓝牙设备"))
        setStatus(CWL("应用进入后台，扫描与连接已停止并清理。回到前台可重新扫描。"))
    }

    private func disposeBluetooth() {
        isDisposed = true
        connectionEpoch += 1
        scanWorkItem?.cancel(); scanWorkItem = nil
        connectWorkItem?.cancel(); connectWorkItem = nil
        discoveryWorkItem?.cancel(); discoveryWorkItem = nil
        characteristicWorkItem?.cancel(); characteristicWorkItem = nil
        if isScanning { central?.stopScan() }
        isScanning = false
        resetNotificationState(disable: true)
        navigationProvider = nil
        if let peripheral = connectedPeripheral ?? connectingPeripheral {
            peripheral.delegate = nil
            central?.cancelPeripheralConnection(peripheral)
        }
        central?.delegate = nil
        central = nil
        connectingPeripheral = nil
        connectedPeripheral = nil
        selectedService = nil
        characteristics.removeAll()
        controllerPhase = .disconnected
        connectedDeviceHash = nil
        clearNIUDetection()
        pendingScanRequest = false
    }

    // MARK: - Offline navigation JPEG preview

    private func buildOfflinePreview() {
        previewStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        previewGeneration += 1
        isLoopbackRunning = false
        previewFirstJPEGData = nil
        loopbackButton.isEnabled = true
        loopbackStatusLabel.text = CWL("文件传输 · 仅本地回环：尚未运行（将模拟 1 片丢失）。")
        let current = settings
        guard let sample = sampleNavigationImage(width: current.jpegWidth, height: current.jpegHeight) else {
            previewStack.addArrangedSubview(makePlaceholder(CWL("无法生成示例导航图。")))
            return
        }

        let resolution = previewProtocolResolution()
        let versionText = resolution.label
        let budget = current.protocolMTUBudget(protocolVersion: resolution.version)
        let effectivePayload = current.payloadLimit > 0
            ? min(current.payloadLimit, budget)
            : budget
        let payloadText = current.payloadLimit > 0
            ? "手动上限 \(current.payloadLimit)，有效 \(effectivePayload)"
            : "自动 \(effectivePayload)"

        var isFirst = true
        for (caption, quality) in [(CWL("首帧"), current.firstJPEGQuality), (CWL("后续"), current.subsequentJPEGQuality)] {
            guard let data = sample.jpegData(compressionQuality: CGFloat(quality) / 100),
                  let image = UIImage(data: data) else {
                previewStack.addArrangedSubview(makePlaceholder(CWL("\(caption) JPEG 生成失败。")))
                continue
            }
            if isFirst {
                previewFirstJPEGData = data
                isFirst = false
            }
            let estimate = current.previewEstimate(byteCount: data.count,
                                                   protocolVersion: resolution.version)
            let container = UIStackView()
            container.axis = .vertical
            container.spacing = 4

            let imageView = UIImageView(image: image)
            imageView.contentMode = .scaleAspectFit
            imageView.backgroundColor = .black
            imageView.layer.cornerRadius = 6
            imageView.clipsToBounds = true
            imageView.heightAnchor.constraint(equalToConstant: 150).isActive = true

            let skip = estimate.isSkipped
                ? CWL(" · 小于最小长度 \(current.minimumImageLength) 字节，按规则跳过")
                : ""
            let label = makePlaceholder(CWL("\(caption) · \(current.jpegWidth)×\(current.jpegHeight) · JPEG 质量 \(quality)% · \(data.count) 字节\(skip)\n元数据 \(estimate.metadataByteCount) 字节（\(current.jpegWidth)×\(current.jpegHeight)，\(data.count) 字节）· 有效载荷 \(estimate.payloadBudget) 字节 · 分片约 \(estimate.chunkCount) 片 · ACK 每 \(current.ackGroupSize) 片一组（约 \(estimate.ackGroupCount) 组）"))
            container.addArrangedSubview(imageView)
            container.addArrangedSubview(label)
            previewStack.addArrangedSubview(container)
        }

        let summary = makePlaceholder(CWL("协议：\(versionText) · MTU \(current.mtu) 字节（估算）· 有效载荷：\(payloadText) 字节 · 每组确认 \(current.ackGroupSize) 片。\n间隔估算：慢速 <30 km/h \(current.slowRefreshMilliseconds) ms；快速 ≥30 km/h \(current.fastRefreshMilliseconds) ms；忙时超时 \(current.busyTimeoutMilliseconds) ms。未读取 GPS 或车速，仅本地估算。"))
        previewStack.addArrangedSubview(summary)

        let note = makePlaceholder(CWL("以上为本地 JPEG 预览与传输估算，未发送任何蓝牙数据。手动协议、MTU、载荷或确认设置不会改变实际无线电 MTU 或车辆协议版本，也不写入任何蓝牙特征。"))
        previewStack.addArrangedSubview(note)
        previewStack.addArrangedSubview(loopbackButton)
        previewStack.addArrangedSubview(loopbackStatusLabel)
    }

    private func runLocalLoopback() {
        guard !isLoopbackRunning else { return }
        guard let data = previewFirstJPEGData else {
            loopbackStatusLabel.text = CWL("文件传输 · 仅本地回环：没有可用的首帧 JPEG。")
            return
        }
        let current = settings
        if data.count < current.minimumImageLength {
            loopbackStatusLabel.text = CWL("文件传输 · 仅本地回环：已跳过，JPEG \(data.count) 字节小于最小长度 \(current.minimumImageLength) 字节。")
            return
        }
        let generation = previewGeneration
        let resolution = previewProtocolResolution()
        let version = resolution.version
        let dropIndex: UInt16? = data.isEmpty ? nil : 0
        isLoopbackRunning = true
        loopbackButton.isEnabled = false
        loopbackStatusLabel.text = CWL("文件传输 · 仅本地回环：正在传输 \(data.count) 字节…（协议 \(resolution.label)）")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = NiuBLEProjectionLoopback.run(
                fileData: data,
                width: UInt16(current.jpegWidth),
                height: UInt16(current.jpegHeight),
                mtu: current.mtu,
                protocolVersion: version,
                minimumFileBytes: current.minimumImageLength,
                payloadLimit: current.payloadLimit > 0 ? current.payloadLimit : nil,
                chunkGroupSize: current.ackGroupSize,
                busyTimeout: TimeInterval(current.busyTimeoutMilliseconds) / 1000,
                simulateDropAt: dropIndex
            )
            DispatchQueue.main.async {
                guard let self, self.previewGeneration == generation else { return }
                self.isLoopbackRunning = false
                self.loopbackButton.isEnabled = true
                self.loopbackStatusLabel.text = self.loopbackStatus(result, protocolLabel: resolution.label)
            }
        }
    }

    private func loopbackStatus(_ result: NiuBLEProjectionLoopbackResult, protocolLabel: String) -> String {
        let drop = result.simulatedDropIndex.map { " · 模拟丢失 #\($0) 已重传" } ?? ""
        if result.completed, result.integrityVerified {
            return CWL("文件传输 · 仅本地回环：成功 · \(result.byteCount) 字节 · \(result.chunkCount) 片 · ACK \(result.ackGroupCount) 组 · 重传 \(result.retransmissionCount) 次 · 完整性一致 · 协议 \(protocolLabel)\(drop)")
        }
        let reason = result.error.map { String(describing: $0) } ?? CWL("未完成或完整性不一致")
        return CWL("文件传输 · 仅本地回环：失败 · \(result.byteCount) 字节 · \(result.chunkCount) 片 · ACK \(result.ackGroupCount) 组 · 重传 \(result.retransmissionCount) 次 · 完整性未通过 · 协议 \(protocolLabel) · \(reason)")
    }

    private func sampleNavigationImage(width: Int, height: Int) -> UIImage? {
        guard width > 0, height > 0 else { return nil }
        let size = CGSize(width: width, height: height)
        let base = CGSize(width: 345, height: 255)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            context.cgContext.saveGState()
            context.cgContext.scaleBy(x: size.width / base.width, y: size.height / base.height)

            let background = UIColor(red: 0.04, green: 0.07, blue: 0.10, alpha: 1)
            background.setFill()
            context.cgContext.fill(CGRect(origin: .zero, size: base))

            let route = UIBezierPath()
            route.move(to: CGPoint(x: 38, y: 214))
            route.addCurve(to: CGPoint(x: 188, y: 150),
                           controlPoint1: CGPoint(x: 74, y: 172),
                           controlPoint2: CGPoint(x: 150, y: 190))
            route.addCurve(to: CGPoint(x: 304, y: 86),
                           controlPoint1: CGPoint(x: 232, y: 110),
                           controlPoint2: CGPoint(x: 262, y: 118))
            UIColor(red: 0.10, green: 0.78, blue: 0.86, alpha: 1).setStroke()
            route.lineWidth = 12
            route.lineCapStyle = .round
            route.lineJoinStyle = .round
            route.stroke()

            let arrow = UIBezierPath()
            arrow.move(to: CGPoint(x: 304, y: 54))
            arrow.addLine(to: CGPoint(x: 330, y: 100))
            arrow.addLine(to: CGPoint(x: 286, y: 100))
            arrow.close()
            UIColor.white.setFill()
            arrow.fill()

            let title = CWL("导航示例")
            (title as NSString).draw(at: CGPoint(x: 22, y: 20), withAttributes: [
                .font: UIFont.boldSystemFont(ofSize: 24),
                .foregroundColor: UIColor.white
            ])
            let detail = CWL("\(width)×\(height) · 本地生成")
            (detail as NSString).draw(at: CGPoint(x: 22, y: 52), withAttributes: [
                .font: UIFont.systemFont(ofSize: 13),
                .foregroundColor: UIColor(white: 0.78, alpha: 1)
            ])
            let distance = CWL("左转 300 m")
            (distance as NSString).draw(at: CGPoint(x: 22, y: 112), withAttributes: [
                .font: UIFont.boldSystemFont(ofSize: 20),
                .foregroundColor: UIColor.white
            ])
            context.cgContext.restoreGState()
        }
    }
}
