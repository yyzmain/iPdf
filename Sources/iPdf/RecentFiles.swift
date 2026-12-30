import AppKit

extension App {
    func recentActions(for url: URL) -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ symbol: String, _ action: Selector) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = url
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        add("打开", "doc", #selector(openRecent(_:)))
        add("在 Finder 中显示", "folder", #selector(revealRecent(_:)))
        add("复制文件路径", "doc.on.doc", #selector(copyRecentPath(_:)))
        menu.addItem(.separator())
        add("从最近打开中移除", "minus.circle", #selector(removeRecent(_:)))
        return menu
    }

    @objc private func revealRecent(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func copyRecentPath(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }

    @objc private func removeRecent(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        prefs.set(recent.filter { $0 != url.path }, forKey: "recent")
        refreshHistory()
    }
}

// A custom menu row receives secondary clicks without activating the file.
final class RecentMenuRow: NSView {
    init(title: String) {
        let label = NSTextField(labelWithString: title)
        label.font = .menuFont(ofSize: 0)
        label.lineBreakMode = .byTruncatingMiddle
        super.init(frame: NSRect(x: 0, y: 0, width: min(460, max(210, label.fittingSize.width + 40)), height: 26))
        autoresizingMask = [.width]
        label.frame = bounds.insetBy(dx: 16, dy: (26 - label.fittingSize.height) / 2)
        label.autoresizingMask = [.width]
        addSubview(label)
        setAccessibilityLabel(title)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func mouseEntered(with event: NSEvent) { needsDisplay = true }
    override func mouseExited(with event: NSEvent) { needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        guard let window, bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) else { return }
        NSColor.controlAccentColor.withAlphaComponent(0.18).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 1), xRadius: 6, yRadius: 6).fill()
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { rightMouseDown(with: event) }
    }

    override func mouseUp(with event: NSEvent) {
        guard !event.modifierFlags.contains(.control), bounds.contains(convert(event.locationInWindow, from: nil)),
              let item = enclosingMenuItem, let url = item.representedObject as? URL else { return }
        item.menu?.cancelTracking()
        DispatchQueue.main.async { app.open(url) }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let item = enclosingMenuItem, let url = item.representedObject as? URL else { return }
        let point = NSEvent.mouseLocation
        item.menu?.cancelTracking()
        DispatchQueue.main.async {
            app.recentActions(for: url).popUp(positioning: nil, at: point, in: nil)
        }
    }
}
