import AppKit
import PDFKit
import ImageIO
import UniformTypeIdentifiers

enum ExportFormat: String, CaseIterable {
    case png, jpg, txt, rtf, pdf
    var image: Bool { self == .png || self == .jpg }
    var type: UTType {
        switch self {
        case .png: return .png
        case .jpg: return .jpeg
        case .txt: return .plainText
        case .rtf: return .rtf
        case .pdf: return .pdf
        }
    }
}

struct ExportError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct DocumentExporter {
    static let queue = DispatchQueue(label: "iPdf.export", qos: .userInitiated)
    let format: ExportFormat
    let pages: [Int]
    let dpi: Int
    let quality: Double
    let stitch: Bool
    let name: String
    let progress = Progress(totalUnitCount: 0)
    var batch: Bool { format.image && !stitch && pages.count > 1 }

    func check() throws {
        if progress.isCancelled { throw CancellationError() }
    }

    func write(_ doc: PDFDocument, to destination: URL) throws {
        let fm = FileManager.default
        let temp = destination.deletingLastPathComponent().appendingPathComponent(".iPdf-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: temp) }
        let output = temp.appendingPathComponent(destination.lastPathComponent)
        if batch { try fm.createDirectory(at: output, withIntermediateDirectories: false) }
        progress.totalUnitCount = Int64(pages.count)
        func page(_ index: Int) throws -> PDFPage {
            try check()
            guard let p = doc.page(at: index) else { throw ExportError("无法读取第 \(index + 1) 页。") }
            return p
        }
        if format.image {
            if batch {
                for i in pages {
                    let file = name + String(format: "_%03d.", i + 1) + format.rawValue
                    try autoreleasepool { try render([page(i)], to: output.appendingPathComponent(file)) }
                }
            } else {
                try render(pages.map(page), to: output)
            }
        } else {
            let result = PDFDocument()
            let text = NSMutableAttributedString()
            var hasText = false
            for i in pages {
                try autoreleasepool {
                    let p = try page(i)
                    if format == .pdf {
                        guard let copy = p.copy() as? PDFPage else { throw ExportError("页面复制失败。") }
                        result.insert(copy, at: result.pageCount)
                    } else {
                        if i != pages.first { text.append(NSAttributedString(string: "\n\n")) }
                        let part = format == .rtf ? p.attributedString : p.string.map { NSAttributedString(string: $0) }
                        if let part {
                            if !part.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { hasText = true }
                            text.append(part)
                        }
                    }
                    progress.completedUnitCount += 1
                }
            }
            try check()
            if format == .pdf {
                guard result.write(to: output), PDFDocument(url: output)?.pageCount == pages.count else {
                    throw ExportError("PDF 写入失败，请检查磁盘空间。")
                }
            } else {
                guard hasText else { throw ExportError("所选页面没有可提取的文字，扫描件请导出为图片或 PDF。") }
                let data = format == .txt ? Data(text.string.utf8) :
                    try text.data(from: NSRange(location: 0, length: text.length),
                                  documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
                try data.write(to: output)
            }
        }
        try check()
        if !batch && fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: output)
        } else {
            try fm.moveItem(at: output, to: destination)
        }
    }

    private func render(_ list: [PDFPage], to url: URL) throws {
        let scale = CGFloat(dpi) / 72
        let limit = ExportError("图片尺寸过大，请降低分辨率、减少页数或改为每页一张。")
        var width = 0, height = 0
        let sizes = try list.map { page -> CGSize in
            try check()
            var size = page.bounds(for: .cropBox).size
            if page.rotation % 180 != 0 { size = CGSize(width: size.height, height: size.width) }
            let w = ceil(size.width * scale), h = ceil(size.height * scale)
            guard w > 0, h > 0, w <= 65000, h <= 65000 else { throw limit }
            width = max(width, Int(w))
            height += Int(h)
            guard height <= 65000, width * height <= 100_000_000 else { throw limit }
            return CGSize(width: w, height: h)
        }
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw limit }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        var y = CGFloat(height)
        for (page, size) in zip(list, sizes) {
            try check()
            y -= size.height
            autoreleasepool {
                ctx.saveGState()
                ctx.translateBy(x: floor((CGFloat(width) - size.width) / 2), y: y)
                ctx.clip(to: CGRect(origin: .zero, size: size))
                ctx.scaleBy(x: scale, y: scale)
                page.draw(with: .cropBox, to: ctx)
                ctx.restoreGState()
            }
            progress.completedUnitCount += 1
        }
        try check()
        guard let image = ctx.makeImage(),
              let target = CGImageDestinationCreateWithURL(url as CFURL, format.type.identifier as CFString, 1, nil)
        else { throw ExportError("无法创建图片。") }
        var options: [CFString: Any] = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi]
        if format == .jpg { options[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(target, image, options as CFDictionary)
        guard CGImageDestinationFinalize(target) else { throw ExportError("图片写入失败，请检查磁盘空间。") }
    }
}
