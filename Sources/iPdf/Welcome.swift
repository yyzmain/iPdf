import AppKit

extension Reader {
    func welcomeView() -> NSView {
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.widthAnchor.constraint(equalToConstant: 116).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 116).isActive = true
        let title = NSTextField(labelWithString: "iPdf")
        title.font = .systemFont(ofSize: 34, weight: .bold)
        let open = NSButton(title: "打开 PDF…     ⌘O", target: app, action: #selector(App.choose))
        open.controlSize = .large
        open.bezelStyle = .rounded
        open.bezelColor = .controlAccentColor
        open.widthAnchor.constraint(equalToConstant: 196).isActive = true
        let hint = NSTextField(labelWithString: "或将 PDF 拖到此窗口")
        hint.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: 12)
        let intro = row([icon, title, open, hint], vertical: true)
        intro.setCustomSpacing(0, after: icon)
        intro.setCustomSpacing(24, after: title)
        guard !app.recent.isEmpty else {
            let background = NSView()
            background.addSubview(intro)
            intro.translatesAutoresizingMaskIntoConstraints = false
            intro.centerXAnchor.constraint(equalTo: background.centerXAnchor).isActive = true
            intro.centerYAnchor.constraint(equalTo: background.centerYAnchor).isActive = true
            return background
        }

        let background = NSView()
        let panel = NSBox()
        panel.boxType = .custom
        panel.titlePosition = .noTitle
        panel.cornerRadius = 16
        panel.fillColor = .controlBackgroundColor
        panel.borderColor = .separatorColor
        panel.borderWidth = 1
        let header = NSTextField(labelWithString: "最近打开")
        header.font = .systemFont(ofSize: 17, weight: .semibold)
        let list = NSScrollView()
        list.drawsBackground = false
        list.hasVerticalScroller = true
        list.autohidesScrollers = true
        let files = FlippedFileList()
        list.documentView = files
        for (index, path) in app.recent.enumerated() {
            let url = URL(fileURLWithPath: path)
            let button = NSButton(title: "", target: self, action: #selector(reopen(_:)))
            button.isBordered = false
            button.alignment = .left
            button.toolTip = path
            button.menu = app.recentActions(for: url)
            button.setAccessibilityLabel(url.lastPathComponent)
            button.image = NSImage(systemSymbolName: "doc.richtext", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 24, weight: .regular))
            button.contentTintColor = .controlAccentColor
            button.imagePosition = .imageLeading
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingMiddle
            paragraph.lineSpacing = 3
            let text = NSMutableAttributedString(string: "  " + url.lastPathComponent + "\n",
                attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .medium),
                             .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph])
            let folder = (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
            text.append(NSAttributedString(string: "  " + folder,
                attributes: [.font: NSFont.systemFont(ofSize: 12),
                             .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: paragraph]))
            button.attributedTitle = text
            button.cell?.wraps = true
            button.cell?.lineBreakMode = .byTruncatingMiddle
            files.addSubview(button)
            button.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                button.leadingAnchor.constraint(equalTo: files.leadingAnchor, constant: 6),
                button.trailingAnchor.constraint(equalTo: files.trailingAnchor, constant: -12),
                button.topAnchor.constraint(equalTo: files.topAnchor, constant: CGFloat(index * 58)),
                button.heightAnchor.constraint(equalToConstant: 56)
            ])
        }
        for view in [intro, panel, header, list] as [NSView] {
            background.addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        files.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            NSLayoutConstraint(item: intro, attribute: .centerX, relatedBy: .equal, toItem: background, attribute: .centerX, multiplier: 0.46, constant: 0),
            intro.centerYAnchor.constraint(equalTo: background.centerYAnchor, constant: -12),
            NSLayoutConstraint(item: panel, attribute: .leading, relatedBy: .equal, toItem: background, attribute: .trailing, multiplier: 0.46, constant: 0),
            panel.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -24),
            panel.topAnchor.constraint(equalTo: background.topAnchor, constant: 8),
            panel.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -24),
            header.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 22),
            header.topAnchor.constraint(equalTo: panel.topAnchor, constant: 21),
            list.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 12),
            list.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -14),
            list.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 16),
            list.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -8),
            files.widthAnchor.constraint(equalTo: list.contentView.widthAnchor),
            files.heightAnchor.constraint(equalToConstant: CGFloat(app.recent.count * 58))
        ])
        return background
    }
}

private final class FlippedFileList: NSView {
    override var isFlipped: Bool { true }
}
