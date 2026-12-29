import Foundation
#if canImport(PDFKit)
import PDFKit
#endif

/// Gets the words of a PDF and where they are, using the system's own PDF engine.
enum PDFTextExtractor {
    static func pages(in data: Data) throws -> [[PDFWord]] {
        #if canImport(PDFKit)
        guard let document = PDFDocument(data: data) else { throw ImportError.unreadable }
        guard !document.isLocked else { throw ImportError.passwordProtected }
        return (0..<document.pageCount).compactMap { document.page(at: $0) }.map(words)
        #else
        throw ImportError.pdfUnsupported
        #endif
    }

    #if canImport(PDFKit)
    private static func words(on page: PDFPage) -> [PDFWord] {
        guard let text = page.string as NSString?, text.length > 0 else { return [] }
        let frame = page.bounds(for: .mediaBox)
        let separators = CharacterSet.whitespacesAndNewlines
        var words: [PDFWord] = []
        var position = 0

        while position < text.length {
            let start = text.rangeOfCharacter(
                from: separators.inverted, range: NSRange(location: position, length: text.length - position))
            guard start.location != NSNotFound else { break }
            let rest = NSRange(location: start.location, length: text.length - start.location)
            let gap = text.rangeOfCharacter(from: separators, range: rest)
            let end = gap.location == NSNotFound ? text.length : gap.location
            let range = NSRange(location: start.location, length: end - start.location)
            position = end

            guard let selection = page.selection(for: range) else { continue }
            let box = upright(selection.bounds(for: page), in: frame, rotation: page.rotation)
            guard box.width > 0, box.height > 0 else { continue }
            words.append(PDFWord(text: text.substring(with: range), x: box.minX, y: box.minY, width: box.width, height: box.height))
        }
        return words
    }

    /// Landscape statements are often stored sideways with a note to turn them.
    private static func upright(_ box: CGRect, in frame: CGRect, rotation: Int) -> CGRect {
        switch ((rotation % 360) + 360) % 360 {
        case 90: CGRect(x: box.minY, y: frame.maxX - box.maxX, width: box.height, height: box.width)
        case 180: CGRect(x: frame.maxX - box.maxX, y: frame.maxY - box.maxY, width: box.width, height: box.height)
        case 270: CGRect(x: frame.maxY - box.maxY, y: box.minX, width: box.height, height: box.width)
        default: box
        }
    }
    #endif
}
