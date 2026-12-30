import AppKit
import PDFKit

enum Command: Int, CaseIterable {
    case printDoc, find, next, previous, sidebar, larger, smaller, actual, width, fit
    case continuous, single, double, spread, jump, back, forward, prevPage, nextPage
    var label: (String,String) {
        [("打印…","p"),("查找","f"),("下一个结果","g"),("上一个结果","g"),
         ("切换侧边栏","s"),("放大","="),("缩小","-"),("实际大小","0"),("适合宽度","2"),("适合页面","1"),
         ("连续滚动",""),("单页",""),("双页",""),("双页连续",""),("跳转到页","l"),
         ("后退","["),("前进","]"),("上一页",""),("下一页","")][rawValue]
    }
}

// Route gestures before PDFKit's internal scroll and document views consume them.
final class ReaderWindow: NSWindow {
    private var dragStart: (point: NSPoint, origin: NSPoint)?

    override func sendEvent(_ event: NSEvent) {
        guard [.scrollWheel, .rightMouseDown, .leftMouseDown, .leftMouseDragged, .leftMouseUp].contains(event.type),
              representedURL != nil, let pdf = (windowController as? Reader)?.pdf,
              let scroll = pdf.documentView?.enclosingScrollView else {
            return super.sendEvent(event)
        }
        let clip = scroll.contentView
        let point = event.locationInWindow
        if event.type == .leftMouseDown { dragStart = nil }
        if let start = dragStart, event.type == .leftMouseDragged || event.type == .leftMouseUp {
            if event.type == .leftMouseUp {
                dragStart = nil
                invalidateCursorRects(for: pdf)
                NSCursor.arrow.set()
                return
            }
            NSCursor.closedHand.set()
            let delta = clip.convert(point, from: nil)
            let anchor = clip.convert(start.point, from: nil)
            var bounds = clip.bounds
            bounds.origin.x = start.origin.x + anchor.x - delta.x
            bounds.origin.y = start.origin.y + anchor.y - delta.y
            clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
            scroll.reflectScrolledClipView(clip)
            return
        }
        guard let hit = contentView?.hitTest(point), hit.isDescendant(of: clip) else {
            return super.sendEvent(event)
        }
        let flags = event.modifierFlags
        if event.type == .rightMouseDown || (event.type == .leftMouseDown && flags.contains(.control)),
           let reader = windowController as? Reader {
            reader.showPageMenu(event, hit: hit)
            return
        }
        if event.type == .scrollWheel && !flags.intersection([.control, .command]).isEmpty {
            let delta = event.scrollingDeltaY
            guard delta != 0 else { return }
            let step = event.hasPreciseScrollingDeltas ? max(-0.2, min(0.2, delta * 0.008)) : (delta > 0 ? 0.15 : -0.15)
            pdf.scaleFactor = min(pdf.maxScaleFactor, max(pdf.minScaleFactor, pdf.scaleFactor * exp(step)))
            return
        }
        if event.type == .leftMouseDown, event.clickCount == 1,
           flags.intersection([.shift, .option, .command, .control]).isEmpty {
            let local = pdf.convert(point, from: nil)
            if let page = pdf.page(for: local, nearest: false),
               page.annotation(at: pdf.convert(local, to: page)) != nil {
                return super.sendEvent(event)
            }
            makeFirstResponder(pdf)
            pdf.clearSelection()
            dragStart = (point, clip.bounds.origin)
            return
        }
        super.sendEvent(event)
    }
}

final class Canvas: PDFView {
    override func copy(_ sender: Any?) {
        guard document?.allowsCopying == true, let text = currentSelection?.string, !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command,.control,.option]).isEmpty else {
            return super.keyDown(with:event)
        }
        switch event.keyCode {
        case 123: goToPreviousPage(nil)
        case 124: goToNextPage(nil)
        case 115: goToFirstPage(nil)
        case 119: goToLastPage(nil)
        case 49:
            if event.modifierFlags.contains(.shift) { documentView?.enclosingScrollView?.pageUp(nil) }
            else { documentView?.enclosingScrollView?.pageDown(nil) }
        default: super.keyDown(with:event)
        }
    }
}

final class Reader: NSWindowController, NSWindowDelegate, PDFViewDelegate {
    lazy var pdf = Canvas()
    lazy var search = Search(reader:self)
    private var controls = NSStackView()
    private var navigation = NSStackView()
    private(set) var toolbarHidden = prefs.bool(forKey:"toolbarHidden")
    private var sidebarRequested = false
    lazy var side = Sidebar()
    let page = NSTextField()
    let total = NSTextField(labelWithString:"")
    let percent = NSTextField(labelWithString:"")
    var zoom = 1
    var saving: DispatchWorkItem?
    var restoring = false
    static let modes: [PDFDisplayMode] = [.singlePageContinuous,.singlePage,.twoUp,.twoUpContinuous]

    init() {
        let w = ReaderWindow(contentRect:NSRect(x:0,y:0,width:1000,height:800),
                         styleMask:[.titled,.closable,.miniaturizable,.resizable], backing:.buffered,defer:true)
        super.init(window:w)
        w.delegate = self
        w.title = "iPdf"
        w.minSize = NSSize(width:720,height:420)
        w.tabbingIdentifier = "iPdf"
        w.tabbingMode = .automatic
        if let screen = NSApp.mainWindow?.screen ?? NSScreen.main ?? w.screen {
            w.setFrame(screen.visibleFrame, display: false)
        }
    }
    required init?(coder:NSCoder) { fatalError() }

    func mount(_ view:NSView, fill:Bool) {
        let root = DropView(frame:window!.contentView!.bounds)
        window!.contentView = root
        root.addSubview(view)
        view.translatesAutoresizingMaskIntoConstraints = false
        if fill {
            NSLayoutConstraint.activate([view.topAnchor.constraint(equalTo:root.topAnchor),
                view.bottomAnchor.constraint(equalTo:root.bottomAnchor),view.leftAnchor.constraint(equalTo:root.leftAnchor),
                view.rightAnchor.constraint(equalTo:root.rightAnchor)])
        } else {
            NSLayoutConstraint.activate([view.centerXAnchor.constraint(equalTo:root.centerXAnchor),
                                          view.centerYAnchor.constraint(equalTo:root.centerYAnchor)])
        }
        root.layoutSubtreeIfNeeded()
    }
    func home() {
        guard let w = window else { return }
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        mount(welcomeView(), fill: true)
    }
    @objc func reopen(_ b:NSButton) { if let path = b.toolTip { app.open(URL(fileURLWithPath:path)) } }

    func load(_ url:URL) -> Bool {
        guard let doc = PDFDocument(url:url) else { return failure() }
        while doc.isLocked {
            let alert = NSAlert()
            alert.messageText = "请输入密码以打开 " + url.lastPathComponent
            let field = NSSecureTextField(frame:NSRect(x:0,y:0,width:260,height:24))
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
            alert.addButton(withTitle:"解锁")
            alert.addButton(withTitle:"取消")
            guard alert.runModal() == .alertFirstButtonReturn else { return false }
            if !doc.unlock(withPassword:field.stringValue) { NSSound.beep() }
        }
        guard doc.pageCount > 0 else { return failure() }
        restoring = true
        window!.titleVisibility = .visible
        window!.titlebarAppearsTransparent = false
        window!.representedURL = url
        window!.title = url.lastPathComponent
        let state = (prefs.dictionary(forKey:"states")?[url.path] as? [String:Double]) ?? [:]
        let layout = Int(state["layout"] ?? Double(prefs.integer(forKey:"layout")))
        pdf.displayMode = Self.modes[layout]
        pdf.delegate = self
        pdf.document = doc
        pdf.pageBreakMargins = NSEdgeInsets(top:6,left:6,bottom:6,right:6)
        pdf.minScaleFactor = 0.05
        pdf.maxScaleFactor = 10
        doc.delegate = search
        total.stringValue = "/ \(doc.pageCount)"
        page.widthAnchor.constraint(equalToConstant:52).isActive = true
        page.target = self
        page.action = #selector(jump)
        func button(_ command:Command,_ symbol:String) -> NSButton {
            let b = NSButton(image:NSImage(systemSymbolName:symbol,accessibilityDescription:command.label.0)!,
                             target:self,action:#selector(run(_:)))
            b.tag = command.rawValue
            b.toolTip = command.label.0
            b.bezelStyle = .texturedRounded
            return b
        }
        navigation = row([button(.sidebar,"sidebar.left"),button(.back,"chevron.backward"),
            button(.forward,"chevron.forward"),button(.prevPage,"chevron.up"),page,total,
            button(.nextPage,"chevron.down"),button(.smaller,"minus"),percent,button(.larger,"plus"),
            button(.width,"arrow.left.and.right"),button(.fit,"arrow.up.left.and.arrow.down.right")])
        controls = row([navigation,button(.find,"magnifyingglass"),search.bar])
        controls.edgeInsets = NSEdgeInsets(top:5,left:6,bottom:5,right:6)
        sidebarRequested = (state["side"] ?? (prefs.bool(forKey:"side") ? 1 : 0)) != 0
        updateChrome()
        let body = row([side.view,pdf])
        body.spacing = 0
        let stack = row([controls,body],vertical:true)
        stack.spacing = 0
        body.widthAnchor.constraint(equalTo:stack.widthAnchor).isActive = true
        pdf.heightAnchor.constraint(equalTo:body.heightAnchor).isActive = true
        side.view.heightAnchor.constraint(equalTo:body.heightAnchor).isActive = true
        mount(stack,fill:true)
        let index = min(Int(state["page"] ?? 0),doc.pageCount-1)
        if let p = doc.page(at:index) {
            pdf.go(to:p)
            zoom = Int(state["zoom"] ?? Double(prefs.integer(forKey:"zoom")))
            if zoom == 3 { pdf.scaleFactor = state["scale"] ?? 1 } else { resize() }
            if let x = state["x"], let y = state["y"] {
                pdf.go(to:PDFDestination(page:p,at:NSPoint(x:x,y:y)))
            }
        }
        restoring = false
        let center = NotificationCenter.default
        center.addObserver(self,selector:#selector(update),name:.PDFViewPageChanged,object:pdf)
        center.addObserver(self,selector:#selector(scaled),name:.PDFViewScaleChanged,object:pdf)
        if let clip = pdf.documentView?.enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            center.addObserver(self,selector:#selector(schedule),name:NSView.boundsDidChangeNotification,object:clip)
        }
        update()
        window?.makeFirstResponder(pdf)
        return true
    }
    func failure() -> Bool {
        let a = NSAlert()
        a.messageText = "无法读取 PDF，请检查文件内容和访问权限。"
        a.runModal()
        return false
    }
    override func cancelOperation(_ sender: Any?) {
        if window?.representedURL != nil && !search.bar.isHidden { search.close() }
        else { super.cancelOperation(sender) }
    }
    @objc func jump() {
        if let d = pdf.document, (1...d.pageCount).contains(page.integerValue),
           let p = d.page(at:page.integerValue-1) { pdf.go(to:p) }
        else { NSSound.beep() }
        window?.makeFirstResponder(pdf)
        update()
    }
    func resize() {
        guard zoom != 3, let p = pdf.currentPage else { return }
        let bounds = p.bounds(for:pdf.displayBox)
        let rotated = p.rotation % 180 != 0
        let width = rotated ? bounds.height : bounds.width
        let height = rotated ? bounds.width : bounds.height
        let two = pdf.displayMode == .twoUp || pdf.displayMode == .twoUpContinuous
        let factor = (pdf.bounds.width - 28) / max(1,two ? width*2+12 : width)
        let target = zoom == 0 ? 1 : zoom == 1 ? factor : min(factor,(pdf.bounds.height-16)/max(1,height))
        let old = restoring
        restoring = true
        pdf.scaleFactor = max(0.05,min(10,target))
        restoring = old
    }
    @objc func toggleReaderToolbar() {
        guard window?.representedURL != nil else { return }
        toolbarHidden.toggle()
        prefs.set(toolbarHidden, forKey:"toolbarHidden")
        if toolbarHidden {
            window?.makeFirstResponder(pdf)
            if !search.bar.isHidden { search.close() }
        }
        updateChrome()
        resize()
    }

    func updateChrome() {
        let searching = !search.bar.isHidden
        controls.isHidden = toolbarHidden && !searching
        // Keep search on the button row even at the minimum window width.
        navigation.isHidden = toolbarHidden || (searching && (window?.frame.width ?? 0) < 1200)
        side.view.isHidden = toolbarHidden || !sidebarRequested
        if !side.view.isHidden { side.attach(pdf) }
        window?.contentView?.layoutSubtreeIfNeeded()
    }

    func windowDidResize(_ notification:Notification) {
        if window?.representedURL != nil {
            updateChrome()
            resize()
        }
    }
    @objc func scaled() {
        if !restoring { zoom = 3 }
        update()
    }
    @objc func update() {
        if let p = pdf.currentPage, let d = pdf.document { page.integerValue = d.index(for:p)+1 }
        percent.stringValue = "\(Int(pdf.scaleFactor*100+0.5))%"
        schedule()
    }
    @objc func schedule() {
        saving?.cancel()
        let task = DispatchWorkItem { [weak self] in self?.save() }
        saving = task
        DispatchQueue.main.asyncAfter(deadline:.now()+0.7,execute:task)
    }
    func save() {
        guard prefs.bool(forKey:"remember"),let path = window?.representedURL?.path,
              let doc = pdf.document,let p = pdf.currentPage else { return }
        var states = prefs.dictionary(forKey:"states") as? [String:[String:Double]] ?? [:]
        let dest = pdf.currentDestination
        var data: [String:Double] = ["page":Double(doc.index(for:dest?.page ?? p)),
            "zoom":Double(zoom),"scale":pdf.scaleFactor,"side":sidebarRequested ? 1 : 0,
            "layout":Double(Self.modes.firstIndex(of:pdf.displayMode) ?? 0),"time":Date().timeIntervalSince1970]
        data["x"] = dest.map { Double($0.point.x) }
        data["y"] = dest.map { Double($0.point.y) }
        states[path] = data
        if states.count > 100, let oldest = states.min(by:{ ($0.value["time"] ?? 0) < ($1.value["time"] ?? 0) }) {
            states.removeValue(forKey:oldest.key)
        }
        prefs.set(states,forKey:"states")
    }
    func windowWillClose(_ notification:Notification) {
        saving?.cancel()
        NotificationCenter.default.removeObserver(self)
        if window?.representedURL != nil {
            save()
            pdf.document?.delegate = nil
            pdf.document?.cancelFindString()
            pdf.document = nil
        }
        app.readers.removeAll { $0 === self }
    }
    func pdfViewWillClick(onLink sender:PDFView, with url:URL) {
        guard ["https","http","mailto"].contains(url.scheme?.lowercased() ?? "") else { return }
        let a = NSAlert()
        a.messageText = "在外部应用中打开链接？"
        a.informativeText = url.absoluteString
        a.addButton(withTitle:"打开")
        a.addButton(withTitle:"取消")
        if a.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(url) }
    }
    @objc func run(_ sender:NSObject) {
        guard let doc = pdf.document,
              let cmd = Command(rawValue:(sender as? NSMenuItem)?.tag ?? (sender as? NSButton)?.tag ?? -1) else { return }
        switch cmd {
        case .printDoc:
            if doc.allowsPrinting {
                doc.printOperation(for: NSPrintInfo.shared, scalingMode: .pageScaleToFit, autoRotate: true)?.run()
            } else {
                let alert = NSAlert()
                alert.messageText = "此文档不允许打印。"
                alert.runModal()
            }
        case .find: search.show()
        case .next,.previous: search.move(cmd == .next ? 1 : -1)
        case .sidebar:
            sidebarRequested = toolbarHidden || !sidebarRequested
            if toolbarHidden { toggleReaderToolbar() } else { updateChrome() }
        case .larger: pdf.zoomIn(nil)
        case .smaller: pdf.zoomOut(nil)
        case .actual,.width,.fit: zoom = cmd.rawValue - Command.actual.rawValue
        case .continuous,.single,.double,.spread:
            pdf.displayMode = Self.modes[cmd.rawValue - Command.continuous.rawValue]
        case .jump:
            if !search.bar.isHidden { search.close() }
            if toolbarHidden { toggleReaderToolbar() }
            page.selectText(nil)
        case .back: pdf.goBack(nil)
        case .forward: pdf.goForward(nil)
        case .prevPage: pdf.goToPreviousPage(nil)
        case .nextPage: pdf.goToNextPage(nil)
        }
        window?.contentView?.layoutSubtreeIfNeeded()
        resize()
        schedule()
    }
}
