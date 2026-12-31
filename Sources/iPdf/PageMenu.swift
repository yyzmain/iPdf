import AppKit
import PDFKit

extension Reader {
    func showPageMenu(_ event: NSEvent, hit: NSView) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.allowsContextMenuPlugIns = false
        if let selection = pdf.currentSelection, !selection.pages.isEmpty {
            let allowed = pdf.document?.allowsCopying == true
            menu.command("复制", #selector(copyText), self, "c").isEnabled = allowed
            menu.command("全选", #selector(PDFView.selectAll(_:)), pdf, "a")
            if allowed {
                menu.addItem(.separator())
                var title = "在文档中查找选中文字"
                if selection.pages.count == 1, let text = selection.string, !text.isEmpty {
                    let preview = String(text.prefix(16)).replacingOccurrences(of: "\n", with: " ")
                    let suffix = text.prefix(17).count > 16 ? "…" : ""
                    title = "在文档中查找“\(preview)\(suffix)”"
                }
                menu.command(title, #selector(findSelection(_:)), self).representedObject = selection
                // Keep the system's provider, target and selection context.
                let native = hit.menu(for: event) ?? pdf.menu(for: event)
                let items = native?.items ?? []
                for (prefixes, title) in [(["Translate", "翻译", "翻譯"], "翻译"),
                                           (["Search with", "使用“", "用“", "搜索网页"], "使用默认搜索引擎搜索")] {
                    if let original = items.first(where: { item in prefixes.contains { item.title.hasPrefix($0) } }),
                       let copy = original.copy() as? NSMenuItem {
                        copy.title = title
                        menu.addItem(copy)
                    }
                }
                withExtendedLifetime(native) { present(menu, event) }
                return
            }
        } else {
            for cmd in [Command.larger, .smaller, .actual, .fit, .width] {
                menu.command(cmd.label.0, #selector(run(_:)), self, cmd.label.1).tag = cmd.rawValue
            }
            menu.addItem(.separator())
            let layouts = NSMenu()
            menu.addItem(withTitle: "页面布局", action: nil, keyEquivalent: "").submenu = layouts
            for cmd in Command.allCases {
                guard let mode = cmd.layout else { continue }
                let item = layouts.command(cmd.label.0, #selector(run(_:)), self)
                item.tag = cmd.rawValue
                item.state = pdf.displayMode == mode ? .on : .off
            }
            menu.addItem(.separator())
            menu.command(toolbarHidden ? "显示工具栏" : "隐藏工具栏", #selector(toggleReaderToolbar), self, "t")
                .keyEquivalentModifierMask = [.option, .command]
            if let window {
                let title = window.styleMask.contains(.fullScreen) ? "退出全屏" : "进入全屏"
                menu.command(title, #selector(NSWindow.toggleFullScreen(_:)), window, "f")
                    .keyEquivalentModifierMask = [.control, .command]
            }
            menu.addItem(.separator())
            menu.command("导出…", #selector(exportCurrentPage), self)
            menu.addItem(.separator())
            menu.command("复制文件路径", #selector(copyDocumentPath), self)
            menu.command("在 Finder 中显示", #selector(revealDocument), self)
        }
        present(menu, event)
    }

    private func present(_ menu: NSMenu, _ event: NSEvent) {
        menu.popUp(positioning: nil, at: pdf.convert(event.locationInWindow, from: nil), in: pdf)
    }

    @objc private func copyText() { pdf.copy(nil) }

    @objc private func findSelection(_ item: NSMenuItem) {
        guard pdf.document?.allowsCopying == true, let selection = item.representedObject as? PDFSelection,
              let text = selection.string, !text.isEmpty else { return }
        search.field.stringValue = text
        search.show()
        search.changed()
    }

    @objc private func copyDocumentPath() {
        guard let url = window?.representedURL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }

    @objc private func revealDocument() {
        guard let url = window?.representedURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

private extension NSMenu {
    @discardableResult
    func command(_ title: String, _ action: Selector, _ target: AnyObject, _ key: String = "") -> NSMenuItem {
        let item = addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = target
        return item
    }
}
