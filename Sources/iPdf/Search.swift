import AppKit
import PDFKit

private final class FindSession: NSObject, PDFDocumentDelegate {
    weak var owner: Search?
    var countPending = false
    var ready = false
    var started = false
    func didMatchString(_ instance: PDFSelection) {
        owner?.append(instance, from:self)
    }
    func documentDidEndDocumentFind(_ notification: Notification) {
        owner?.finish(self)
    }
}

final class Search: NSObject, NSSearchFieldDelegate {
    weak var reader: Reader?
    private(set) var isOpen = false
    let field = NSSearchField()
    let count = NSTextField(labelWithString:"")
    lazy var exact = NSButton(checkboxWithTitle:"区分大小写",target:self,action:#selector(changed))
    lazy var bar: NSStackView = {
        let stack = row([field,exact,count,NSButton(title:"↑",target:self,action:#selector(prev)),
                         NSButton(title:"↓",target:self,action:#selector(next)),
                         NSButton(title:"完成",target:self,action:#selector(close))])
        field.widthAnchor.constraint(equalToConstant:190).isActive = true
        count.lineBreakMode = .byTruncatingTail
        count.widthAnchor.constraint(lessThanOrEqualToConstant:150).isActive = true
        return stack
    }()
    // Keep navigation in callback order, even if a page arrives in multiple runs.
    private final class PageRun {
        let page: Int
        let start: Int
        var ranges = [NSRange]()
        init(page: Int, start: Int) {
            self.page = page
            self.start = start
        }
    }
    private var runs = [PageRun]()
    private var byPage = [Int:[PageRun]]()
    private var complex = [Int:PDFSelection]()
    private var total = 0
    private var index = 0
    private var pending: DispatchWorkItem?
    private var session: FindSession?
    private var cancelling: FindSession?
    private var highlighted = [Int]()
    private var lastVisible = [Int]()
    private var lastTotal = 0
    private let batchSize = 128
    init(reader:Reader) {
        self.reader = reader
        super.init()
        field.delegate = self
    }
    func show() {
        if !isOpen {
            isOpen = true
            reader?.updateChrome()
            if reader?.toolbarHidden == true { reader?.resize() }
        }
        field.selectText(nil)
    }
    @objc func close() {
        guard isOpen else { return }
        isOpen = false
        reader?.window?.makeFirstResponder(reader?.pdf)
        field.stringValue = ""
        changed()
        reader?.updateChrome()
        if reader?.toolbarHidden == true { reader?.resize() }
    }
    func control(_ control:NSControl,textView:NSTextView,doCommandBy selector:Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) { close(); return true }
        if selector == #selector(NSResponder.insertNewline(_:)) { next(); return true }
        return false
    }
    func controlTextDidChange(_ obj:Notification) { changed() }
    func cancel() {
        pending?.cancel()
        pending = nil
        let doc = reader?.pdf.document
        let previous = session
        session = nil
        if previous?.started == true {
            cancelling = previous
            doc?.cancelFindString()
        }
        reader?.pdf.highlightedSelections = nil
        highlighted.removeAll()
        lastVisible.removeAll()
        lastTotal = 0
        runs.removeAll()
        byPage.removeAll()
        complex.removeAll()
        total = 0
        index = 0
    }
    @objc func changed() {
        cancel()
        reader?.pdf.clearSelection()
        count.stringValue = ""
        guard isOpen, !field.stringValue.isEmpty else { return }
        let task = FindSession()
        task.owner = self
        session = task
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.session === task else { return }
            task.ready = true
            self.start(task)
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.2,execute:work)
    }
    private func start(_ task: FindSession) {
        guard session === task, task.ready, !task.started, let doc = reader?.pdf.document else { return }
        count.stringValue = "搜索中…"
        if doc.isFinding {
            // Normally the cancelled delegate wakes us. Bound the wait if no end arrives.
            let timeout = DispatchWorkItem { [weak self] in
                guard let self, self.session === task, !task.started else { return }
                if doc.isFinding {
                    self.session = nil
                    self.pending = nil
                    self.count.stringValue = "搜索忙，请重试"
                } else { self.start(task) }
            }
            pending = timeout
            DispatchQueue.main.asyncAfter(deadline:.now()+2,execute:timeout)
            return
        }
        pending?.cancel()
        pending = nil
        cancelling = nil
        task.started = true
        doc.delegate = task
        doc.beginFindString(field.stringValue,withOptions:exact.state == .on ? [] : .caseInsensitive)
    }
    fileprivate func append(_ instance: PDFSelection, from task: FindSession) {
        guard session === task, let doc = reader?.pdf.document else { return }
        let pages = instance.pages
        guard let page = pages.first else { return }
        let number = doc.index(for:page)
        guard number < doc.pageCount else { return }
        let run: PageRun
        if let last = runs.last, last.page == number {
            run = last
        } else {
            run = PageRun(page:number,start:total)
            runs.append(run)
            byPage[number,default:[]].append(run)
        }
        var range = NSRange(location:NSNotFound,length:0)
        if pages.count == 1, instance.numberOfTextRanges(on:page) == 1 {
            range = instance.range(at:0,on:page)
        }
        if range.location == NSNotFound || range.length == 0 { complex[total] = instance }
        run.ranges.append(range)
        total += 1
        if total == 1 { move(0); return }
        guard !task.countPending else { return }
        task.countPending = true
        DispatchQueue.main.asyncAfter(deadline:.now()+0.15) { [weak self] in
            guard let self, self.session === task else { return }
            task.countPending = false
            self.updateCount()
            self.updateHighlights()
        }
    }
    fileprivate func finish(_ task: FindSession) {
        if cancelling === task {
            cancelling = nil
            DispatchQueue.main.async { [weak self] in
                guard let self, let next = self.session else { return }
                self.start(next)
            }
            return
        }
        guard session === task else { return }
        session = nil
        pending = nil
        guard total > 0 else {
            count.stringValue = "无匹配或无文字层"
            reader?.updateChrome()
            return
        }
        updateHighlights()
        updateCount()
    }
    private func selection(_ offset: Int, in doc: PDFDocument) -> PDFSelection? {
        if let match = complex[offset] { return match }
        var low = 0, high = runs.count
        while low < high {
            let mid = (low + high) / 2
            if runs[mid].start <= offset { low = mid + 1 } else { high = mid }
        }
        guard low > 0 else { return nil }
        let run = runs[low-1]
        return doc.page(at:run.page)?.selection(for:run.ranges[offset-run.start])
    }
    func updateHighlights() {
        guard total > 0, let pdf = reader?.pdf, let doc = pdf.document else { return }
        let visible = pdf.visiblePages.map { doc.index(for:$0) }
        guard visible != lastVisible || total != lastTotal else { return }
        lastVisible = visible
        lastTotal = total
        var offsets = [Int]()
        // Share the budget across visible pages before prefetching neighbours.
        func collect(_ page: Int, limit: Int) {
            guard let groups = byPage[page], limit > 0 else { return }
            let end = offsets.count + limit
            for run in groups {
                let length = min(end-offsets.count,run.ranges.count)
                offsets.append(contentsOf:run.start..<(run.start+length))
                if offsets.count == end { break }
            }
        }
        let matched = visible.filter { byPage[$0] != nil }
        for page in matched.prefix(batchSize) { collect(page,limit:max(1,batchSize/matched.count)) }
        if let first = visible.min(), let last = visible.max(), last < doc.pageCount {
            for page in [first-1,last+1] { collect(page,limit:batchSize-offsets.count) }
        }
        guard offsets != highlighted else { return }
        highlighted = offsets
        let tint = NSColor.systemYellow.withAlphaComponent(0.5)
        pdf.highlightedSelections = offsets.compactMap {
            let match = selection($0,in:doc)
            match?.color = tint
            return match
        }
    }
    private func updateCount() {
        count.stringValue = "\(index+1) / \(total)" + (session == nil ? "" : "+")
        reader?.updateChrome()
    }
    @objc func prev() { move(-1) }
    @objc func next() { move(1) }
    func move(_ step:Int) {
        guard total > 0 else { show(); return }
        guard let pdf = reader?.pdf, let doc = pdf.document else { return }
        index = (index + step + total) % total
        updateCount()
        guard let match = selection(index,in:doc) else { return }
        pdf.setCurrentSelection(match,animate:false)
        pdf.scrollSelectionToVisible(nil)
        updateHighlights()
    }
}
