import AppKit
import UniformTypeIdentifiers

let prefs = UserDefaults.standard
let app = App()
let runtime = NSApplication.shared
runtime.delegate = app
runtime.setActivationPolicy(.regular)
runtime.run()

func row(_ views: [NSView], vertical: Bool = false) -> NSStackView {
    let stack = NSStackView(views: views)
    stack.orientation = vertical ? .vertical : .horizontal
    stack.alignment = vertical ? .centerX : .centerY
    stack.spacing = 8
    return stack
}

class DropView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError() }
    func files(_ info: NSDraggingInfo) -> [URL] {
        (info.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? [])
            .filter { $0.pathExtension.lowercased() == "pdf" }
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        files(sender).isEmpty ? [] : .copy
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        files(sender).forEach { app.open($0) }
        return true
    }
}

class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private weak var windowMenu: NSMenu?
    private var windowCommands = [NSMenuItem]()
    private weak var editMenu: NSMenu?
    private var editCommands = Set<ObjectIdentifier>()

    private let recentMenu = NSMenu(title: "最近打开")

    @objc func openRecent(_ item: NSMenuItem) {
        if let url = item.representedObject as? URL { open(url) }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === recentMenu {
            menu.removeAllItems()
            let urls = recent.map { URL(fileURLWithPath: $0) }
            if urls.isEmpty {
                let title = prefs.bool(forKey: "history") ? "暂无最近打开的文件" : "最近文件记录已关闭"
                menu.addItem(withTitle: title, action: nil, keyEquivalent: "").isEnabled = false
            }
            for url in urls {
                let name = url.lastPathComponent
                let duplicate = urls.contains { $0 != url && $0.lastPathComponent == name }
                let title = duplicate ? (url.path as NSString).abbreviatingWithTildeInPath : name
                let item = menu.addItem(withTitle: title, action: #selector(openRecent(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = url
                item.toolTip = url.path
                item.view = RecentMenuRow(title: title)
            }
            return
        }
        if menu === windowMenu {
            for item in menu.items where !windowCommands.contains(item) {
                menu.removeItem(item)
            }
            let documents = readers.compactMap { $0.window }.filter { $0.representedURL != nil }
            if !documents.isEmpty { menu.addItem(.separator()) }
            for window in documents {
                let item = menu.addItem(withTitle: window.title, action: #selector(selectDocument(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = window.windowNumber
                item.state = window === NSApp.mainWindow ? .on : .off
                item.toolTip = window.representedURL?.path
            }
            return
        }
        if menu === editMenu {
            // AppKit may append system commands again when the first responder changes.
            for item in menu.items where !editCommands.contains(ObjectIdentifier(item)) {
                menu.removeItem(item)
            }
            return
        }
        guard let item = menu.items.first(where: { $0.action == #selector(Reader.toggleReaderToolbar) }) else { return }
        let reader = NSApp.mainWindow?.windowController as? Reader
        item.title = reader?.toolbarHidden == true ? "显示工具栏" : "隐藏工具栏"
    }

    @objc private func selectDocument(_ sender: NSMenuItem) {
        guard let number = sender.representedObject as? Int else { return }
        readers.first { $0.window?.windowNumber == number }?.showWindow(nil)
    }

    var readers = [Reader]()
    var recent: [String] { prefs.stringArray(forKey: "recent") ?? [] }
    func applicationWillFinishLaunching(_ notification: Notification) {
        prefs.register(defaults: ["remember":true, "history":true, "tabs":true, "quit":true, "zoom":1])
        let bar = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let m = NSMenu(title: title)
            bar.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = m
            return m
        }
        func add(_ m: NSMenu, _ name: String, _ key: String, _ action: Selector,
                 _ flags: NSEvent.ModifierFlags = .command) {
            let item = m.addItem(withTitle: name, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = flags
            if responds(to: action) { item.target = self }
        }
        let main = menu("iPdf")
        add(main,"关于 iPdf","",#selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        main.addItem(.separator())
        add(main,"设置…",",",#selector(settings))
        add(main,"隐藏 iPdf","h",#selector(NSApplication.hide(_:)))
        add(main,"退出 iPdf","q",#selector(NSApplication.terminate(_:)))
        let file = menu("文件")
        add(file,"新建窗口","n",#selector(home))
        add(file,"打开…","o",#selector(choose))
        recentMenu.delegate = self
        file.addItem(withTitle: recentMenu.title, action: nil, keyEquivalent: "").submenu = recentMenu
        add(file,"导出…","e",#selector(Reader.exportDocument))
        add(file,"关闭当前标签","w",#selector(closeCurrentTab))
        add(file,"恢复上次关闭的标签","t",#selector(restoreTab),[.command,.shift])
        let edit = menu("编辑")
        for (name,key,action) in [("剪切","x","cut:"),("复制","c","copy:"),("粘贴","v","paste:"),("全选","a","selectAll:")] {
            add(edit,name,key,NSSelectorFromString(action))
        }
        let view = menu("显示")
        view.delegate = self
        add(view,"隐藏工具栏","t",#selector(Reader.toggleReaderToolbar),[.command,.option])
        let nav = menu("导航")
        for cmd in Command.allCases {
            let (name,key) = cmd.label
            let m: NSMenu
            switch cmd {
            case .printDoc: m = file
            case .find, .next, .previous: m = edit
            case .jump, .back, .forward, .prevPage, .nextPage: m = nav
            case .sidebar, .larger, .smaller, .actual, .width, .fit,
                 .continuous, .single, .double, .spread: m = view
            }
            let item = m.addItem(withTitle: name, action: #selector(Reader.run(_:)), keyEquivalent: key)
            item.tag = cmd.rawValue
            if cmd == .previous { item.keyEquivalentModifierMask = [.command,.shift] }
            if cmd == .sidebar { item.keyEquivalentModifierMask = [.command,.option] }
        }
        add(view,"切换全屏","f",#selector(NSWindow.toggleFullScreen(_:)),[.control,.command])
        let windows = menu("窗口")
        add(windows,"最小化","m",#selector(NSWindow.miniaturize(_:)))
        add(windows,"下一个标签","\t",#selector(NSWindow.selectNextTab(_:)),.control)
        add(windows,"上一个标签","\t",#selector(NSWindow.selectPreviousTab(_:)),[.control,.shift])
        windowCommands = windows.items
        windowMenu = windows
        windows.delegate = self
        editMenu = edit
        editCommands = Set(edit.items.map { ObjectIdentifier($0) })
        edit.delegate = self
        NSApp.mainMenu = bar
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        if readers.isEmpty { home() }
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if readers.isEmpty { home() }
        return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { prefs.bool(forKey:"quit") }
    func applicationWillTerminate(_ notification: Notification) { readers.forEach { $0.save() } }
    func application(_ application: NSApplication, open urls: [URL]) { urls.forEach { open($0) } }
    @objc func home() {
        let r = Reader()
        readers.append(r)
        r.window?.tabbingMode = .disallowed
        r.home()
        r.showWindow(nil)
    }
    @objc private func closeCurrentTab() {
        guard let window = NSApp.keyWindow else { return }
        guard window.windowController is Reader else {
            window.performClose(nil)
            return
        }
        (window.tabGroup?.selectedWindow ?? window).close()
    }

    private struct ClosedTab {
        let path: String
        var persist: Bool
    }
    private var closedTabs: [ClosedTab] = {
        guard (prefs.object(forKey:"history") as? Bool) ?? true else { return [] }
        return (prefs.stringArray(forKey:"closedTabs") ?? []).prefix(10).map {
            ClosedTab(path:$0, persist:true)
        }
    }()

    private func syncClosedTabs() {
        let paths = closedTabs.compactMap { $0.persist ? $0.path : nil }
        if paths.isEmpty { prefs.removeObject(forKey:"closedTabs") }
        else { prefs.set(paths,forKey:"closedTabs") }
    }

    func recordClosedTab(_ url: URL) {
        closedTabs.removeAll { $0.path == url.path }
        closedTabs.insert(ClosedTab(path:url.path,persist:prefs.bool(forKey:"history")),at:0)
        if closedTabs.count > 10 { closedTabs.removeLast() }
        syncClosedTabs()
    }

    private func removeClosedTab(_ path: String) {
        guard let i = closedTabs.firstIndex(where:{ $0.path == path }) else { return }
        closedTabs.remove(at:i)
        syncClosedTabs()
    }

    func clearClosedTabs() {
        closedTabs = []
        syncClosedTabs()
    }

    @objc private func restoreTab() {
        guard let path = closedTabs.first?.path else { return }
        let url = URL(fileURLWithPath:path)
        open(url)
        // Keep failed entries available, but let the next shortcut reach older tabs.
        if closedTabs.first?.path == path, closedTabs.count > 1 {
            let failed = closedTabs.removeFirst()
            closedTabs.append(failed)
            syncClosedTabs()
        }
    }

    @objc func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { panel.urls.forEach { open($0) } }
    }
    func open(_ input: URL) {
        guard input.isFileURL else { return }
        let url = input.standardizedFileURL.resolvingSymlinksInPath()
        if let existing = readers.first(where: { $0.window?.representedURL == url }) {
            removeClosedTab(url.path)
            existing.showWindow(nil)
            return
        }
        let current = NSApp.mainWindow?.windowController as? Reader
        let empty = current?.window?.representedURL == nil ? current : nil
        let r = empty ?? Reader()
        guard r.load(url) else { return }
        r.window?.tabbingMode = prefs.bool(forKey:"tabs") ? .automatic : .disallowed
        if empty == nil {
            readers.append(r)
            if prefs.bool(forKey:"tabs"), let parent = current?.window, let child = r.window {
                parent.tabbingMode = .automatic
                parent.addTabbedWindow(child, ordered:.above)
            }
        }
        removeClosedTab(url.path)
        r.showWindow(nil)
        if prefs.bool(forKey:"history") {
            prefs.set(Array(([url.path] + recent.filter { $0 != url.path }).prefix(10)), forKey:"recent")
            refreshHistory()
        }
    }
    @objc func settings() {
        SettingsPanel().present()
    }

    func clearReadingStates(forgetOpen: Bool = false) {
        readers.forEach { $0.resetSavedState(forgetOpen:forgetOpen) }
        prefs.removeObject(forKey:"states")
    }

    func refreshHistory() {
        if !prefs.bool(forKey:"history") {
            prefs.removeObject(forKey:"recent")
            for i in closedTabs.indices { closedTabs[i].persist = false }
            syncClosedTabs()
        }
        if !prefs.bool(forKey:"remember") { clearReadingStates() }
        readers.filter { $0.window?.representedURL == nil }.forEach { $0.home() }
    }
}
