import AppKit

final class SettingsPanel: NSObject, NSWindowDelegate {
    private let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .closable],
                                backing: .buffered, defer: true)
    private var switches = [String: NSSwitch]()
    private var menus = [String: NSPopUpButton]()

    private func setting(_ title: String, _ control: NSView) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        control.setAccessibilityLabel(title)
        let line = row([label, NSView(), control])
        line.widthAnchor.constraint(equalToConstant: 380).isActive = true
        line.heightAnchor.constraint(equalToConstant: 30).isActive = true
        return line
    }

    private func toggle(_ title: String, _ key: String) -> NSView {
        let control = NSSwitch()
        control.state = prefs.bool(forKey: key) ? .on : .off
        switches[key] = control
        return setting(title, control)
    }

    private func choice(_ title: String, _ key: String, _ values: [String]) -> NSView {
        let menu = NSPopUpButton()
        menu.addItems(withTitles: values)
        let index = prefs.integer(forKey: key)
        menu.selectItem(at: values.indices.contains(index) ? index : (key == "zoom" ? 1 : 0))
        menu.widthAnchor.constraint(equalToConstant: 148).isActive = true
        menus[key] = menu
        return setting(title, menu)
    }

    private func section(_ title: String, _ symbol: String, _ lines: [NSView]) -> NSView {
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.contentTintColor = .controlAccentColor
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        let card = NSBox()
        card.boxType = .custom
        card.titlePosition = .noTitle
        card.cornerRadius = 10
        card.borderWidth = 1
        card.borderColor = .separatorColor
        card.fillColor = .controlBackgroundColor
        card.contentViewMargins = .zero
        let items = row(lines, vertical: true)
        items.spacing = 5
        items.edgeInsets = NSEdgeInsets(top: 9, left: 14, bottom: 9, right: 14)
        card.contentView = items
        let size = items.fittingSize
        card.widthAnchor.constraint(equalToConstant: size.width + 2).isActive = true
        card.heightAnchor.constraint(equalToConstant: size.height + 2).isActive = true
        let group = row([row([icon, label]), card], vertical: true)
        group.alignment = .leading
        return group
    }

    func present() {
        panel.title = "iPdf 设置"
        panel.delegate = self
        panel.isReleasedWhenClosed = false
        let reading = section("阅读", "book", [
            choice("默认页面布局", "layout", ["连续滚动", "单页", "双页", "双页连续"]),
            choice("默认缩放", "zoom", ["实际大小", "适合宽度", "适合页面"]),
            toggle("默认展开侧边栏", "side")
        ])
        let windows = section("窗口与标签页", "macwindow", [
            toggle("在新标签页中打开文件", "tabs"),
            toggle("关闭最后一个窗口时退出", "quit")
        ])
        let clear = NSButton(title: "清空历史…", target: self, action: #selector(clearHistory))
        let history = section("本地记录", "clock", [
            toggle("记录最近打开的文件", "history"),
            toggle("记住阅读位置和缩放", "remember"),
            setting("最近文件与阅读记录", clear)
        ])
        let save = NSButton(title: "保存", target: self, action: #selector(saveSettings))
        save.keyEquivalent = "\r"
        let cancel = NSButton(title: "取消", target: self, action: #selector(dismiss))
        cancel.keyEquivalent = "\u{1b}"
        let actions = row([NSView(), cancel, save])
        actions.widthAnchor.constraint(equalToConstant: 410).isActive = true
        let stack = row([reading, windows, history, actions], vertical: true)
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 24, bottom: 18, right: 24)
        stack.spacing = 16
        panel.setContentSize(stack.fittingSize)
        panel.contentView = stack
        panel.center()
        NSApp.runModal(for: panel)
        panel.orderOut(nil)
    }

    func windowWillClose(_ notification: Notification) { dismiss() }

    @objc private func dismiss() { NSApp.stopModal() }

    @objc private func saveSettings() {
        for (key, control) in switches { prefs.set(control.state == .on, forKey: key) }
        for (key, menu) in menus { prefs.set(menu.indexOfSelectedItem, forKey: key) }
        app.refreshHistory()
        dismiss()
    }

    @objc private func clearHistory() {
        let alert = NSAlert()
        alert.messageText = "清空最近文件和阅读记录？"
        alert.informativeText = "记录将立即删除，原始 PDF 文件会保留。已打开的文档在重新打开前不再记录阅读位置和关闭标签。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "清空").hasDestructiveAction = true
        if alert.runModal() == .alertSecondButtonReturn {
            app.clearClosedTabs()
            prefs.removeObject(forKey: "recent")
            app.clearReadingStates(forgetOpen:true)
            app.refreshHistory()
        }
    }
}
