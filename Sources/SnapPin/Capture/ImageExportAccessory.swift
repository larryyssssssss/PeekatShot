import AppKit
import SnapPinCore

@MainActor
final class ImageExportAccessory: NSObject, NSOpenSavePanelDelegate, NSTextFieldDelegate {
    private static let formats = ImageSaveFormat.allCases
    private let image: CGImage
    private let jpegQuality: Double
    private let original: URL?
    private weak var panel: NSSavePanel?
    private let disclosure = NSButton()
    private let optionsView = NSStackView()
    private let lockRatio = NSButton()
    private let resetSize = NSButton()
    private let widthField = NSTextField()
    private let heightField = NSTextField()
    private let placementPicker = NSPopUpButton()
    private let limitPicker = NSPopUpButton()
    private let limitField = NSTextField()
    private let unitPicker = NSPopUpButton()
    private let formatPicker = NSPopUpButton()
    private let summary = NSTextField(wrappingLabelWithString: "")
    private var editedWidth = true
    private var previousFormat: ImageSaveFormat?
    private var pending: Task<Void, Never>?
    private var previewID = UUID()
    private var preview: (ImageExport.Options, ImageExport.Result)?

    let view = NSStackView()

    init(image: CGImage, format: ImageSaveFormat, jpegQuality: Double, protecting original: URL?) {
        self.image = image
        self.jpegQuality = jpegQuality
        self.original = original
        super.init()

        lockRatio.setButtonType(.switch)
        lockRatio.title = L10n.t("Lock ratio", zh: "锁定比例")
        lockRatio.state = .on
        lockRatio.toolTip = L10n.t("Keep the original aspect ratio when changing either dimension.",
                                   zh: "修改任意一边时，按原图比例联动另一边。")
        lockRatio.target = self
        lockRatio.action = #selector(toggleRatioLock)
        resetSize.title = L10n.t("Reset size", zh: "恢复原尺寸")
        resetSize.bezelStyle = .inline
        resetSize.target = self
        resetSize.action = #selector(restoreOriginalSize)

        configure(placementPicker, title: L10n.t("Image placement", zh: "画面适配"), choices: [
            L10n.t("Fit with padding", zh: "完整保留并补边"),
            L10n.t("Crop to fill", zh: "裁剪填满")
        ])
        configure(limitPicker, title: L10n.t("File size limit", zh: "文件大小上限"), choices: [
            L10n.t("No limit", zh: "不限"), "256 KB", "1 MB", L10n.t("Custom", zh: "自定义")
        ])
        configure(unitPicker, title: L10n.t("Limit unit", zh: "大小单位"), choices: ["KB", "MB"])
        configure(formatPicker, title: L10n.t("File format", zh: "文件格式"), choices: Self.formats.map { $0.rawValue.uppercased() })
        formatPicker.selectItem(at: Self.formats.firstIndex(of: format) ?? 0)
        configure(widthField, title: L10n.t("Width (px)", zh: "宽度（像素）"), value: "\(image.width)", width: 62)
        configure(heightField, title: L10n.t("Height (px)", zh: "高度（像素）"), value: "\(image.height)", width: 62)
        configure(limitField, title: L10n.t("Custom file size limit", zh: "自定义文件大小上限"), value: "128", width: 74)

        view.orientation = .vertical
        view.alignment = .leading
        view.spacing = 6
        view.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        disclosure.title = L10n.t("Export Options", zh: "导出选项")
        disclosure.bezelStyle = .inline
        disclosure.imagePosition = .imageLeading
        disclosure.target = self
        disclosure.action = #selector(toggleOptions)
        view.addArrangedSubview(disclosure)

        optionsView.orientation = .vertical
        optionsView.alignment = .leading
        optionsView.spacing = 6
        view.addArrangedSubview(optionsView)
        optionsView.addArrangedSubview(row(L10n.t("Pixel size", zh: "像素尺寸"), [
            widthField, NSTextField(labelWithString: "×"), heightField, lockRatio, resetSize
        ]))
        optionsView.addArrangedSubview(row(L10n.t("Image placement", zh: "画面适配"), [placementPicker]))
        optionsView.addArrangedSubview(row(L10n.t("File size limit", zh: "文件大小上限"), [limitPicker, limitField, unitPicker]))
        optionsView.addArrangedSubview(row(L10n.t("File format", zh: "文件格式"), [formatPicker]))
        summary.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        summary.preferredMaxLayoutWidth = 390
        summary.setAccessibilityIdentifier("image-export-summary")
        view.addArrangedSubview(summary)
        view.widthAnchor.constraint(greaterThanOrEqualToConstant: 438).isActive = true
        setOptionsExpanded(true)
        controlsChanged(nil)
    }

    func install(in panel: NSSavePanel) {
        self.panel = panel
        panel.delegate = self
        panel.prompt = L10n.t("Save", zh: "保存")
        panel.nameFieldLabel = L10n.t("Save As:", zh: "存储为：")
        panel.allowedContentTypes = [format.contentType]
        setOptionsExpanded(false)
        panel.accessoryView = view
    }

    @objc private func toggleOptions() {
        setOptionsExpanded(optionsView.isHidden)
    }

    private func setOptionsExpanded(_ expanded: Bool) {
        optionsView.isHidden = !expanded
        disclosure.image = NSImage(systemSymbolName: expanded ? "chevron.down" : "chevron.right",
                                   accessibilityDescription: nil)
        disclosure.setAccessibilityValue(L10n.t(expanded ? "Expanded" : "Collapsed", zh: expanded ? "已展开" : "已折叠"))
        resizeAccessory()
    }

    private func resizeAccessory() {
        if panel != nil {
            view.frame.size = view.fittingSize
        }
    }

    private func configure(_ picker: NSPopUpButton, title: String, choices: [String]) {
        picker.addItems(withTitles: choices)
        picker.setAccessibilityLabel(title)
        picker.target = self
        picker.action = #selector(controlsChanged(_:))
    }

    private func configure(_ field: NSTextField, title: String, value: String, width: CGFloat) {
        field.stringValue = value
        field.setAccessibilityLabel(title)
        field.delegate = self
        field.widthAnchor.constraint(equalToConstant: width).isActive = true
    }

    private func row(_ title: String, _ fields: [NSView]) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        label.widthAnchor.constraint(equalToConstant: 105).isActive = true
        let row = NSStackView(views: [label] + fields)
        row.alignment = .firstBaseline
        row.spacing = 7
        return row
    }

    private var format: ImageSaveFormat { Self.formats[formatPicker.indexOfSelectedItem] }

    @objc private func controlsChanged(_ sender: NSPopUpButton?) {
        placementPicker.superview?.isHidden = lockRatio.state == .on
        let custom = limitPicker.indexOfSelectedItem == 3
        limitField.isHidden = !custom
        unitPicker.isHidden = !custom

        if sender === limitPicker {
            if limitPicker.indexOfSelectedItem > 0, previousFormat == nil {
                previousFormat = format
                formatPicker.selectItem(at: Self.formats.firstIndex(of: .jpeg) ?? 0)
            } else if limitPicker.indexOfSelectedItem == 0, let previousFormat {
                formatPicker.selectItem(at: Self.formats.firstIndex(of: previousFormat) ?? 0)
                self.previousFormat = nil
            }
        }
        if let panel, panel.allowedContentTypes != [format.contentType] {
            let name = panel.nameFieldStringValue
            let ext = (name as NSString).pathExtension.lowercased()
            let imageExtensions = ["png", "jpg", "jpeg", "tiff", "tif"]
            panel.allowedContentTypes = [format.contentType]
            panel.nameFieldStringValue = imageExtensions.contains(ext)
                ? (name as NSString).deletingPathExtension + "." + format.fileExtension
                : name
        }
        updatePreview()
    }

    @objc private func toggleRatioLock() {
        updateLinkedDimension()
        controlsChanged(nil)
    }

    @objc private func restoreOriginalSize() {
        widthField.stringValue = String(image.width)
        heightField.stringValue = String(image.height)
        editedWidth = true
        lockRatio.state = .on
        controlsChanged(nil)
    }

    func controlTextDidChange(_ obj: Notification) {
        if let field = obj.object as? NSTextField, field === widthField || field === heightField {
            editedWidth = field === widthField
            updateLinkedDimension()
        }
        updatePreview()
    }

    private func updateLinkedDimension() {
        guard lockRatio.state == .on else { return }
        let anchor = editedWidth ? widthField : heightField
        let value = dimension(from: anchor)
        let size: ImageExport.Size = editedWidth ? .width(value) : .height(value)
        guard let dimensions = try? ImageExport.dimensions(for: size, image: image) else { return }
        let other = editedWidth ? heightField : widthField
        other.stringValue = String(editedWidth ? dimensions.height : dimensions.width)
    }

    private func dimension(from field: NSTextField) -> Int {
        Int(field.stringValue.trimmingCharacters(in: .whitespaces)) ?? 0
    }

    private func readOptions() throws -> ImageExport.Options {
        let width = dimension(from: widthField)
        let height = dimension(from: heightField)
        guard width > 0, height > 0 else { throw ImageExport.Failure.invalidDimensions }

        let size: ImageExport.Size
        if lockRatio.state == .off {
            size = .fixed(width: width, height: height, crop: placementPicker.indexOfSelectedItem == 1)
        } else if width == image.width, height == image.height {
            size = .original
        } else {
            size = editedWidth ? .width(width) : .height(height)
        }
        let maximumBytes: Int?
        switch limitPicker.indexOfSelectedItem {
        case 1: maximumBytes = 256_000
        case 2: maximumBytes = 1_000_000
        case 3:
            let unit = unitPicker.indexOfSelectedItem == 0 ? 1000 : 1_000_000
            let value = limitField.stringValue.trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: ",", with: ".")
            guard let amount = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")),
                  value.range(of: #"^[0-9]+(\.[0-9]+)?$"#, options: .regularExpression) != nil,
                  amount * Decimal(unit) >= 1, amount * Decimal(unit) <= Decimal(Int32.max) else {
                throw validationError(L10n.t("Enter a valid file size limit.", zh: "请输入有效的文件大小上限。"))
            }
            maximumBytes = NSDecimalNumber(decimal: amount * Decimal(unit)).intValue
        default: maximumBytes = nil
        }
        return .init(size: size, format: format, maximumBytes: maximumBytes)
    }

    private func updatePreview() {
        pending?.cancel()
        pending = nil
        previewID = UUID()
        preview = nil
        do {
            let options = try readOptions()
            guard options.size != .original || options.maximumBytes != nil else {
                showSummary(pixelText(width: image.width, height: image.height) + " · " + format.rawValue.uppercased())
                return
            }

            showSummary(L10n.t("Calculating export size…", zh: "正在计算导出大小…"))
            let id = previewID
            pending = Task.detached(priority: .userInitiated) { [weak self, image, jpegQuality] in
                let result: Result<ImageExport.Result, Error>
                do {
                    try await Task.sleep(for: .milliseconds(180))
                    let output = try ImageExport.prepare(image, options: options, jpegQuality: jpegQuality)
                    try Task.checkCancellation()
                    result = .success(output)
                } catch is CancellationError {
                    return
                } catch {
                    result = .failure(error)
                }
                // NSSavePanel runs its own modal event loop.
                RunLoop.main.perform(inModes: [.default, .modalPanel]) { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.previewID == id else { return }
                        switch result {
                        case .success(let output):
                            self.preview = (options, output)
                            let fileSize = output.data.count < 1000
                                ? L10n.t("\(output.data.count) B", zh: "\(output.data.count) 字节")
                                : (Double(output.data.count) / 1000).formatted(.number.precision(.fractionLength(0...3))) + " KB"
                            self.showSummary(self.pixelText(width: output.width, height: output.height) + " · \(fileSize) · \(options.format.rawValue.uppercased())")
                        case .failure(let error):
                            self.showSummary(self.message(for: error), warning: true)
                        }
                    }
                }
            }
        } catch {
            showSummary(message(for: error), warning: true)
        }
    }

    private func pixelText(width: Int, height: Int) -> String {
        L10n.t("\(width) × \(height) px", zh: "\(width) × \(height) 像素")
    }

    private func showSummary(_ text: String, warning: Bool = false) {
        summary.stringValue = text
        summary.textColor = warning ? .systemRed : .secondaryLabelColor
        resizeAccessory()
    }

    private func message(for error: Error) -> String {
        switch error {
        case ImageExport.Failure.invalidDimensions:
            L10n.t("Enter positive pixel dimensions. The output can have up to 64 million pixels.",
                   zh: "请输入大于 0 的像素尺寸，输出最多 6400 万像素。")
        case ImageExport.Failure.unachievableLimit:
            L10n.t("The image exceeds the limit. Try smaller dimensions, JPEG, or a higher limit.",
                   zh: "当前规格无法达到大小上限。请减小像素尺寸、改用 JPEG 或提高上限。")
        case ImageExport.Failure.encoding:
            L10n.t("Could not encode this image.", zh: "无法编码这张图片。")
        default: error.localizedDescription
        }
    }

    func panel(_ sender: Any, validate url: URL) throws {
        try validateDestination(url)
    }

    private func validateDestination(_ url: URL) throws {
        if let original, original.resolvingSymlinksInPath() == url.resolvingSymlinksInPath() {
            throw validationError(L10n.t("Choose a different filename for the copy", zh: "请使用不同的文件名保存副本"))
        }
        do {
            let options = try readOptions()
            if options.size != .original || options.maximumBytes != nil {
                guard let preview, preview.0 == options else {
                    throw validationError(summary.stringValue)
                }
            }
        } catch {
            throw validationError(message(for: error))
        }
    }

    func write(to url: URL) throws {
        try validateDestination(url)
        if let preview {
            try preview.1.data.write(to: url, options: .atomic)
        } else {
            try ImageExport.writeOriginal(image, to: url, format: format, jpegQuality: jpegQuality)
        }
    }

    func cancel() {
        previewID = UUID()
        pending?.cancel()
    }

    private func validationError(_ message: String) -> NSError {
        NSError(domain: "PeekatShot.ImageExport", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
