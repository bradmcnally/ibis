import AppKit
import CoreText

@main struct Fixture {
  static func main() {
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    let pdf = CGContext(
      URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, mediaBox: &box, nil)!
    for index in 0..<Int(CommandLine.arguments[2])! {
      pdf.beginPDFPage(nil)
      pdf.setFillColor(CGColor(red: 0.93, green: 0.9, blue: 0.81, alpha: 1))
      pdf.fill(box)
      pdf.setFillColor(CGColor(gray: 0.12, alpha: 1))
      for row in 0..<12 {
        pdf.textPosition = CGPoint(x: 48, y: 720 - row * 30)
        let text = NSAttributedString(
          string:
            "Ibis reference page \(index+1) / line \(row). Restoration preserves fine strokes.",
          attributes: [.font: NSFont.systemFont(ofSize: 14)])
        CTLineDraw(CTLineCreateWithAttributedString(text), pdf)
      }
      pdf.endPDFPage()
    }
    pdf.closePDF()
  }
}
