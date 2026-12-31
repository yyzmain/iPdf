import AppKit
import PDFKit

extension Reader {
    @objc func exportDocument() { ExportPanel().show(self, currentOnly: false) }
    @objc func exportCurrentPage() { ExportPanel().show(self, currentOnly: true) }
}

private final class ExportPanel: NSObject, NSTextFieldDelegate {
    let format = NSPopUpButton()
    let scope = NSPopUpButton()
    let range = NSTextField()
    let mode = NSSegmentedControl(labels: ["每页一张", "拼接长图"], trackingMode: .selectOne, target: nil, action: nil)
    let dpi = NSPopUpButton()
    let quality = NSSlider(value: 90, minValue: 1, maxValue: 100, target: nil, action: nil)
    let summary = NSTextField(labelWithString: "")
    private let panel = NSPanel(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
    private lazy var confirm = NSButton(title: "导出…", target: self, action: #selector(accept))
    private let percent = NSTextField(labelWithString: "")
    var count = 0, current = 0
    var kind: ExportFormat { ExportFormat.allCases[format.indexOfSelectedItem] }
    private lazy var rangeRow = field("页码", range)
    private lazy var imageRow = field("图片模式", mode)
    private lazy var dpiRow = field("分辨率", dpi)
    private lazy var qualityRow = field("图片质量", row([quality, percent]))
    private lazy var form = row([field("导出格式", format), field("页面范围", scope),
                                 rangeRow, imageRow, dpiRow, qualityRow], vertical: true)

    private func field(_ title: String, _ control: NSView) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        label.textColor = .secondaryLabelColor
        label.alignment = .right
        label.widthAnchor.constraint(equalToConstant: 60).isActive = true
        control.widthAnchor.constraint(equalToConstant: 236).isActive = true
        let line = row([label, control])
        line.spacing = 14
        return line
    }

    @objc private func accept() { NSApp.stopModal(withCode: .OK) }
    @objc private func cancel() { NSApp.stopModal(withCode: .cancel) }
    @objc private func updateQuality() { percent.stringValue = "\(quality.integerValue)%" }

    private func configurePanel(_ parent: NSWindow) -> Bool {
        panel.title = "导出"
        panel.isReleasedWhenClosed = false
        mode.segmentStyle = .rounded
        mode.selectedSegmentBezelColor = .controlAccentColor
        mode.font = .systemFont(ofSize: 13, weight: .medium)
        mode.segmentDistribution = .fillEqually
        percent.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        percent.alignment = .right
        percent.widthAnchor.constraint(equalToConstant: 40).isActive = true
        quality.target = self
        quality.action = #selector(updateQuality)
        updateQuality()
        form.spacing = 14
        summary.font = .systemFont(ofSize: 12)
        let back = NSButton(title: "取消", target: self, action: #selector(cancel))
        back.keyEquivalent = "\u{1b}"
        confirm.keyEquivalent = "\r"
        for button in [back, confirm] { button.widthAnchor.constraint(equalToConstant: 76).isActive = true }
        let divider = NSBox()
        divider.boxType = .separator
        divider.widthAnchor.constraint(equalToConstant: 310).isActive = true
        let footer = row([summary, NSView(), back, confirm])
        footer.widthAnchor.constraint(equalToConstant: 310).isActive = true
        let content = row([form, divider, footer], vertical: true)
        content.spacing = 18
        content.edgeInsets = NSEdgeInsets(top: 22, left: 24, bottom: 18, right: 24)
        content.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView()
        container.addSubview(content)
        content.leadingAnchor.constraint(equalTo: container.leadingAnchor).isActive = true
        content.topAnchor.constraint(equalTo: container.topAnchor).isActive = true
        panel.contentView = container
        update()
        let frame = parent.frame
        panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.midY - panel.frame.height / 2))
        panel.setFrame(panel.constrainFrameRect(panel.frame, to: parent.screen), display: false)
        defer { panel.orderOut(nil) }
        return NSApp.runModal(for: panel) == .OK
    }

    func selection() -> [Int] {
        if scope.indexOfSelectedItem == 0 { return Array(0..<count) }
        if scope.indexOfSelectedItem == 1 { return [current] }
        var indices = IndexSet()
        for part in range.stringValue.replacingOccurrences(of: "，", with: ",").components(separatedBy: ",") {
            let pair = part.components(separatedBy: "-").map { $0.trimmingCharacters(in: .whitespaces) }
            guard pair.count <= 2, let a = Int(pair[0]), let b = Int(pair.last!),
                  a >= 1, b >= a, b <= count else { return [] }
            indices.insert(integersIn: (a - 1)..<b)
        }
        return Array(indices)
    }

    func controlTextDidChange(_ obj: Notification) { update() }

    @objc func update() {
        rangeRow.isHidden = scope.indexOfSelectedItem != 2
        imageRow.isHidden = !kind.image
        for (index, symbol) in ["rectangle.stack", "rectangle.portrait"].enumerated() {
            let icon = mode.selectedSegment == index ? "checkmark.circle.fill" : symbol
            mode.setImage(NSImage(systemSymbolName: icon, accessibilityDescription: nil), forSegment: index)
        }
        dpiRow.isHidden = !kind.image
        qualityRow.isHidden = kind != .jpg
        let n = selection().count
        confirm.isEnabled = n > 0
        summary.stringValue = n == 0 ? "页码无效" :
            "\(n) 页 · \(kind.image && mode.selectedSegment == 0 ? n : 1) 个文件"
        summary.textColor = n == 0 ? .systemRed : .secondaryLabelColor
        if let content = panel.contentView?.subviews.first {
            let size = panel.frameRect(forContentRect: NSRect(origin: .zero, size: content.fittingSize)).size
            var frame = panel.frame
            frame.origin.y += frame.height - size.height
            frame.size = size
            panel.setFrame(frame, display: true)
        }
    }

    func show(_ reader: Reader, currentOnly: Bool) {
        guard let doc = reader.pdf.document, let url = doc.documentURL,
              let page = reader.pdf.currentPage, let window = reader.window else { return }
        count = doc.pageCount
        current = doc.index(for: page)
        format.addItems(withTitles: ["PNG 图片", "JPEG 图片", "TXT 纯文本", "RTF 富文本", "PDF 文档"])
        scope.addItems(withTitles: ["全部页面（共 \(count) 页）", "当前页面（第 \(current + 1) 页）", "指定页面"])
        scope.selectItem(at: currentOnly ? 1 : 0)
        range.placeholderString = "例如 1-3,5,8"
        range.delegate = self
        dpi.addItems(withTitles: ["72 DPI", "150 DPI", "300 DPI", "600 DPI"])
        format.selectItem(at: prefs.integer(forKey: "exportFormat"))
        dpi.selectItem(at: prefs.object(forKey: "exportDPI") as? Int ?? 1)
        mode.selectedSegment = prefs.integer(forKey: "exportMode")
        quality.doubleValue = prefs.object(forKey: "exportQuality") as? Double ?? 90
        for control: NSControl in [format, scope, mode] {
            control.target = self
            control.action = #selector(update)
        }
        guard configurePanel(window) else { return }
        guard doc.allowsCopying, kind != .pdf || doc.allowsDocumentAssembly else {
            return Self.warn("此文档的权限不允许该导出操作。")
        }
        let name = url.deletingPathExtension().lastPathComponent
        let job = DocumentExporter(format: kind, pages: selection(), dpi: [72,150,300,600][dpi.indexOfSelectedItem],
                                   quality: quality.doubleValue / 100, stitch: mode.selectedSegment == 1, name: name)
        let target: URL
        if job.batch {
            let panel = NSOpenPanel()
            panel.title = "选择导出文件夹"
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            panel.prompt = "导出"
            guard panel.runModal() == .OK, let folder = panel.url else { return }
            var dest = folder.appendingPathComponent(name)
            var index = 2
            while FileManager.default.fileExists(atPath: dest.path) {
                dest = folder.appendingPathComponent("\(name) \(index)")
                index += 1
            }
            target = dest
        } else {
            let panel = NSSavePanel()
            panel.title = "保存导出文件"
            panel.nameFieldLabel = "存储为："
            panel.prompt = "保存"
            panel.allowedContentTypes = [kind.type]
            panel.nameFieldStringValue = name + (kind == .pdf ? "-提取" : "") + "." + kind.rawValue
            guard panel.runModal() == .OK, let dest = panel.url else { return }
            guard dest.resolvingSymlinksInPath() != url.resolvingSymlinksInPath(),
                  ((try? dest.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier) as? NSObject)?.isEqual(try? url.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier) != true else {
                return Self.warn("请选择与源文件不同的文件名。")
            }
            target = dest
        }
        prefs.set(format.indexOfSelectedItem, forKey: "exportFormat")
        prefs.set(dpi.indexOfSelectedItem, forKey: "exportDPI")
        prefs.set(mode.selectedSegment, forKey: "exportMode")
        prefs.set(quality.doubleValue, forKey: "exportQuality")
        let status = NSAlert()
        status.messageText = "正在导出…"
        status.addButton(withTitle: "取消")
        let bar = NSProgressIndicator(frame: NSRect(x: 0, y: 0, width: 280, height: 18))
        bar.isIndeterminate = false
        bar.observedProgress = job.progress
        status.accessoryView = bar
        status.beginSheetModal(for: window) { result in
            if result == .alertFirstButtonReturn { job.progress.cancel() }
        }
        DocumentExporter.queue.async {
            let result = Result { try job.write(doc, to: target) }
            DispatchQueue.main.async {
                if status.window.sheetParent != nil { window.endSheet(status.window, returnCode: .OK) }
                switch result {
                case .success:
                    let done = NSAlert()
                    done.messageText = "导出完成"
                    done.informativeText = target.path
                    done.addButton(withTitle: "完成")
                    done.addButton(withTitle: "在 Finder 中显示")
                    if done.runModal() == .alertSecondButtonReturn {
                        NSWorkspace.shared.activateFileViewerSelecting([target])
                    }
                case .failure(let error):
                    if !(error is CancellationError) { Self.warn(error.localizedDescription) }
                }
            }
        }
    }

    static func warn(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "无法导出"
        alert.informativeText = message
        alert.runModal()
    }
}
