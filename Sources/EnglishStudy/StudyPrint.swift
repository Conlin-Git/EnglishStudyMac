import AppKit
import PDFKit
import CoreText

enum StudyPrint {
    static func document(_ content: NSAttributedString) -> PDFDocument? {
        let raw = NSMutableData()
        guard let consumer = CGDataConsumer(data: raw as CFMutableData) else { return nil }
        var bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let context = CGContext(consumer: consumer, mediaBox: &bounds, nil) else { return nil }
        let framesetter = CTFramesetterCreateWithAttributedString(content)
        let path = CGPath(rect: bounds.insetBy(dx: 46, dy: 48), transform: nil)
        var offset = 0
        while offset < content.length {
            context.beginPDFPage(nil)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: offset, length: 0), path, nil)
            CTFrameDraw(frame, context)
            let count = CTFrameGetVisibleStringRange(frame).length
            context.endPDFPage()
            guard count > 0 else { return nil }
            offset += count
        }
        context.closePDF()
        return PDFDocument(data: raw as Data)
    }
}
