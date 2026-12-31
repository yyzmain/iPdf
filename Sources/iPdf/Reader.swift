import AppKit
import PDFKit

enum Command: Int, CaseIterable {
    case printDoc, find, next, previous, sidebar, larger, smaller, actual, width, fit
    case continuous, single, double, spread, jump, back, forward, prevPage, nextPage
    var label: (String,String) {
        switch self {
        case .printDoc: return ("打印…","p")
        case .find: return ("查找","f")
        case .next: return ("下一个结果","g")
        case .previous: return ("上一个结果","g")
        case .sidebar: return ("切换侧边栏","s")
        case .larger: return ("放大","=")
        case .smaller: return ("缩小","-")
        case .actual: return ("实际大小","0")
        case .width: return ("适合宽度","2")
        case .fit: return ("适合页面","1")
        case .continuous: return ("连续滚动","")
        case .single: return ("单页","")
        case .double: return ("双页","")
        case .spread: return ("双页连续","")
        case .jump: return ("跳转到页","l")
        case .back: return ("后退","[")
        case .forward: return ("前进","]")
        case .prevPage: return ("上一页","")
        case .nextPage: return ("下一页","")
        }
    }
    var layout: PDFDisplayMode? {
        switch self {
        case .continuous: return .singlePageContinuous
        case .single: return .singlePage
        case .double: return .twoUp
        case .spread: return .twoUpContinuous
        default: return nil
        }
    }
}

// Route gestures before PDFKit's internal scroll and document views consume them.
final class ReaderWindow: NSWindow {
    private var dragStart: (point: NSPoint, origin: NSPoint)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53, representedURL != nil,
           let reader = windowController as? Reader, reader.search.isOpen,
           (firstResponder as? NSTextView)?.hasMarkedText() != true {
            reader.search.close()
            return
        }
        switch event.type {
        case .leftMouseDown, .rightMouseDown:
            dragStart = nil
            // Let AppKit finish activating the window before handling PDF gestures.
            guard NSApp.isActive, isKeyWindow else { return super.sendEvent(event) }
        case .leftMouseDragged, .leftMouseUp:
            guard dragStart != nil else { return super.sendEvent(event) }
        case .scrollWheel:
            break
        default:
            return super.sendEvent(event)
        }
        guard representedURL != nil, let pdf = (windowController as? Reader)?.pdf,
              let scroll = pdf.documentView?.enclosingScrollView else {
            return super.sendEvent(event)
        }
        let clip = scroll.contentView
        let point = event.locationInWindow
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
            let scale = min(pdf.maxScaleFactor, max(pdf.minScaleFactor, pdf.scaleFactor * exp(step)))
            guard scale != pdf.scaleFactor else { return }
            let cursor = pdf.convert(point, from:nil)
            guard let page = pdf.page(for:cursor, nearest:true) else { return }
            let anchor = pdf.convert(cursor, to:page)
            pdf.scaleFactor = scale
            pdf.layoutSubtreeIfNeeded()
            let projected = clip.convert(pdf.convert(anchor, from:page), from:pdf)
            let target = clip.convert(point, from:nil)
            var bounds = clip.bounds
            bounds.origin.x += projected.x - target.x
            bounds.origin.y += projected.y - target.y
            clip.scroll(to:clip.constrainBoundsRect(bounds).origin)
            scroll.reflectScrolledClipView(clip)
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

private final class TabProgress: NSView {
    var progress = 0 {
        didSet { if progress != oldValue { needsDisplay = true } }
    }
    var active = false {
        didSet { needsDisplay = true }
    }

    override var intrinsicContentSize: NSSize { NSSize(width: 48, height: 18) }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let tint = active ? NSColor.controlAccentColor : NSColor.secondaryLabelColor
        let pill = NSRect(x: 0, y: 0, width: 44, height: 18)
        tint.withAlphaComponent(active ? 0.15 : 0.08).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 9, yRadius: 9).fill()
        let text = NSAttributedString(string: "\(progress)%", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: active ? NSColor.labelColor : NSColor.secondaryLabelColor
        ])
        let size = text.size()
        text.draw(at: NSPoint(x: pill.midX - size.width / 2, y: pill.midY - size.height / 2))
    }
}

private final class ToolHover: NSView {
    private var tint: NSColor = .systemGray

    static func install(on view: NSView, color: NSColor) {
        if let stack = view as? NSStackView {
            stack.arrangedSubviews.forEach { install(on:$0,color:color) }
            return
        }
        guard view is NSButton || (view as? NSTextField)?.isEditable == true else { return }
        let overlay = ToolHover(frame:view.bounds)
        overlay.tint = color
        overlay.autoresizingMask = [.width,.height]
        overlay.addTrackingArea(NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeInKeyWindow,.inVisibleRect],owner:overlay))
        view.addSubview(overlay)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func mouseEntered(with event: NSEvent) { needsDisplay = true }
    override func mouseExited(with event: NSEvent) { needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        guard let window, window.isKeyWindow, let control = superview as? NSControl,
              control.isEnabled, control.currentEditor() == nil,
              bounds.contains(convert(window.mouseLocationOutsideOfEventStream,from:nil)) else { return }
        tint.withAlphaComponent(0.22).setFill()
        NSBezierPath(roundedRect:bounds,xRadius:6,yRadius:6).fill()
    }
}

private final class ToolGroup: NSStackView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.055).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()
        super.draw(dirtyRect)
    }
}

final class Reader: NSWindowController, NSWindowDelegate, PDFViewDelegate {
    lazy var pdf = Canvas()
    lazy var search = Search(reader:self)
    private let tabProgress = TabProgress()
    private let controls = NSView()
    private lazy var toolbarHeight = controls.heightAnchor.constraint(equalToConstant:46)
    private let hideToolbar = NSButton(title:"隐藏工具栏",target:nil,action:nil)
    private var toolbarGroups = [(view:NSView, center:NSLayoutConstraint)]()
    private(set) var toolbarHidden = prefs.bool(forKey:"toolbarHidden")
    private var sidebarRequested = false
    lazy var side = Sidebar()
    let page = NSTextField()
    let total = NSTextField(labelWithString:"")
    private let percent = NSButton(title:"100%",target:nil,action:nil)
    var zoom = 1
    private var saving: DispatchSourceTimer?
    private var historyCleared = false
    private var viewportPending = false
    private var continuousSize = NSSize.zero
    private var compactGroups = [NSView]()
    private var findGroup = NSView()
    private var lastSaved: [String:Double]?
    private var resizePending = false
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
        guard let window, let content = window.contentView else { return }
        let root = DropView(frame:content.bounds)
        window.contentView = root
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
        guard let doc = PDFDocument(url:url) else { return failure(url) }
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
        guard doc.pageCount > 0 else { return failure(url) }
        guard let w = window else { return false }
        restoring = true
        w.titleVisibility = .visible
        w.titlebarAppearsTransparent = false
        w.representedURL = url
        w.title = url.lastPathComponent
        w.tab.toolTip = url.path
        if doc.pageCount > 1 { w.tab.accessoryView = tabProgress }
        updateTabStyle()
        let state = prefs.bool(forKey:"remember")
            ? (prefs.dictionary(forKey:"states")?[url.path] as? [String:Double] ?? [:]) : [:]
        func value(_ key: String, in range: ClosedRange<Double>) -> Double? {
            guard let n = state[key], n.isFinite, range.contains(n) else { return nil }
            return n
        }
        func mode(_ key: String, count: Int, fallback: Int) -> Int {
            if let raw = state[key], let index = Int(exactly:raw), (0..<count).contains(index) { return index }
            let index = prefs.integer(forKey:key)
            return (0..<count).contains(index) ? index : fallback
        }
        pdf.displayMode = Self.modes[mode("layout",count:Self.modes.count,fallback:0)]
        side.savedWidth = value("sideWidth",in:155...350) ?? 200
        side.showsOutline = state["outline"] == 1
        pdf.delegate = self
        pdf.document = doc
        pdf.pageBreakMargins = NSEdgeInsets(top:6,left:6,bottom:6,right:6)
        pdf.minScaleFactor = 0.05
        pdf.maxScaleFactor = 10
        total.stringValue = "/ \(doc.pageCount)"
        page.widthAnchor.constraint(equalToConstant:52).isActive = true
        page.target = self
        page.action = #selector(jump)
        func button(_ command:Command,_ symbol:String) -> NSButton {
            let b = NSButton(title:command.label.0,target:self,action:#selector(run(_:)))
            b.image = NSImage(systemSymbolName:symbol,accessibilityDescription:command.label.0)
                ?? NSImage(named:NSImage.actionTemplateName)
            b.tag = command.rawValue
            b.toolTip = command.label.0
            b.isBordered = false
            b.imagePosition = .imageOnly
            b.symbolConfiguration = .init(pointSize: 13, weight: .medium)
            b.widthAnchor.constraint(equalToConstant: 30).isActive = true
            b.heightAnchor.constraint(equalToConstant: 28).isActive = true
            return b
        }
        func group(_ views: NSView...) -> NSStackView {
            let stack = ToolGroup(views: views)
            stack.alignment = .centerY
            stack.spacing = 2
            stack.edgeInsets = NSEdgeInsets(top: 2, left: 4, bottom: 2, right: 4)
            return stack
        }
        page.isBordered = false
        page.drawsBackground = false
        page.alignment = .right
        page.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        total.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        total.textColor = .secondaryLabelColor
        percent.target = self
        percent.action = #selector(run(_:))
        percent.tag = Command.actual.rawValue
        percent.isBordered = false
        percent.toolTip = "恢复到 100%（⌘0）"
        percent.heightAnchor.constraint(equalToConstant: 28).isActive = true
        percent.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        percent.alignment = .center
        percent.widthAnchor.constraint(equalToConstant: 52).isActive = true
        let sidebar = group(button(.sidebar,"sidebar.left"))
        let history = group(button(.back,"chevron.backward"),button(.forward,"chevron.forward"))
        let pages = group(button(.prevPage,"chevron.up"),page,total,button(.nextPage,"chevron.down"))
        let scaling = group(button(.smaller,"minus"),percent,button(.larger,"plus"))
        let fitting = group(button(.width,"arrow.left.and.right"),button(.fit,"arrow.up.left.and.arrow.down.right"))
        compactGroups = [pages,sidebar,scaling,history,fitting]
        findGroup = group(button(.find,"magnifyingglass"))
        toolbarHeight.isActive = true
        hideToolbar.target = self
        hideToolbar.action = #selector(toggleReaderToolbar)
        hideToolbar.image = NSImage(systemSymbolName:"xmark",accessibilityDescription:"隐藏工具栏")
        hideToolbar.imagePosition = .imageOnly
        hideToolbar.isBordered = false
        hideToolbar.symbolConfiguration = .init(pointSize:13,weight:.medium)
        hideToolbar.toolTip = "隐藏工具栏和侧边栏（⌥⌘T）"
        hideToolbar.translatesAutoresizingMaskIntoConstraints = false
        controls.addSubview(hideToolbar)
        ToolHover.install(on:hideToolbar,color:.systemRed)
        NSLayoutConstraint.activate([
            hideToolbar.trailingAnchor.constraint(equalTo:controls.trailingAnchor,constant:-8),
            hideToolbar.centerYAnchor.constraint(equalTo:controls.centerYAnchor),
            hideToolbar.widthAnchor.constraint(equalToConstant:30),
            hideToolbar.heightAnchor.constraint(equalToConstant:28)
        ])
        for view in [sidebar,history,pages,scaling,fitting,findGroup,search.bar] as [NSView] {
            controls.addSubview(view)
            ToolHover.install(on:view,color:.systemGray)
            view.translatesAutoresizingMaskIntoConstraints = false
            let center = view.centerXAnchor.constraint(equalTo:controls.centerXAnchor)
            NSLayoutConstraint.activate([center,view.centerYAnchor.constraint(equalTo:controls.centerYAnchor)])
            toolbarGroups.append((view,center))
        }
        switch state["side"] {
        case 0: sidebarRequested = false
        case 1: sidebarRequested = true
        default: sidebarRequested = prefs.bool(forKey:"side")
        }
        updateChrome()
        let body = row([side.view,pdf])
        body.spacing = 0
        let stack = row([controls,body],vertical:true)
        stack.spacing = 0
        controls.widthAnchor.constraint(equalTo:stack.widthAnchor).isActive = true
        body.widthAnchor.constraint(equalTo:stack.widthAnchor).isActive = true
        pdf.heightAnchor.constraint(equalTo:body.heightAnchor).isActive = true
        side.view.heightAnchor.constraint(equalTo:body.heightAnchor).isActive = true
        mount(stack,fill:true)
        let index = min(max(0,state["page"].flatMap { Int(exactly:$0) } ?? 0),doc.pageCount-1)
        if let p = doc.page(at:index) {
            pdf.go(to:p)
            zoom = mode("zoom",count:3,fallback:1)
            if state["zoom"] == 3, let scale = value("scale",in:0.05...10) {
                zoom = 3
                pdf.scaleFactor = scale
            } else { resize() }
            let box = p.bounds(for:pdf.displayBox).standardized
            if let x = state["x"], let y = state["y"], x.isFinite, y.isFinite,
               !box.isEmpty, !box.isInfinite {
                // PDFKit can report a viewport origin in the margin beside the page.
                let point = NSPoint(x:min(box.maxX,max(box.minX,x)), y:min(box.maxY,max(box.minY,y)))
                pdf.go(to:PDFDestination(page:p,at:point))
            }
        }
        restoring = false
        let center = NotificationCenter.default
        center.addObserver(self,selector:#selector(pageChanged),name:.PDFViewPageChanged,object:pdf)
        center.addObserver(self,selector:#selector(scaled),name:.PDFViewScaleChanged,object:pdf)
        if let clip = pdf.documentView?.enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            center.addObserver(self,selector:#selector(viewportChanged),name:NSView.boundsDidChangeNotification,object:clip)
        }
        update()
        window?.makeFirstResponder(pdf)
        return true
    }
    private func failure(_ url: URL) -> Bool {
        let a = NSAlert()
        let name = url.lastPathComponent
        // PDFKit does not report why loading failed. Probe only on failure.
        do {
            let file = try FileHandle(forReadingFrom: url)
            try? file.close()
            a.messageText = "无法解析“\(name)”"
            a.informativeText = "文件可能已损坏、没有可读页面或不是有效的 PDF。"
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
            a.messageText = "文件不存在"
            a.informativeText = "找不到“\(name)”，文件可能已被移动、重命名或删除。"
        } catch CocoaError.fileReadNoPermission {
            a.messageText = "没有权限读取“\(name)”"
            a.informativeText = "请检查文件及所在文件夹的访问权限。"
        } catch {
            a.messageText = "无法读取“\(name)”"
            a.informativeText = error.localizedDescription
        }
        a.informativeText += "\n\n" + url.path
        a.addButton(withTitle: "确定")
        a.runModal()
        return false
    }
    override func cancelOperation(_ sender: Any?) {
        if window?.representedURL != nil && search.isOpen { search.close() }
        else { super.cancelOperation(sender) }
    }
    @objc func jump() {
        if let d = pdf.document, (1...d.pageCount).contains(page.integerValue),
           let p = d.page(at:page.integerValue-1) { pdf.go(to:p) }
        else { NSSound.beep() }
        window?.makeFirstResponder(pdf)
        update()
    }
    private var continuous: Bool {
        pdf.displayMode == .singlePageContinuous || pdf.displayMode == .twoUpContinuous
    }
    private func spread(for index: Int, count: Int) -> Range<Int> {
        guard pdf.displayMode == .twoUp || pdf.displayMode == .twoUpContinuous else {
            return index..<(index+1)
        }
        let first = pdf.displaysAsBook ? 1 : 0
        if index < first { return 0..<1 }
        let start = index - (index-first) % 2
        return start..<min(count,start+2)
    }
    func resize() {
        guard zoom != 3, let doc = pdf.document, let p = pdf.currentPage,
              pdf.bounds.width > 0, pdf.bounds.height > 0 else { return }
        let current = doc.index(for:p)
        guard current < doc.pageCount else { return }
        let pages = spread(for:current,count:doc.pageCount)
        var size = NSSize.zero
        for i in pages {
            guard let item = doc.page(at:i) else { continue }
            let bounds = item.bounds(for:pdf.displayBox)
            let rotated = item.rotation % 180 != 0
            size.width += rotated ? bounds.height : bounds.width
            size.height = max(size.height,rotated ? bounds.width : bounds.height)
        }
        if pages.count == 2 { size.width += 12 }
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else { return }
        if continuous {
            // Grow the reference only when encountering a larger spread. Avoid scanning the file.
            continuousSize.width = max(continuousSize.width,size.width)
            continuousSize.height = max(continuousSize.height,size.height)
            size = continuousSize
        }
        let factor = (pdf.bounds.width - 28) / size.width
        let target = zoom == 0 ? 1 : zoom == 1 ? factor : min(factor,(pdf.bounds.height-16)/size.height)
        let scale = max(0.05,min(10,target))
        guard target.isFinite, abs(pdf.scaleFactor - scale) > 0.00001 else { return }
        let old = restoring
        restoring = true
        pdf.scaleFactor = scale
        restoring = old
    }
    @objc func toggleReaderToolbar() {
        guard window?.representedURL != nil else { return }
        toolbarHidden.toggle()
        prefs.set(toolbarHidden, forKey:"toolbarHidden")
        if toolbarHidden && search.isOpen {
            search.close()
            return
        }
        if toolbarHidden { window?.makeFirstResponder(pdf) }
        updateChrome()
        resize()
    }

    func updateChrome() {
        let searching = search.isOpen
        let hideSide = toolbarHidden || !sidebarRequested
        if !hideSide { side.attach(pdf) }
        var changed = side.view.isHidden != hideSide
        if changed { side.view.isHidden = hideSide }

        // Centre the visible groups themselves. The search bar never participates
        // in the normal row's width, even while AppKit is ending text editing.
        let gap: CGFloat = 8
        var widths = [ObjectIdentifier: CGFloat]()
        var width: CGFloat = 0
        hideToolbar.isHidden = toolbarHidden
        let margin: CGFloat = toolbarHidden ? 6 : 8 + 30 + gap
        let available = (window?.contentView?.bounds.width ?? 0) - 2 * margin
        func include(_ view: NSView, required: Bool) {
            let measured = view.fittingSize.width
            let next = width + (widths.isEmpty ? 0 : gap) + measured
            guard required || next <= available else { return }
            widths[ObjectIdentifier(view)] = measured
            width = next
        }
        if searching { include(search.bar,required:true) }
        if searching || !toolbarHidden { include(findGroup,required:true) }
        if !toolbarHidden {
            for group in compactGroups { include(group,required:false) }
        }
        let height: CGFloat = widths.isEmpty ? 0 : 46
        if toolbarHeight.constant != height {
            toolbarHeight.constant = height
            changed = true
        }
        var x = -width / 2
        for (view,center) in toolbarGroups {
            let measured = widths[ObjectIdentifier(view)]
            let hidden = measured == nil
            if view.isHidden != hidden {
                view.isHidden = hidden
                changed = true
            }
            guard let w = measured else { continue }
            if center.constant != x + w / 2 {
                center.constant = x + w / 2
                changed = true
            }
            x += w + gap
        }
        if changed { window?.contentView?.layoutSubtreeIfNeeded() }
    }

    func windowDidBecomeMain(_ notification: Notification) { updateTabStyle() }
    func windowDidResignMain(_ notification: Notification) { updateTabStyle() }

    private func updateTabStyle() {
        guard let window, let url = window.representedURL else { return }
        let active = window.isMainWindow
        let name = url.pathExtension.lowercased() == "pdf" ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
        let title = NSMutableAttributedString()
        let symbol = active ? "doc.text.fill" : "doc.text"
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
            .applying(.init(paletteColors: [active ? .controlAccentColor : .secondaryLabelColor]))
        if let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) {
            let attachment = NSTextAttachment()
            attachment.image = icon
            attachment.bounds = NSRect(x: 0, y: -3, width: 13, height: 15)
            title.append(NSAttributedString(attachment: attachment))
            title.append(NSAttributedString(string: "  "))
        }
        title.append(NSAttributedString(string: name, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: active ? .semibold : .regular),
            .foregroundColor: active ? NSColor.labelColor : NSColor.secondaryLabelColor
        ]))
        window.tab.attributedTitle = title
        tabProgress.active = active
    }

    func windowDidResize(_ notification:Notification) { requestResize() }
    private func requestResize() {
        guard window?.representedURL != nil, !resizePending else { return }
        resizePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self, self.resizePending else { return }
            self.finishResize()
        }
    }
    func windowDidEndLiveResize(_ notification: Notification) {
        if pdf.document != nil { finishResize() }
    }
    private func finishResize() {
        resizePending = false
        updateChrome()
        resize()
    }
    @objc func scaled() {
        if !restoring { zoom = 3 }
        update()
    }
    @objc func update() {
        if let p = pdf.currentPage, let d = pdf.document {
            page.integerValue = d.index(for:p)+1
            queueViewportUpdate()
        }
        percent.title = "\(Int(pdf.scaleFactor*100+0.5))%"
        schedule()
    }
    @objc private func pageChanged() {
        update()
        if !restoring, zoom == 1 || zoom == 2 { requestResize() }
    }
    @objc private func viewportChanged() {
        queueViewportUpdate()
        schedule()
    }
    private func queueViewportUpdate() {
        guard !viewportPending else { return }
        viewportPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.viewportPending = false
            self.updateProgress()
            self.search.updateHighlights()
        }
    }
    private func updateProgress() {
        guard let doc = pdf.document, doc.pageCount > 0, let current = pdf.currentPage,
              let view = pdf.documentView, let clip = view.enclosingScrollView?.contentView else { return }
        let index = doc.index(for:current)
        guard index < doc.pageCount else { return }
        let rect = clip.documentRect
        let distance = rect.height - clip.bounds.height
        if doc.pageCount == 1, let tab = window?.tab {
            if distance > 1 {
                if tab.accessoryView == nil { tab.accessoryView = tabProgress }
            } else {
                if tab.accessoryView === tabProgress { tab.accessoryView = nil }
                return
            }
        }
        let offset = clip.isFlipped ? clip.bounds.minY - rect.minY : rect.maxY - clip.bounds.maxY
        let fraction = distance > 0 ? min(1,max(0,offset/distance)) : 1
        let pages = spread(for:index,count:doc.pageCount)
        let progress = continuous ? fraction :
            (CGFloat(pages.lowerBound) + fraction * CGFloat(pages.count)) / CGFloat(doc.pageCount)
        if progress.isFinite { tabProgress.progress = Int(progress * 100) }
    }
    func resetSavedState(forgetOpen: Bool) {
        saving?.cancel()
        saving = nil
        lastSaved = nil
        if forgetOpen, window?.representedURL != nil { historyCleared = true }
    }
    func schedule() {
        guard !historyCleared, prefs.bool(forKey:"remember"), !restoring else { return }
        if saving == nil {
            let timer = DispatchSource.makeTimerSource(queue:.main)
            timer.setEventHandler { [weak self] in self?.save() }
            timer.activate()
            saving = timer
        }
        saving?.schedule(deadline:.now()+0.7,leeway:.milliseconds(50))
    }
    func save() {
        guard !historyCleared, prefs.bool(forKey:"remember"),let path = window?.representedURL?.path,
              let doc = pdf.document,let p = pdf.currentPage else { return }
        let dest = pdf.currentDestination
        var data: [String:Double] = ["page":Double(doc.index(for:dest?.page ?? p)),
            "zoom":Double(zoom),"scale":pdf.scaleFactor,"side":sidebarRequested ? 1 : 0,
            "sideWidth":side.savedWidth,"outline":side.showsOutline ? 1 : 0,
            "layout":Double(Self.modes.firstIndex(of:pdf.displayMode) ?? 0)]
        data["x"] = dest.map { Double($0.point.x) }
        data["y"] = dest.map { Double($0.point.y) }
        // Compare with tolerance, but keep the original precision for restoration.
        if let lastSaved, lastSaved.count == data.count, data.allSatisfy({ key, value in
            guard let old = lastSaved[key] else { return false }
            let tolerance = key == "scale" ? 0.00001 : (key == "x" || key == "y" ? 0.1 : 0)
            return abs(value-old) <= tolerance
        }) { return }
        lastSaved = data
        var states = prefs.dictionary(forKey:"states") ?? [:]
        data["time"] = Date().timeIntervalSince1970
        states[path] = data
        if states.count > 100 {
            func timestamp(_ key: String) -> Double {
                guard let entry = states[key] as? [String:Double], let t = entry["time"],
                      t.isFinite, t >= 0 else { return 0 }
                return t
            }
            let older = states.keys.filter { $0 != path }.sorted { timestamp($0) < timestamp($1) }
            for key in older.prefix(states.count - 100) { states.removeValue(forKey:key) }
        }
        prefs.set(states,forKey:"states")
    }
    func windowWillClose(_ notification:Notification) {
        saving?.cancel()
        NotificationCenter.default.removeObserver(self)
        if let url = window?.representedURL {
            if !historyCleared { app.recordClosedTab(url) }
            save()
            search.cancel()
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
            return
        case .find:
            search.show()
            return
        case .next,.previous:
            search.move(cmd == .next ? 1 : -1)
            return
        case .sidebar:
            sidebarRequested = toolbarHidden || !sidebarRequested
            if toolbarHidden {
                toggleReaderToolbar()
                schedule()
                return
            }
            updateChrome()
        case .larger:
            pdf.zoomIn(nil)
            return
        case .smaller:
            pdf.zoomOut(nil)
            return
        case .actual: zoom = 0
        case .width: zoom = 1
        case .fit: zoom = 2
        case .continuous,.single,.double,.spread:
            continuousSize = .zero
            if let mode = cmd.layout { pdf.displayMode = mode }
        case .jump:
            if search.isOpen { search.close() }
            if toolbarHidden { toggleReaderToolbar() }
            page.selectText(nil)
            return
        case .back: pdf.goBack(nil)
        case .forward: pdf.goForward(nil)
        case .prevPage: pdf.goToPreviousPage(nil)
        case .nextPage: pdf.goToNextPage(nil)
        }
        resize()
        schedule()
    }
}
