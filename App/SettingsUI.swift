import UIKit
import ImageIO

/// A pull-down choice with the subset of the UISegmentedControl API the app uses, so a setting can
/// switch from segments to a menu without touching the code that reads it.
final class ChoiceMenu: UIControl {
    struct Group {
        let title: String
        let indices: [Int]
        /// Extra entries shown after the group's choices. They never change the selected index.
        var shortcuts: [Shortcut] = []
    }
    struct Shortcut {
        let title: String
        let run: () -> Void
    }
    /// Groups reference the original flat indices, preserving callers and saved selections.
    var leadingGroups: [Group] = [] { didSet { refresh() } }
    var groups: [Group] = [] { didSet { refresh() } }
    var searchShortcut: Shortcut? { didSet { refresh() } }
    private var items: [String]
    private let wrapsTitle: Bool
    private var accessoryWidthLimit: CGFloat = .greatestFiniteMagnitude
    private var disabledItems = Set<Int>()
    /// Menu-only titles per index; the button and callers keep reading `items`.
    private var menuTitles: [Int: String] = [:]
    private let button = UIButton(type: .system)
    var selectedSegmentIndex: Int = 0 { didSet { refresh() } }
    /// Position pickers can reapply the selected corner after a free drag.
    var reappliesSelection = false
    var numberOfSegments: Int { items.count }
    var selectedTitle: String { items.indices.contains(selectedSegmentIndex) ? items[selectedSegmentIndex] : "" }

    init(items: [String], wrapsTitle: Bool = false) {
        self.items = items
        self.wrapsTitle = wrapsTitle
        super.init(frame: .zero)
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: "chevron.up.chevron.down",
                                      withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote, scale: .small))
        configuration.imagePlacement = .trailing; configuration.imagePadding = 4
        configuration.titleLineBreakMode = wrapsTitle ? .byWordWrapping : .byTruncatingTail
        if wrapsTitle { configuration.titleAlignment = .trailing }
        configuration.baseForegroundColor = .secondaryLabel
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 0)
        button.configuration = configuration
        button.titleLabel?.numberOfLines = wrapsTitle ? 0 : 1
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        if wrapsTitle { button.contentHorizontalAlignment = .trailing }
        button.showsMenuAsPrimaryAction = true
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)
        NSLayoutConstraint.activate([button.leadingAnchor.constraint(equalTo: leadingAnchor), button.trailingAnchor.constraint(equalTo: trailingAnchor),
                                     button.topAnchor.constraint(equalTo: topAnchor), button.bottomAnchor.constraint(equalTo: bottomAnchor)])
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func replaceItems(_ titles: [String]) {
        items = titles
        refresh()
    }

    func setTitle(_ title: String?, forSegmentAt index: Int) {
        guard items.indices.contains(index) else { return }
        items[index] = title ?? ""; refresh()
    }
    /// Changes only the pull-down label; `selectedTitle`, saved output and callers stay unchanged.
    func setMenuTitle(_ title: String?, forSegmentAt index: Int) {
        guard items.indices.contains(index) else { return }
        menuTitles[index] = (title?.isEmpty ?? true) ? nil : title
        refresh()
    }
    func setEnabled(_ enabled: Bool, forSegmentAt index: Int) {
        if enabled { disabledItems.remove(index) } else { disabledItems.insert(index) }
        refresh()
    }
    override var isEnabled: Bool { didSet { button.isEnabled = isEnabled } }
    override var intrinsicContentSize: CGSize {
        let measured = button.intrinsicContentSize
        guard let configuration = button.configuration else { return measured }
        let font = button.titleLabel?.font ?? .preferredFont(forTextStyle: .body)
        let titleWidth = (selectedTitle as NSString).size(withAttributes: [.font: font]).width
        let insets = configuration.contentInsets
        let imageWidth = configuration.image.map { $0.size.width + configuration.imagePadding } ?? 0
        let width = ceil(titleWidth + insets.leading + insets.trailing + imageWidth + 2)
        let naturalWidth = max(measured.width, width)
        guard wrapsTitle else { return CGSize(width: naturalWidth, height: measured.height) }
        let limit = min(naturalWidth, accessoryWidthLimit)
        let textWidth = max(1, limit - insets.leading - insets.trailing - imageWidth)
        let text = (selectedTitle as NSString).boundingRect(
            with: CGSize(width: textWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil)
        return CGSize(width: limit, height: ceil(max(font.lineHeight, text.height) + insets.top + insets.bottom))
    }
    override func sizeThatFits(_ size: CGSize) -> CGSize { intrinsicContentSize }

    func fitAccessory(tableWidth: CGFloat, title: String, hasIcon: Bool) {
        guard wrapsTitle, tableWidth > 0 else { return }
        let font = UIFont.preferredFont(forTextStyle: .body)
        let titleWidth = ceil((title as NSString).size(withAttributes: [.font: font]).width)
        // Leave room for the grouped table insets, cell margins and the leading icon.
        let reservedWidth = titleWidth + (hasIcon ? 42 : 0) + 114
        accessoryWidthLimit = max(72, tableWidth * 0.30, tableWidth - reservedWidth)
        invalidateIntrinsicContentSize()
    }

    func setInlineWidth(_ width: CGFloat) {
        let limit = max(44, floor(width))
        guard wrapsTitle, limit != accessoryWidthLimit else { return }
        accessoryWidthLimit = limit
        invalidateIntrinsicContentSize()
    }

    private func refresh() {
        button.configuration?.title = selectedTitle
        func action(_ index: Int) -> UIAction {
            UIAction(title: menuTitles[index] ?? items[index], attributes: disabledItems.contains(index) ? .disabled : [],
                     state: index == selectedSegmentIndex ? .on : .off) { [weak self] _ in
                guard let self, self.reappliesSelection || self.selectedSegmentIndex != index else { return }
                self.selectedSegmentIndex = index
                self.sendActions(for: .valueChanged)
            }
        }
        func groupMenu(_ group: Group) -> UIMenu? {
            let indices = group.indices.filter { items.indices.contains($0) }
            let shortcuts = group.shortcuts.map { shortcut in
                UIAction(title: shortcut.title) { _ in shortcut.run() }
            }
            guard !indices.isEmpty || !shortcuts.isEmpty else { return nil }
            return UIMenu(title: group.title,
                          image: indices.contains(selectedSegmentIndex) ? UIImage(systemName: "checkmark") : nil,
                          options: group.title.isEmpty ? .displayInline : [],
                          children: indices.map(action) + shortcuts)
        }
        let grouped = Set((groups + leadingGroups).flatMap(\.indices))
        var children: [UIMenuElement] = items.indices.filter { !grouped.contains($0) }.map(action)
        children.append(contentsOf: groups.compactMap(groupMenu))
        let leading: [UIMenuElement] = leadingGroups.flatMap { group -> [UIMenuElement] in
            if group.title.isEmpty { return group.indices.filter { items.indices.contains($0) }.map(action) }
            return groupMenu(group).map { [$0] } ?? []
        }
        if !leading.isEmpty { children.insert(UIMenu(title: "", options: .displayInline, children: leading), at: 0) }
        if let shortcut = searchShortcut {
            children.insert(UIAction(title: shortcut.title, image: UIImage(systemName: "magnifyingglass")) { _ in
                shortcut.run()
            }, at: 0)
        }
        button.menu = UIMenu(children: children)
        invalidateIntrinsicContentSize()
        // As a table accessory view the frame is not managed by Auto Layout.
        if let superview { frame.size = intrinsicContentSize; superview.setNeedsLayout() }
    }
}

/// Keep the entire current selection visible when the localized title or value is long.
final class HomeSettingsShortcut: UIControl {
    private let image = UIImageView()
    private let name = UILabel()
    private let value = UILabel()
    private let text = UIStackView()
    private let chevron = UIImageView(image: UIImage(systemName: "chevron.forward"))

    init(title: String, symbol: String, color: UIColor) {
        super.init(frame: .zero)
        image.image = SettingsIcon.image(symbol, color)
        image.contentMode = .scaleAspectFit
        image.widthAnchor.constraint(equalToConstant: 28).isActive = true
        image.heightAnchor.constraint(equalTo: image.widthAnchor).isActive = true
        name.font = .preferredFont(forTextStyle: .body)
        value.font = .preferredFont(forTextStyle: .body)
        value.textColor = .secondaryLabel
        for label in [name, value] {
            label.numberOfLines = 0
            label.adjustsFontForContentSizeCategory = true
            text.addArrangedSubview(label)
        }
        name.text = title
        name.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        value.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        value.setContentHuggingPriority(.defaultLow, for: .horizontal)
        chevron.tintColor = .tertiaryLabel
        chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .footnote, scale: .small)
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [image, text, chevron])
        row.axis = .horizontal
        row.spacing = 8
        row.alignment = .center
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        let height = heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        height.priority = .defaultHigh
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor), height
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = title
        updateLayout()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override var isEnabled: Bool {
        didSet {
            alpha = isEnabled ? 1 : 0.65
            chevron.isHidden = !isEnabled
        }
    }
    override var isHighlighted: Bool { didSet { if isEnabled { alpha = isHighlighted ? 0.55 : 1 } } }
    func display(_ detail: String?, title: String? = nil, icon: UIImage? = nil) {
        if let icon { image.image = icon }
        if let title { name.text = title; accessibilityLabel = title }
        value.text = detail
        accessibilityValue = detail
        updateLayout()
    }
    override func layoutSubviews() {
        updateLayout()
        super.layoutSubviews()
    }
    private func updateLayout() {
        let content = ((name.text ?? "") + (value.text ?? "")) as NSString
        let font = UIFont.preferredFont(forTextStyle: .body)
        let narrow = bounds.width > 0 && content.size(withAttributes: [.font: font]).width + 68 > bounds.width
        let vertical = narrow || traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let axis: NSLayoutConstraint.Axis = vertical ? .vertical : .horizontal
        if text.axis != axis || text.spacing == 0 {
            text.axis = axis
            text.spacing = vertical ? 2 : 8
            value.textAlignment = vertical ? .natural : .right
        }
    }
}

/// A status line whose text changes while a settings page is open; the page re-measures its row.
final class StatusLabel: UILabel {
    static let didChange = Notification.Name("CarWithinStatusLabelDidChange")
    override var text: String? {
        didSet { if text != oldValue { NotificationCenter.default.post(name: Self.didChange, object: self) } }
    }
}

final class NiuHomeStatusLabel: UILabel {
    var didChange: ((String?) -> Void)?
    override var text: String? { didSet { didChange?(text) } }

    // Keep the phone header at two lines. Long diagnostics remain readable below the action.
    let overflowDetail: UILabel = {
        let label = UILabel()
        label.numberOfLines = 0
        label.textColor = .secondaryLabel
        label.font = .preferredFont(forTextStyle: .footnote)
        label.isHidden = true
        label.isAccessibilityElement = false
        return label
    }()

    override func layoutSubviews() {
        super.layoutSubviews()
        guard numberOfLines == 2, bounds.width > 0 else { return }
        if overflowDetail.text != text { overflowDetail.text = text }
        let size = overflowDetail.sizeThatFits(CGSize(width: bounds.width, height: .greatestFiniteMagnitude))
        let hidden = size.height <= bounds.height + 1
        if overflowDetail.isHidden != hidden { overflowDetail.isHidden = hidden }
    }
}

/// Account vehicle and output preset can differ. Never infer the output from the artwork.
final class NiuHomeVehicleButton: UIControl {
    private let gradient = CAGradientLayer()
    private let photo = UIImageView()
    private let light = CAGradientLayer()
    private let landscape = CALayer()
    private let fade = CAGradientLayer()
    private let name = UILabel()
    private let subtitle = UILabel()
    private let preset = UILabel()
    private let chevron = UIImageView(image: UIImage(systemName: "chevron.right"))
    private let link = UIButton(type: .system)
    private var request: Task<Void, Never>?
    private var generation: UInt64?
    private var fallback: UIImage?
    private var artwork: UIImage?

    // Reserve the chevron's width so long vehicle names don't rewrap on start.
    override var isEnabled: Bool { didSet { chevron.alpha = isEnabled ? 1 : 0 } }
    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.85 : 1 } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button
        layer.cornerRadius = 24
        layer.cornerCurve = .continuous
        clipsToBounds = true
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        layer.insertSublayer(gradient, at: 0)
        layer.borderWidth = 0.8
        layer.borderColor = UIColor.white.withAlphaComponent(0.09).cgColor
        light.type = .radial
        light.startPoint = CGPoint(x: 0.8, y: 0.30)
        light.endPoint = CGPoint(x: 1.37, y: 1.39)
        layer.addSublayer(light)
        landscape.contentsGravity = .resizeAspectFill
        landscape.masksToBounds = true
        landscape.contents = Self.cover
        layer.addSublayer(landscape)
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        fade.locations = [0, 0.36, 0.73]
        layer.addSublayer(fade)
        name.font = .preferredFont(forTextStyle: .title2).withBoldHomeWeight
        subtitle.font = .preferredFont(forTextStyle: .footnote)
        preset.font = .preferredFont(forTextStyle: .footnote).withBoldHomeWeight
        for label in [name, subtitle, preset] {
            label.numberOfLines = 0
            label.adjustsFontForContentSizeCategory = true
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        let selection = UIStackView(arrangedSubviews: [preset, chevron])
        selection.alignment = .center
        selection.spacing = 4
        link.configuration = .filled()
        link.configuration?.cornerStyle = .capsule
        link.configuration?.buttonSize = .small
        link.configuration?.imagePadding = 5
        link.configuration?.titleLineBreakMode = .byWordWrapping
        link.titleLabel?.numberOfLines = 0
        link.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let labels = UIStackView(arrangedSubviews: [name, subtitle, selection, link])
        labels.axis = .vertical
        labels.alignment = .leading
        labels.spacing = 6
        labels.setCustomSpacing(20, after: subtitle)
        labels.isUserInteractionEnabled = false
        photo.contentMode = .scaleAspectFit
        // The downloaded bitmap's pixel dimensions must never drive the height of the card.
        photo.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        photo.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        photo.layer.shadowColor = UIColor.black.cgColor
        photo.layer.shadowOpacity = 0.22
        photo.layer.shadowOffset = CGSize(width: 0, height: 6)
        photo.layer.shadowRadius = 6
        for child in [labels, photo] {
            child.translatesAutoresizingMaskIntoConstraints = false
            addSubview(child)
        }
        let minimum = heightAnchor.constraint(greaterThanOrEqualToConstant: 174)
        minimum.priority = .defaultHigh
        let preferred = heightAnchor.constraint(equalToConstant: 174)
        preferred.priority = UILayoutPriority(300)
        preferred.isActive = true
        let top = labels.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 18)
        top.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            minimum, top, labels.centerYAnchor.constraint(equalTo: centerYAnchor),
            labels.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            labels.trailingAnchor.constraint(equalTo: photo.leadingAnchor, constant: -5),
            photo.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.445),
            photo.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            photo.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 4),
            photo.heightAnchor.constraint(equalTo: heightAnchor, multiplier: 0.76)
        ])
        if #available(iOS 17.0, *) {
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (button: NiuHomeVehicleButton, _: UITraitCollection) in
                button.refreshArtwork()
            }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        light.frame = bounds
        landscape.frame = CGRect(x: bounds.width * 0.35, y: 0, width: bounds.width * 0.65, height: bounds.height)
        fade.frame = bounds
        CATransaction.commit()
    }

    // Use only the scenic part of the banner, without the second wordmark.
    private static let cover: CGImage? = {
        guard let data = NSDataAsset(name: "niu_home_cover")?.data, let image = UIImage(data: data)?.cgImage else { return nil }
        let x = image.width * 56 / 100
        return image.cropping(to: CGRect(x: x, y: 0, width: image.width - x, height: image.height))
    }()

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if #available(iOS 17.0, *) { return }
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            refreshArtwork()
        }
    }

    func display(_ model: String, connection: String, bluetooth: Bool, icon: String) {
        let signedIn = NiuKqiCloudMemorySession.current()?.isUsable() == true
        let label = signedIn ? (NiuKqiCredentialVault.shared.selectedVehicle() ?? "") : ""
        let account = label.components(separatedBy: " · SN ").first ?? ""
        let parts = account.components(separatedBy: " · ")
        let title = parts.first ?? ""
        var detail = parts.dropFirst().joined(separator: " · ")
        if !title.isEmpty && detail.hasPrefix(title) { detail.removeFirst(title.count) }
        let brand = CWL("小牛")
        let prefix = CWL("一键配置 · {1}", [""])
        let displayModel = model.hasPrefix(prefix) ? String(model.dropFirst(prefix.count)) : model
        let shortModel = displayModel.hasPrefix(brand + " ") ? String(displayModel.dropFirst(brand.count + 1)) : displayModel
        let primary = title.isEmpty ? shortModel : title
        let branded = primary.hasPrefix("小牛") || primary.uppercased().hasPrefix("NIU ")
        name.text = primary.isEmpty ? brand : (branded ? primary : "\(brand) \(primary)")
        subtitle.text = detail.trimmingCharacters(in: .whitespaces)
        subtitle.isHidden = subtitle.text?.isEmpty != false
        preset.text = model.isEmpty ? CWL("选择车型预设") : (title.isEmpty ? CWL("车型预设") : shortModel)
        link.isHidden = connection.isEmpty
        link.configuration?.title = connection
        link.configuration?.image = UIImage(systemName: bluetooth ? "antenna.radiowaves.left.and.right" : "wifi",
                                            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12))
        accessibilityLabel = [CWL("当前车型"), account, model, connection].filter { !$0.isEmpty }.joined(separator: " · ")
        fallback = UIImage(named: icon)?.withRenderingMode(.alwaysTemplate)
        refreshArtwork()
    }

    private func refreshArtwork() {
        let dark = traitCollection.userInterfaceStyle == .dark
        let ink: UIColor = dark ? .white : UIColor(red: 0.08, green: 0.16, blue: 0.25, alpha: 1)
        name.textColor = ink
        subtitle.textColor = ink.withAlphaComponent(0.78)
        preset.textColor = ink
        chevron.tintColor = ink
        photo.tintColor = ink.withAlphaComponent(0.76)
        link.configuration?.baseForegroundColor = ink
        link.configuration?.baseBackgroundColor = UIColor.white.withAlphaComponent(dark ? 0.11 : 0.55)
        let start = dark ? UIColor(red: 0.125, green: 0.176, blue: 0.25, alpha: 1)
                         : UIColor(red: 0.886, green: 0.925, blue: 0.965, alpha: 1)
        let end = dark ? UIColor(red: 0.063, green: 0.098, blue: 0.137, alpha: 1)
                       : UIColor(red: 0.725, green: 0.812, blue: 0.89, alpha: 1)
        let glow = dark ? UIColor(red: 0.31, green: 0.396, blue: 0.49, alpha: 1)
                        : UIColor(red: 0.965, green: 0.984, blue: 1, alpha: 1)
        gradient.colors = [start.cgColor, end.cgColor]
        light.colors = [glow.cgColor, glow.withAlphaComponent(0).cgColor]
        fade.colors = [start.cgColor, start.cgColor, start.withAlphaComponent(0).cgColor]
        let current = NiuKqiCloudMemorySession.current()
        let revision = current?.generation ?? NiuKqiCloudMemorySession.currentGeneration()
        guard revision != generation else {
            showArtwork()
            return
        }
        request?.cancel()
        generation = revision
        artwork = nil
        showArtwork()
        request = Task { [weak self] in
            let art = await NiuHomeArtLoader.shared.load(current, generation: revision)
            guard !Task.isCancelled, let self, let art,
                  NiuKqiCloudMemorySession.currentGeneration() == revision else { return }
            self.artwork = UIImage(cgImage: art)
            self.showArtwork()
        }
    }

    private func showArtwork() {
        let useCover = artwork == nil && Self.cover != nil
        landscape.isHidden = !useCover
        fade.isHidden = !useCover
        photo.image = useCover ? nil : (artwork ?? fallback)
    }
}

private extension UIFont {
    var withBoldHomeWeight: UIFont {
        guard let bold = fontDescriptor.withSymbolicTraits(.traitBold) else { return self }
        return UIFont(descriptor: bold, size: pointSize)
    }
}

actor NiuHomeArtLoader {
    static let shared = NiuHomeArtLoader()
    private var pending: (generation: UInt64, task: Task<CGImage?, Never>)?
    private let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    private var portrait: URL { directory.appendingPathComponent("niu-home-selected-v1") }
    private var legacy: URL { directory.appendingPathComponent("niu-home-last.png") }

    // Share an in-flight request between login and Home. Never use another scooter's
    // cutout while a vehicle is selected. Signed-out Home may reuse the last one.
    func load(_ account: NiuKqiCloudMemorySnapshot?, generation: UInt64, selected: NiuVehicleArt? = nil) async -> CGImage? {
        guard generation == NiuKqiCloudMemorySession.currentGeneration() else { return nil }
        if let pending, pending.generation == generation { return await pending.task.value }
        pending?.task.cancel()
        pending = nil
        let owner = account.map { NiuVehicleArt.portraitOwner($0.sn) }
        if let file = try? Data(contentsOf: portrait),
           let png = NiuVehicleArt.cachedPNG(file, owner: owner),
           let source = CGImageSourceCreateWithData(png as CFData, nil),
           let image = CGImageSourceCreateImageAtIndex(source, 0, nil) { return image }
        guard let account, let owner else {
            guard let source = CGImageSourceCreateWithURL(legacy as CFURL, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        guard account.generation == generation, account.isUsable() else { return nil }
        let task = Task { await self.fetch(account, selected: selected, owner: owner) }
        pending = (generation, task)
        let image = await task.value
        if pending?.generation == generation { pending = nil }
        return image
    }

    private func remember(_ image: CGImage, generation: UInt64, owner: Data) {
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(bytes as CFMutableData, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination), !Task.isCancelled,
              NiuKqiCloudMemorySession.currentGeneration() == generation else { return }
        do {
            try (owner + (bytes as Data)).write(to: portrait, options: .atomic)
            try? FileManager.default.removeItem(at: legacy)
        } catch { /* A cache write failure must not prevent displaying the image. */ }
    }

    private func fetch(_ account: NiuKqiCloudMemorySnapshot, selected: NiuVehicleArt?, owner: Data) async -> CGImage? {
        var art = selected ?? NiuVehicleArt()
        if selected == nil {
            let vehicle = NiuKqiBoundVehicle(sn: account.sn, name: "", model: "")
            art = await NiuKqiCloud.fetchFeatures(account.session, vehicle: vehicle).art
        }
        if !Task.isCancelled, art.homeImages.isEmpty,
           let list = try? await NiuKqiCloud.fetchBoundVehicles(account.session),
           let bound = list.first(where: { $0.sn == account.sn }) {
            art = bound.art
        }
        for url in art.homeImages {
            guard !Task.isCancelled, NiuKqiCloudMemorySession.currentGeneration() == account.generation else { return nil }
            guard let data = try? await NiuKqiCloud.downloadArtwork(url),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: 800
                  ] as CFDictionary) else { continue }
            // The official cutouts can have large asymmetric transparent margins.
            let w = thumbnail.width, h = thumbnail.height
            guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                  let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { continue }
            context.draw(thumbnail, in: CGRect(x: 0, y: 0, width: w, height: h))
            var x0 = w, x1 = -1, y0 = h, y1 = -1
            for y in 0..<h {
                for x in 0..<w where bytes[(y * w + x) * 4 + 3] > 12 {
                    x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
                }
            }
            if x1 > x0 && y1 > y0,
               let cropped = thumbnail.cropping(to: CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)) {
                remember(cropped, generation: account.generation, owner: owner)
                return cropped
            }
        }
        return nil
    }
}

enum NiuHomeStyle {
    static let red = UIColor(red: 223 / 255, green: 0, blue: 31 / 255, alpha: 1)

    @MainActor static func revealPreview(_ view: UIView) {
        guard !UIAccessibility.isReduceMotionEnabled, view.window != nil else { return }
        view.alpha = 0
        UIView.animate(withDuration: 0.2, delay: 0, options: [.allowUserInteraction, .curveEaseOut]) {
            view.alpha = 1
        }
    }

    @MainActor static func setActive(_ active: Bool, button: UIButton, waiting: Bool = false) {
        let fill: UIColor = active ? .secondarySystemFill : red
        button.tintColor = fill
        button.configuration?.baseBackgroundColor = fill
        button.configuration?.background.image = active ? nil : projectionFill
        button.configuration?.baseForegroundColor = active ? .label : .white
        button.configuration?.showsActivityIndicator = waiting
        button.configuration?.image = active
            ? UIImage(systemName: waiting ? "xmark" : "stop.fill")?.withTintColor(red, renderingMode: .alwaysOriginal)
            : UIImage(systemName: "play.fill")
        button.layer.shadowOpacity = active ? 0 : 0.24
    }

    @MainActor private static let projectionFill = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 32)).image { renderer in
        let colors = [UIColor(red: 0.985, green: 0.035, blue: 0.208, alpha: 1).cgColor,
                      red.cgColor, UIColor(red: 0.827, green: 0, blue: 0.125, alpha: 1).cgColor]
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                     colors: colors as CFArray, locations: [0, 0.69, 1]) {
            renderer.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 160, y: 32), options: [])
        }
    }

    @MainActor static func styleProjectionButton(_ button: UIButton) {
        button.tintColor = red
        button.configuration?.background.image = projectionFill
        button.configuration?.background.imageContentMode = .scaleToFill
        button.configuration?.baseBackgroundColor = red
        button.configuration?.baseForegroundColor = .white
        button.configuration?.cornerStyle = .capsule
        button.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var result = incoming
            result.font = UIFont.preferredFont(forTextStyle: .headline)
            return result
        }
        button.layer.shadowColor = red.cgColor
        button.layer.shadowOpacity = 0.26
        button.layer.shadowRadius = 7
        button.layer.shadowOffset = CGSize(width: 0, height: 4)
    }
}

/// Rounded, colored icon tiles in the style of the iOS Settings app.
enum SettingsIcon {
    private static var cache: [String: UIImage] = [:]
    private static let tileSize = CGSize(width: 29, height: 29)
    private static let tileCornerRadius: CGFloat = 7
    static func image(_ symbol: String, _ color: UIColor) -> UIImage {
        let key = "\(symbol)|\(color.description)"
        if let cached = cache[key] { return cached }
        let size = Self.tileSize
        let image = UIGraphicsImageRenderer(size: size).image { renderer in
            let tile = UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: Self.tileCornerRadius)
            if symbol.hasPrefix("niu_"), let vehicle = UIImage(named: symbol) {
                // Use the red background and the warm white C from the app icon.
                let context = renderer.cgContext
                func gradient(_ top: UIColor, _ bottom: UIColor, in rect: CGRect) {
                    guard let fill = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                                colors: [top.cgColor, bottom.cgColor] as CFArray, locations: nil) else { return }
                    context.drawLinearGradient(fill, start: CGPoint(x: 0, y: rect.minY),
                                               end: CGPoint(x: 0, y: rect.maxY), options: [])
                }
                tile.addClip()
                gradient(UIColor(red: 254 / 255, green: 1 / 255, blue: 51 / 255, alpha: 1),
                         NiuHomeStyle.red, in: tile.bounds)
                let scale = min(25 / vehicle.size.width, 21 / vehicle.size.height)
                let width = vehicle.size.width * scale
                let height = vehicle.size.height * scale
                let rect = CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
                context.beginTransparencyLayer(auxiliaryInfo: nil)
                vehicle.withTintColor(.white, renderingMode: .alwaysOriginal).draw(in: rect)
                context.setBlendMode(.sourceIn)
                gradient(UIColor(red: 1, green: 250 / 255, blue: 250 / 255, alpha: 1),
                         UIColor(red: 249 / 255, green: 220 / 255, blue: 224 / 255, alpha: 1), in: rect)
                context.endTransparencyLayer()
                return
            }
            color.setFill()
            tile.fill()
            if symbol == "niu.phone-hotspot" {
                UIColor.white.setStroke()
                UIColor.white.setFill()
                let center = CGPoint(x: 14.5, y: 14.5)
                for radius: CGFloat in [4.7, 8.2, 11.7] {
                    let ring = UIBezierPath(arcCenter: center, radius: radius,
                                            startAngle: .pi * 2 / 3, endAngle: .pi * 7 / 3, clockwise: true)
                    ring.lineWidth = 1.8
                    ring.lineCapStyle = .round
                    ring.stroke()
                }
                UIBezierPath(ovalIn: CGRect(x: 12.7, y: 12.7, width: 3.6, height: 3.6)).fill()
                return
            }
            let configuration = UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
            let image = UIImage(systemName: symbol, withConfiguration: configuration)
                ?? UIImage(systemName: "circle.grid.2x2.fill", withConfiguration: configuration)
            if let glyph = image?.withTintColor(.white, renderingMode: .alwaysOriginal) {
                let fitted = glyph.size.width > 22 ? CGSize(width: 22, height: glyph.size.height * 22 / glyph.size.width) : glyph.size
                glyph.draw(in: CGRect(x: (size.width - fitted.width) / 2, y: (size.height - fitted.height) / 2, width: fitted.width, height: fitted.height))
            }
        }
        cache[key] = image
        return image
    }

    /// Preserves the original colors while fitting a supplied image into the standard 29 pt tile.
    static func preview(_ image: UIImage) -> UIImage {
        let size = Self.tileSize
        let rendered = UIGraphicsImageRenderer(size: size).image { _ in
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size),
                         cornerRadius: Self.tileCornerRadius).addClip()
            let sourceSize = image.size
            guard sourceSize.width > 0, sourceSize.height > 0 else { return }
            let scale = max(size.width / sourceSize.width, size.height / sourceSize.height)
            let drawSize = CGSize(width: sourceSize.width * scale, height: sourceSize.height * scale)
            image.draw(in: CGRect(x: (size.width - drawSize.width) / 2,
                                  y: (size.height - drawSize.height) / 2,
                                  width: drawSize.width, height: drawSize.height))
        }
        return rendered.withRenderingMode(.alwaysOriginal)
    }
}

struct SettingsRow {
    enum Kind {
        /// Opens another page.
        case page(() -> UIViewController)
        /// A switch, choice menu or other small control at the trailing edge.
        case control(UIView)
        /// A tappable row.
        case action(() -> Void)
        /// A full-width custom view (text field row, status text, log).
        case view(UIView)
        /// Read-only title and value.
        case info
        /// Opens the full explanation for the current settings section.
        case details(String)
    }
    var title: String
    var icon: (symbol: String, color: UIColor)?
    var detail: (() -> String?)?
    var kind: Kind
    var destructive = false
    var opensExternalLink = false
    var checked: (() -> Bool)?
    var expansionState: (() -> Bool)?
    var isPrimaryAction = false
    var onDelete: (() -> Void)?
    var onShare: (() -> Void)? = nil
    var onRename: (() -> Void)? = nil
    var editOnHold: (() -> Void)? = nil
    var subtitle: (() -> String?)?
    var leadingImage: UIImage? = nil
    var searchAliases: [String] = []

    func searchable(_ names: String...) -> Self {
        var copy = self
        copy.searchAliases = names
        return copy
    }

    func primaryAction(_ active: Bool = true) -> Self {
        var copy = self
        copy.isPrimaryAction = active
        return copy
    }

    var displayIcon: (symbol: String, color: UIColor)? {
        if let icon { return icon }
        if destructive { return ("exclamationmark.triangle.fill", .systemRed) }
        switch kind {
        case .page: return ("square.grid.2x2", .systemBlue)
        case .control: return ("slider.horizontal.3", .systemIndigo)
        case .action: return checked == nil ? ("ellipsis.circle", .systemBlue) : nil
        case .details: return ("info.circle", .systemGray)
        case .info: return nil
        case .view: return nil
        }
    }

    static func page(_ title: String, icon: (String, UIColor)? = nil, detail: (() -> String?)? = nil, _ make: @escaping () -> UIViewController) -> Self {
        SettingsRow(title: title, icon: icon, detail: detail, kind: .page(make))
    }
    static func control(_ title: String, icon: (String, UIColor)? = nil, _ control: UIView) -> Self {
        SettingsRow(title: title, icon: icon, kind: .control(control))
    }
    static func action(_ title: String, icon: (String, UIColor)? = nil, destructive: Bool = false, detail: (() -> String?)? = nil,
                       _ run: @escaping () -> Void) -> Self {
        SettingsRow(title: title, icon: icon, detail: detail, kind: .action(run), destructive: destructive)
    }
    static func externalLink(_ title: String, icon: (String, UIColor), detail: String? = nil, _ open: @escaping () -> Void) -> Self {
        SettingsRow(title: title, icon: icon, detail: { detail }, kind: .action(open), opensExternalLink: true)
    }
    static func view(_ view: UIView) -> Self { SettingsRow(title: "", kind: .view(view)) }
    static func info(_ title: String, _ value: String, icon: (String, UIColor)? = nil) -> Self {
        SettingsRow(title: title, icon: icon, detail: { value }, kind: .info)
    }

    static func details(_ text: String) -> Self {
        SettingsRow(title: CWL("详细说明"), icon: ("info.circle", .systemGray), kind: .details(text))
    }

    static func guide(_ title: String, icon: (String, UIColor), _ description: String) -> Self {
        SettingsRow(title: title, icon: icon, kind: .info, subtitle: { description })
    }

    /// "Title ............ [text field]" as a full-width row.
    static func field(_ title: String, _ field: UITextField, placeholder: String? = nil,
                      icon: (String, UIColor)? = nil) -> Self {
        let label = UILabel(); label.text = title
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        field.borderStyle = .none; field.textAlignment = .right; field.clearButtonMode = .whileEditing
        field.autocorrectionType = .no; field.autocapitalizationType = .none
        field.smartQuotesType = .no; field.smartDashesType = .no; field.spellCheckingType = .no
        field.accessibilityLabel = title
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if let placeholder { field.placeholder = placeholder }
        field.textColor = .secondaryLabel
        let row = UIStackView(arrangedSubviews: [iconView(icon ?? ("pencil", .systemGray)), label, field])
        row.alignment = .center
        row.spacing = 12
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
        return .view(row)
    }
    /// Secondary text shown as its own row (live status lines).
    static func note(_ text: String, icon: (String, UIColor)? = nil) -> Self {
        let label = UILabel()
        label.text = text
        label.numberOfLines = 0
        label.font = .preferredFont(forTextStyle: .footnote)
        label.textColor = .secondaryLabel
        return note(label, icon: icon)
    }

    static func note(_ label: UILabel, icon: (String, UIColor)? = nil) -> Self {
        label.font = .preferredFont(forTextStyle: .footnote); label.textColor = .secondaryLabel; label.numberOfLines = 0
        guard let icon else { return .view(label) }
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [iconView(icon), label])
        row.spacing = 12
        row.alignment = .center
        return .view(row)
    }

    /// Short explanation for an opt-in switch or lifecycle row, capped at two lines; full text stays in the section details.
    @MainActor
    static func switchHint(_ text: String, icon: (String, UIColor)? = ("info.circle", .systemGray)) -> Self {
        let label = UILabel()
        label.text = text
        let row = note(label, icon: icon)
        label.numberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.adjustsFontForContentSizeCategory = true
        return row
    }

    /// 29 pt icon tile for custom view rows; never compressed, centered against the row content.
    private static func iconView(_ icon: (String, UIColor)) -> UIImageView {
        let view = UIImageView(image: SettingsIcon.image(icon.0, icon.1))
        view.contentMode = .center
        view.setContentHuggingPriority(.required, for: .horizontal)
        view.setContentCompressionResistancePriority(.required, for: .horizontal)
        return view
    }
}

struct SettingsSection {
    var header: String?
    var headerImage: String?
    var footer: String?
    var details: String?
    var rows: [SettingsRow]
    init(_ header: String?, headerImage: String? = nil, footer: String? = nil, details: String? = nil, _ rows: [SettingsRow]) {
        self.headerImage = headerImage
        self.header = header; self.footer = footer; self.details = details
        if let details, !details.isEmpty {
            self.rows = rows + [.details(details)]
        } else {
            self.rows = rows
        }
    }
    init(footer: String?, details: String? = nil, _ rows: [SettingsRow]) { self.init(nil, footer: footer, details: details, rows) }
    init(_ rows: [SettingsRow]) { self.init(nil, footer: nil, details: nil, rows) }
}

/// One settings page. Sections are rebuilt each time the page appears, so details stay current.
final class SettingsPageController: UITableViewController, UIGestureRecognizerDelegate, UISearchResultsUpdating {
    private var searchResults: ((String) -> [SettingsSection])?

    func enableSearch(placeholder: String = CWL("搜索设置"), _ results: @escaping (String) -> [SettingsSection]) {
        searchResults = results
        let search = UISearchController(searchResultsController: nil)
        search.obscuresBackgroundDuringPresentation = false
        search.searchBar.placeholder = placeholder
        search.searchResultsUpdater = self
        definesPresentationContext = true
        navigationItem.searchController = search
        navigationItem.hidesSearchBarWhenScrolling = false
    }

    func updateSearchResults(for searchController: UISearchController) {
        if isViewLoaded { reload() }
    }
    private let build: () -> [SettingsSection]
    private var sections: [SettingsSection] = []
    private var cells: [IndexPath: UITableViewCell] = [:]
    private var reloadPending = false
    private var layoutPending = false
    var onAppear: (() -> Void)?
    var onLeave: (() -> Void)?
    private var initialRow: String?

    /// Resolve a search destination only after the active mode has built the real rows.
    func focusing(_ title: String) -> Self {
        initialRow = title
        return self
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard let title = initialRow else { return }
        initialRow = nil
        for (section, group) in sections.enumerated() {
            guard let row = group.rows.firstIndex(where: { $0.title == title }) else { continue }
            let path = IndexPath(row: row, section: section)
            tableView.scrollToRow(at: path, at: .middle, animated: false)
            tableView.layoutIfNeeded()
            guard let cell = tableView.cellForRow(at: path) else { return }
            UIAccessibility.post(notification: .layoutChanged, argument: cell)
            // Keep UIKit's inset-grouped background intact, including after a theme change.
            let highlight = UIView(frame: cell.bounds.insetBy(dx: 6, dy: 4))
            highlight.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            highlight.isUserInteractionEnabled = false
            highlight.layer.cornerRadius = 12
            highlight.layer.cornerCurve = .continuous
            highlight.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.14)
            cell.addSubview(highlight)
            UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.8,
                           delay: 0.45, options: [.allowUserInteraction], animations: {
                highlight.alpha = 0
            }, completion: { _ in
                highlight.removeFromSuperview()
            })
            return
        }
    }

    init(title: String, build: @escaping () -> [SettingsSection]) {
        self.build = build
        super.init(style: .insetGrouped)
        self.title = title
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(editHeldRow(_:)))
        hold.delegate = self
        tableView.addGestureRecognizer(hold)
        tableView.keyboardDismissMode = .interactive
        navigationItem.largeTitleDisplayMode = .never
        NotificationCenter.default.addObserver(self, selector: #selector(statusChanged(_:)), name: StatusLabel.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(editingEnded(_:)), name: UITextField.textDidEndEditingNotification, object: nil)
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reload()
        onAppear?()
    }
    override func viewWillDisappear(_ animated: Bool) {
        view.endEditing(true)
        super.viewWillDisappear(animated)
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        onLeave?()
    }
    func reload() {
        // Reparenting shared fields mid-edit interrupts the cursor and marked text (e.g. Pinyin).
        guard !containsEditingField(tableView) else { reloadPending = true; return }
        reloadPending = false
        let search = navigationItem.searchController
        let term = search?.searchBar.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if search?.isActive == true, !term.isEmpty, let searchResults {
            sections = searchResults(term)
        } else {
            sections = build()
        }
        cells.removeAll()
        tableView.reloadData()
    }
    private func containsEditingField(_ view: UIView) -> Bool {
        if let field = view as? UITextField, field.isFirstResponder { return true }
        return view.subviews.contains { containsEditingField($0) }
    }
    @objc private func editingEnded(_ note: Notification) {
        guard let field = note.object as? UITextField, field.isDescendant(of: tableView) else { return }
        // Wait for focus to move to the next field before deciding whether it is safe to rebuild.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.containsEditingField(self.tableView) else { return }
            if self.reloadPending { self.reload() }
            if self.layoutPending {
                self.layoutPending = false
                UIView.performWithoutAnimation { self.tableView.performBatchUpdates(nil) }
            }
        }
    }
    func refreshDetails() {
        for indexPath in tableView.indexPathsForVisibleRows ?? [] {
            let row = sections[indexPath.section].rows[indexPath.row]
            guard let detail = row.subtitle ?? row.detail,
                  let cell = tableView.cellForRow(at: indexPath),
                  var content = cell.contentConfiguration as? UIListContentConfiguration else { continue }
            let updated = detail()
            guard content.secondaryText != updated else { continue }
            content.secondaryText = updated
            cell.contentConfiguration = content
        }
    }
    @objc private func statusChanged(_ note: Notification) {
        guard let label = note.object as? UIView, label.isDescendant(of: tableView) else { return }
        guard !containsEditingField(tableView) else { layoutPending = true; return }
        UIView.performWithoutAnimation { tableView.performBatchUpdates(nil) }
    }

    override func numberOfSections(in tableView: UITableView) -> Int { sections.count }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { sections[section].rows.count }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? { sections[section].header }
    override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard let name = sections[section].headerImage, let image = UIImage(named: name) else { return nil }
        let header = UITableViewHeaderFooterView(reuseIdentifier: nil)
        var config = UIListContentConfiguration.groupedHeader()
        config.text = sections[section].header
        config.image = image
        config.imageProperties.tintColor = .secondaryLabel
        config.imageProperties.maximumSize = CGSize(width: 27, height: 18)
        config.imageToTextPadding = 8
        header.contentConfiguration = config
        return header
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? { sections[section].footer }

    override func tableView(_ tableView: UITableView, willDisplayFooterView view: UIView, forSection section: Int) {
        guard let footer = view as? UITableViewHeaderFooterView else { return }
        let limited = sections.indices.contains(section) && sections[section].details != nil
        let lines = limited ? 4 : 0
        footer.textLabel?.numberOfLines = lines
        footer.textLabel?.lineBreakMode = limited ? .byTruncatingTail : .byWordWrapping
        if var content = footer.contentConfiguration as? UIListContentConfiguration {
            content.textProperties.numberOfLines = lines
            footer.contentConfiguration = content
        }
        footer.setNeedsLayout()
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if let cell = cells[indexPath] { return cell }
        // Controls are shared objects owned by the main screen, so cells are never reused.
        let row = sections[indexPath.section].rows[indexPath.row]
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.selectionStyle = .none
        if case .view(let custom) = row.kind {
            custom.removeFromSuperview()
            custom.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(custom)
            let margins = cell.contentView.layoutMarginsGuide
            NSLayoutConstraint.activate([custom.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
                custom.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
                custom.topAnchor.constraint(equalTo: margins.topAnchor), custom.bottomAnchor.constraint(equalTo: margins.bottomAnchor)])
        } else {
            let subtitle = row.subtitle?()
            let value = subtitle ?? row.detail?()
            let width = tableView.bounds.width
            let font = UIFont.preferredFont(forTextStyle: .body)
            let needed = ((row.title + (value ?? "")) as NSString).size(withAttributes: [.font: font]).width
            let stacked = subtitle != nil || (value != nil && (traitCollection.preferredContentSizeCategory.isAccessibilityCategory ||
                needed > width - (row.displayIcon == nil ? 112 : 154)))
            var content = stacked ? UIListContentConfiguration.subtitleCell() : UIListContentConfiguration.valueCell()
            content.text = row.title
            content.textProperties.numberOfLines = 0
            content.secondaryText = value
            content.secondaryTextProperties.numberOfLines = 0
            if stacked {
                content.secondaryTextProperties.color = .secondaryLabel
            }
            if let leadingImage = row.leadingImage {
                content.image = leadingImage
            } else if let icon = row.displayIcon {
                if icon.symbol.hasPrefix("niu_"), let vehicle = UIImage(named: icon.symbol) {
                    content.image = vehicle
                    content.imageProperties.tintColor = icon.color
                    content.imageProperties.maximumSize = CGSize(width: 32, height: 22)
                    content.imageToTextPadding = 12
                } else {
                    content.image = SettingsIcon.image(icon.symbol, icon.color)
                }
            }
            if row.destructive { content.textProperties.color = .systemRed }
            switch row.kind {
            case .page:
                cell.accessoryType = .disclosureIndicator; cell.selectionStyle = .default
            case .control(let control):
                control.removeFromSuperview()
                (control as? ChoiceMenu)?.fitAccessory(tableWidth: tableView.bounds.width, title: row.title, hasIcon: row.displayIcon != nil)
                control.translatesAutoresizingMaskIntoConstraints = true
                control.sizeToFit()
                cell.accessoryView = control
            case .action:
                cell.selectionStyle = .default
                if let expanded = row.expansionState {
                    let indicator = UIImageView(image: UIImage(systemName: expanded() ? "chevron.up" : "chevron.down"))
                    indicator.tintColor = .secondaryLabel
                    indicator.sizeToFit()
                    cell.accessoryView = indicator
                    cell.accessibilityValue = expanded() ? CWL("收起") : CWL("展开")
                } else if row.opensExternalLink {
                    let indicator = UIImageView(image: UIImage(systemName: "arrow.up.right"))
                    indicator.tintColor = .secondaryLabel
                    indicator.sizeToFit()
                    cell.accessoryView = indicator
                    cell.accessibilityHint = CWL("打开外部链接")
                }
                if !row.destructive, row.icon == nil, row.checked == nil { content.textProperties.color = .tintColor }
            case .details:
                cell.selectionStyle = .default
                cell.accessoryType = .disclosureIndicator
                content.textProperties.color = .tintColor
            case .view, .info:
                break
            }
            if row.isPrimaryAction {
                content.textProperties.font = .preferredFont(forTextStyle: .headline)
                content.textProperties.color = .tintColor
            }
            if let checked = row.checked { cell.accessoryType = checked() ? .checkmark : .none }
            cell.contentConfiguration = content
        }
        cells[indexPath] = cell
        return cell
    }

    private func editAction(at point: CGPoint) -> (() -> Void)? {
        guard let path = tableView.indexPathForRow(at: point),
              sections.indices.contains(path.section),
              sections[path.section].rows.indices.contains(path.row) else { return nil }
        return sections[path.section].rows[path.row].editOnHold
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        editAction(at: touch.location(in: tableView)) != nil
    }

    @objc private func editHeldRow(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, let edit = editAction(at: gesture.location(in: tableView)) else { return }
        view.endEditing(true)
        edit()
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let row = sections[indexPath.section].rows[indexPath.row]
        switch row.kind {
        case .page(let make):
            view.endEditing(true)
            navigationController?.pushViewController(make(), animated: true)
        case .action(let run):
            view.endEditing(true)
            if let search = navigationItem.searchController, search.isActive {
                // Close the search presentation before opening a sheet from a result.
                search.dismiss(animated: true) {
                    search.isActive = false
                    run()
                }
                return
            }
            run()
            if row.checked != nil || row.detail != nil { reload() }
        case .details(let text):
            view.endEditing(true)
            SettingsDetailsPresenter.present(from: self, text: text)
        default: break
        }
    }

    private func presentDeleteConfirmation(title: String, delete: @escaping () -> Void,
                                           completion: @escaping (Bool) -> Void) {
        let confirmation = UIAlertController(title: CWL("删除“{1}”？", [String(describing: title)]),
                                             message: CWL("删除后无法撤销。"), preferredStyle: .alert)
        confirmation.addAction(UIAlertAction(title: CWL("取消"), style: .cancel) { _ in completion(false) })
        confirmation.addAction(UIAlertAction(title: CWL("删除"), style: .destructive) { [weak self] _ in
            delete()
            self?.reload()
            completion(true)
        })
        present(confirmation, animated: true)
    }

    override func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let row = sections[indexPath.section].rows[indexPath.row]
        var actions: [UIContextualAction] = []
        if let edit = row.editOnHold {
            let action = UIContextualAction(style: .normal, title: CWL("编辑")) { _, _, done in
                done(true)
                DispatchQueue.main.async(execute: edit)
            }
            action.backgroundColor = .systemBlue
            actions.append(action)
        }
        if let share = row.onShare {
            let action = UIContextualAction(style: .normal, title: CWL("分享")) { _, _, done in
                share()
                done(true)
            }
            action.backgroundColor = .systemBlue
            actions.append(action)
        }
        if let rename = row.onRename {
            let action = UIContextualAction(style: .normal, title: CWL("改名")) { _, _, done in
                rename()
                done(true)
            }
            action.backgroundColor = .systemOrange
            actions.append(action)
        }
        if let delete = row.onDelete {
            let action = UIContextualAction(style: .destructive, title: CWL("删除")) { [weak self] _, _, done in
                guard let self else { done(false); return }
                self.presentDeleteConfirmation(title: row.title, delete: delete, completion: done)
            }
            actions.append(action)
        }
        guard !actions.isEmpty else { return nil }
        let configuration = UISwipeActionsConfiguration(actions: actions)
        configuration.performsFirstActionWithFullSwipe = false
        return configuration
    }

    override func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath,
                            point: CGPoint) -> UIContextMenuConfiguration? {
        let row = sections[indexPath.section].rows[indexPath.row]
        if row.editOnHold != nil { return nil }
        var children: [UIMenuElement] = []
        if let share = row.onShare {
            children.append(UIAction(title: CWL("分享"), image: UIImage(systemName: "square.and.arrow.up")) { _ in
                DispatchQueue.main.async(execute: share)
            })
        }
        if let rename = row.onRename {
            children.append(UIAction(title: CWL("编辑名称"), image: UIImage(systemName: "pencil")) { _ in
                DispatchQueue.main.async(execute: rename)
            })
        }
        if let delete = row.onDelete {
            let title = row.title
            children.append(UIAction(title: CWL("删除"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                guard let self else { return }
                DispatchQueue.main.async {
                    self.presentDeleteConfirmation(title: title, delete: delete, completion: { _ in })
                }
            })
        }
        guard !children.isEmpty else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            UIMenu(children: children)
        }
    }
}

/// Readable, selectable page for the full explanation behind a concise settings summary.
final class SettingsDetailsViewController: UIViewController {
    private let text: String

    init(title: String, text: String) {
        self.text = text
        super.init(nibName: nil, bundle: nil)
        self.title = title
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        let textView = UITextView()
        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.isEditable = false
        textView.isSelectable = true
        textView.backgroundColor = .clear
        textView.textColor = .label
        textView.font = .preferredFont(forTextStyle: .body)
        textView.adjustsFontForContentSizeCategory = true
        textView.textContainerInset = UIEdgeInsets(top: 20, left: 16, bottom: 24, right: 16)
        textView.text = text
        textView.accessibilityLabel = title
        view.addSubview(textView)
        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            textView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            textView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])
    }

    @objc private func close() {
        dismiss(animated: true)
    }

    func makeCloseButton() -> UIBarButtonItem {
        UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(close))
    }
}

@MainActor
enum SettingsDetailsPresenter {
    static func present(from host: UIViewController, text: String, title: String = CWL("详细说明")) {
        host.view.endEditing(true)
        let controller = SettingsDetailsViewController(title: title, text: text)
        if let navigation = host.navigationController {
            navigation.pushViewController(controller, animated: true)
        } else {
            let navigation = UINavigationController(rootViewController: controller)
            // Form sheet is also safe on iPad and never needs popover anchors.
            navigation.modalPresentationStyle = .formSheet
            controller.navigationItem.leftBarButtonItem = controller.makeCloseButton()
            host.present(navigation, animated: true)
        }
    }
}
