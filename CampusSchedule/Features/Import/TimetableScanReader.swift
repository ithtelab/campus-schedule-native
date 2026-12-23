import CoreTransferable
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

struct TimetableScanIssue: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// 在系统临时文件有效期内限量读取，避免先把完整的原图载入内存。
struct TimetableScanFile: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { file in
            try TimetableScanFile(url: file.file)
        }
    }

    init(url: URL) throws {
        do {
            data = try ScheduleFileReader.data(from: url, limit: TimetableScanLimit.bytes,
                tooLarge: "文件超过 20 MB，请裁剪图片或拆分 PDF。")
        } catch let error as AcademicEditFailure {
            throw TimetableScanIssue(error.localizedDescription)
        }
    }
}

/// 文件读取、PDF 解码和 Vision 请求在主线程外串行完成。原件仅供本次选择和校对。
actor TimetableScanReader {
    enum Input: Sendable {
        case file(URL)
        case photo(TimetableScanFile)
    }

    enum Source: Sendable {
        case document(Data, thumbnails: [CGImage])
        case image(CGImage)
    }

    struct Page: Sendable {
        let index: Int
        let content: TimetableScanLayout.Page
        let usedVision: Bool
    }

    struct Draft: Sendable, Identifiable {
        let id = UUID()
        let pages: [Page]
        let incompletePages: [Int]
        var text: String { pages.map(\.content.text).joined(separator: "\n\n") }
        var recognizedPages: Int { pages.filter(\.usedVision).count }
        var emptyPages: [Int] { pages.filter { $0.content.text.isEmpty }.map { $0.index + 1 } }
    }

    private static let excessiveText = TimetableScanIssue("文字过多，请只保留课表区域，分次识别。")
    private static let invalidPDF = TimetableScanIssue("无法打开这份 PDF，请重新导出或选择课表截图。")

    func prepare(_ input: Input) throws -> Source {
        try Task.checkCancellation()
        let file: TimetableScanFile
        let expectsPDF: Bool
        switch input {
        case .file(let url):
            file = try TimetableScanFile(url: url)
            expectsPDF = url.pathExtension.lowercased() == "pdf"
        case .photo(let photo):
            file = photo
            expectsPDF = false
        }
        if expectsPDF || file.data.starts(with: "%PDF-".utf8) {
            guard let pdf = PDFDocument(data: file.data) else { throw Self.invalidPDF }
            guard !pdf.isLocked && pdf.allowsCopying else {
                throw TimetableScanIssue("PDF 已锁定或不允许提取文字，请选择可复制的课表文件。")
            }
            guard pdf.pageCount > 0 else { throw Self.invalidPDF }
            guard pdf.pageCount <= TimetableScanLimit.pages else {
                throw TimetableScanIssue("一次最多识别 \(TimetableScanLimit.pages) 页，请先拆分 PDF。")
            }
            var thumbnails: [CGImage] = []
            for index in 0..<pdf.pageCount {
                try Task.checkCancellation()
                let thumbnail = try autoreleasepool {
                    guard let source = pdf.page(at: index) else { throw Self.invalidPDF }
                    return try Self.render(source, edge: 320)
                }
                thumbnails.append(thumbnail)
            }
            return .document(file.data, thumbnails: thumbnails)
        }
        return .image(try Self.thumbnail(file.data))
    }

    func reference(_ source: Source, index: Int, crop: TimetableScanCrop) throws -> CGImage {
        try Task.checkCancellation()
        switch source {
        case .image(let image):
            guard let rect = crop.rect(in: CGSize(width: CGFloat(image.width), height: CGFloat(image.height))),
                  let cropped = image.cropping(to: rect) else {
                throw TimetableScanIssue("裁剪区域过小，请保留更多课表内容。")
            }
            return cropped
        case .document(let data, _):
            guard let document = PDFDocument(data: data), (0..<document.pageCount).contains(index),
                  let page = document.page(at: index) else {
                throw Self.invalidPDF
            }
            return try Self.render(page)
        }
    }

    func read(_ source: Source, selection: Set<Int>, crop: TimetableScanCrop, asImage: Bool = false) throws -> Draft {
        try Task.checkCancellation()
        var pages: [Page] = []
        switch source {
        case .document(let data, _):
            guard let pdf = PDFDocument(data: data),
                  let indices = TimetableScanLimit.pageOrder(selection, count: pdf.pageCount) else {
                throw TimetableScanIssue("请勾选要识别的课表页。")
            }
            var length = 0
            for index in indices {
                try Task.checkCancellation()
                let (page, usedVision) = try autoreleasepool {
                    guard let source = pdf.page(at: index) else { throw Self.invalidPDF }
                    return try TimetableScanLayout.readPDFPage(asImage: asImage) {
                        try Self.textLayer(source)
                    } recognize: {
                        try Self.recognize(Self.render(source, grayscale: true))
                    }
                }
                length += max(page.text.utf16.count, page.original.utf16.count) + (pages.isEmpty ? 0 : 2)
                guard length <= TimetableScanLimit.textLength else { throw Self.excessiveText }
                pages.append(Page(index: index, content: page, usedVision: usedVision))
            }
        case .image:
            let image = try reference(source, index: 0, crop: crop)
            pages = [Page(index: 0, content: try Self.recognize(image), usedVision: true)]
        }
        try Task.checkCancellation()
        guard pages.contains(where: { !$0.content.text.isEmpty }) else {
            throw TimetableScanIssue("没有识别到文字。请使用清晰、正向的课表，保留星期和节次。")
        }
        let incompletePages = pages.compactMap { page -> Int? in
            guard !page.content.text.isEmpty, !page.content.restoredColumns,
                  !TimetableScanLayout.hasScheduleText(page.content.text) else { return nil }
            return page.index + 1
        }
        let result = Draft(pages: pages, incompletePages: incompletePages)
        guard result.text.utf16.count <= TimetableScanLimit.textLength else { throw Self.excessiveText }
        return result
    }

    private static func thumbnail(_ data: Data) throws -> CGImage {
        let invalid = TimetableScanIssue("无法读取图片，请改用 PNG、JPEG 或 HEIC 截图。")
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int else { throw invalid }
        guard TimetableScanLimit.acceptsImage(width: width, height: height) else {
            throw TimetableScanIssue("图片超过 5000 万像素或单边超过 16000 像素，请裁剪后重试。")
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: TimetableScanLimit.renderEdge
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw invalid
        }
        return image
    }

    private static func textLayer(_ page: PDFPage) throws -> TimetableScanLayout.Page {
        let count = page.numberOfCharacters
        guard count <= TimetableScanLimit.textLength else { throw excessiveText }
        let text = page.string ?? ""
        guard text.utf16.count <= TimetableScanLimit.textLength else { throw excessiveText }
        // PDFKit 的文字顺序可能按列排列。先整理几何位置，再判断文字层是否包含正文。
        var blocks: [TimetableScanLayout.Block] = []
        if page.rotation == 0, text.utf16.count == count {
            for word in text.split(whereSeparator: \.isWhitespace) {
                try Task.checkCancellation()
                let range = NSRange(word.startIndex..<word.endIndex, in: text)
                guard blocks.count < 2_000, let box = page.selection(for: range)?.bounds(for: page),
                      !box.isEmpty, box.midX.isFinite, box.midY.isFinite else {
                    blocks.removeAll()
                    break
                }
                blocks.append(.init(text: String(word), bounds: box))
            }
        }
        return TimetableScanLayout.page(blocks, original: text)
    }

    private static func render(_ page: PDFPage, edge: Int = TimetableScanLimit.renderEdge,
                               grayscale: Bool = false) throws -> CGImage {
        guard let reference = page.pageRef else { throw invalidPDF }
        let box = reference.getBoxRect(.cropBox)
        guard (1...14_400).contains(box.width), (1...14_400).contains(box.height),
              box.midX.isFinite, box.midY.isFinite else { throw invalidPDF }
        let scale = CGFloat(edge) / max(box.width, box.height)
        let rotated = page.rotation % 180 != 0
        let width = max(1, Int((rotated ? box.height : box.width) * scale))
        let height = max(1, Int((rotated ? box.width : box.height) * scale))
        // 原件中的底色能辅助核对跨节课程。仅识别扫描页时使用灰度位图以控制内存。
        let space = grayscale ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB()
        let alpha: CGImageAlphaInfo = grayscale ? .none : .noneSkipLast
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space, bitmapInfo: alpha.rawValue) else { throw invalidPDF }
        let rect = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(rect)
        context.concatenate(reference.getDrawingTransform(.cropBox, rect: rect, rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(reference)
        guard let image = context.makeImage() else { throw invalidPDF }
        return image
    }

    private static func recognize(_ image: CGImage) throws -> TimetableScanLayout.Page {
        try Task.checkCancellation()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        let supported = try request.supportedRecognitionLanguages()
        let preferred = ["zh-Hans", "zh-Hant", "en-US"].filter { supported.contains($0) }
        if !preferred.isEmpty { request.recognitionLanguages = preferred }
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        try Task.checkCancellation()
        var blocks: [TimetableScanLayout.Block] = []
        var length = 0
        for observation in request.results ?? [] {
            try Task.checkCancellation()
            guard let candidate = observation.topCandidates(1).first else { continue }
            let text = candidate.string
            length += text.utf16.count + 1
            guard length <= TimetableScanLimit.textLength else { throw excessiveText }
            let words = text.split(whereSeparator: \.isWhitespace)
            // 同一行可能包含多个星期表头，尽量取各个词的包围框。
            for word in words {
                guard blocks.count < 4_000 else { throw excessiveText }
                var bounds = observation.boundingBox
                if words.count > 1,
                   let box = try? candidate.boundingBox(for: word.startIndex..<word.endIndex) {
                    bounds = box.boundingBox
                }
                blocks.append(.init(text: String(word), bounds: bounds))
            }
        }
        return TimetableScanLayout.page(blocks)
    }
}
