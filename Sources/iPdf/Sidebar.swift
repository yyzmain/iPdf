import AppKit
import PDFKit

final class Sidebar: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
    let view = NSView()
    private var width: NSLayoutConstraint?
    var savedWidth: CGFloat = 200
    var showsOutline = false

    @objc private func drag(_ gesture: NSPanGestureRecognizer) {
        guard let width else { return }
        width.constant = min(350,max(155,width.constant + gesture.translation(in:view).x))
        gesture.setTranslation(.zero,in:view)
        savedWidth = width.constant
        if gesture.state == .ended || gesture.state == .cancelled {
            view.window?.contentView?.layoutSubtreeIfNeeded()
            let reader = view.window?.windowController as? Reader
            reader?.resize()
            reader?.schedule()
        }
    }
    private weak var pdf: PDFView?
    private var root: PDFOutline?
    private let tabs = NSSegmentedControl(labels:["缩略图","目录"],trackingMode:.selectOne,target:nil,action:nil)
    private let thumbs = PDFThumbnailView()
    private let tree = NSOutlineView()
    private let scroll = NSScrollView()

    func attach(_ pdf: PDFView) {
        guard self.pdf == nil else { return }
        self.pdf = pdf
        root = pdf.document?.outlineRoot
        tabs.target = self
        tabs.action = #selector(change)
        let hasOutline = (root?.numberOfChildren ?? 0) > 0
        tabs.setEnabled(hasOutline,forSegment:1)
        tabs.selectedSegment = showsOutline && hasOutline ? 1 : 0
        thumbs.pdfView = pdf
        thumbs.thumbnailSize = NSSize(width:128,height:160)
        let col = NSTableColumn(identifier:.init("title"))
        tree.addTableColumn(col)
        tree.outlineTableColumn = col
        tree.headerView = nil
        tree.dataSource = self
        tree.delegate = self
        scroll.documentView = tree
        scroll.hasVerticalScroller = true
        width = view.widthAnchor.constraint(equalToConstant:savedWidth)
        width?.isActive = true
        for child in [tabs,thumbs,scroll] as [NSView] {
            view.addSubview(child)
            child.translatesAutoresizingMaskIntoConstraints = false
            if child === tabs {
                child.topAnchor.constraint(equalTo:view.topAnchor).isActive = true
                child.centerXAnchor.constraint(equalTo:view.centerXAnchor).isActive = true
            } else {
                NSLayoutConstraint.activate([child.topAnchor.constraint(equalTo:tabs.bottomAnchor,constant:6),
                    child.bottomAnchor.constraint(equalTo:view.bottomAnchor),child.leftAnchor.constraint(equalTo:view.leftAnchor),
                    child.rightAnchor.constraint(equalTo:view.rightAnchor)])
            }
        }
        let handle = NSView()
        handle.translatesAutoresizingMaskIntoConstraints = false
        handle.addGestureRecognizer(NSPanGestureRecognizer(target:self,action:#selector(drag(_:))))
        view.addSubview(handle)
        NSLayoutConstraint.activate([handle.widthAnchor.constraint(equalToConstant:6),
            handle.trailingAnchor.constraint(equalTo:view.trailingAnchor),
            handle.heightAnchor.constraint(equalTo:view.heightAnchor),
            handle.topAnchor.constraint(equalTo:view.topAnchor)])
        updateViews()
    }
    @objc func change() {
        showsOutline = tabs.selectedSegment == 1
        updateViews()
        (view.window?.windowController as? Reader)?.schedule()
    }
    private func updateViews() {
        scroll.isHidden = tabs.selectedSegment == 0
        thumbs.isHidden = !scroll.isHidden
        if !scroll.isHidden { tree.reloadData() }
    }
    func outlineView(_ outlineView:NSOutlineView, numberOfChildrenOfItem item:Any?) -> Int {
        ((item as? PDFOutline) ?? root)?.numberOfChildren ?? 0
    }
    func outlineView(_ outlineView:NSOutlineView, child index:Int, ofItem item:Any?) -> Any {
        guard let parent = (item as? PDFOutline) ?? root,
              (0..<parent.numberOfChildren).contains(index),
              let child = parent.child(at:index) else { return PDFOutline() }
        return child
    }
    func outlineView(_ outlineView:NSOutlineView, isItemExpandable item:Any) -> Bool {
        ((item as? PDFOutline)?.numberOfChildren ?? 0) > 0
    }
    func outlineView(_ outlineView:NSOutlineView, viewFor tableColumn:NSTableColumn?, item:Any) -> NSView? {
        NSTextField(labelWithString:(item as? PDFOutline)?.label ?? "未命名")
    }
    func outlineViewSelectionDidChange(_ notification:Notification) {
        guard tree.selectedRow >= 0, let node = tree.item(atRow:tree.selectedRow) as? PDFOutline else { return }
        if let dest = node.destination ?? (node.action as? PDFActionGoTo)?.destination { pdf?.go(to:dest) }
    }
}
