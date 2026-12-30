import AppKit
import PDFKit

final class Search: NSObject, PDFDocumentDelegate, NSSearchFieldDelegate {
    weak var reader: Reader?
    let field = NSSearchField()
    let count = NSTextField(labelWithString:"")
    lazy var exact = NSButton(checkboxWithTitle:"区分大小写",target:self,action:#selector(changed))
    lazy var bar: NSStackView = {
        let stack = row([field,exact,count,NSButton(title:"↑",target:self,action:#selector(prev)),
                         NSButton(title:"↓",target:self,action:#selector(next)),
                         NSButton(title:"完成",target:self,action:#selector(close))])
        field.widthAnchor.constraint(equalToConstant:190).isActive = true
        stack.isHidden = true
        return stack
    }()
    var results = [PDFSelection]()
    var index = 0
    var pending: DispatchWorkItem?
    var accepting = false
    init(reader:Reader) {
        self.reader = reader
        super.init()
        field.delegate = self
        field.target = self
        field.action = #selector(next)
    }
    func show() {
        bar.isHidden = false
        reader?.updateChrome()
        field.selectText(nil)
    }
    @objc func close() {
        bar.isHidden = true
        reader?.updateChrome()
        reader?.resize()
        field.stringValue = ""
        changed()
        reader?.window?.makeFirstResponder(reader?.pdf)
    }
    func control(_ control:NSControl,textView:NSTextView,doCommandBy selector:Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) { close(); return true }
        return false
    }
    func controlTextDidChange(_ obj:Notification) { changed() }
    @objc func changed() {
        pending?.cancel()
        accepting = false
        reader?.pdf.document?.cancelFindString()
        reader?.pdf.highlightedSelections = nil
        reader?.pdf.clearSelection()
        results.removeAll()
        index = 0
        count.stringValue = ""
        if !field.stringValue.isEmpty { enqueue() }
    }
    func enqueue() {
        let work = DispatchWorkItem { [weak self] in
            guard let self, let doc = self.reader?.pdf.document else { return }
            if doc.isFinding { self.enqueue(); return }
            self.accepting = true
            self.count.stringValue = "搜索中…"
            doc.beginFindString(self.field.stringValue,withOptions:self.exact.state == .on ? [] : .caseInsensitive)
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.2,execute:work)
    }
    func didMatchString(_ instance:PDFSelection) {
        guard accepting else { return }
        instance.color = .systemYellow.withAlphaComponent(0.5)
        results.append(instance)
        if results.count == 1 { move(0) }
    }
    func documentDidEndDocumentFind(_ notification:Notification) {
        guard accepting else { return }
        accepting = false
        reader?.pdf.highlightedSelections = results
        if results.isEmpty { count.stringValue = "无匹配或无文字层" }
        else { move(0) }
    }
    @objc func prev() { move(-1) }
    @objc func next() { move(1) }
    func move(_ step:Int) {
        guard !results.isEmpty else { show(); return }
        index = (index + step + results.count) % results.count
        count.stringValue = "\(index+1) / \(results.count)"
        reader?.pdf.setCurrentSelection(results[index],animate:false)
        reader?.pdf.scrollSelectionToVisible(nil)
    }
}
