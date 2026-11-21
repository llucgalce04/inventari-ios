import UIKit

/// TXT para importar en Octan (idéntico al del programa de PC) y PDF del informe.
enum Exporter {

    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = format
        return f
    }

    /// `código;cantidad;ddmmaa;hhmmss` + CRLF por línea, como generaba Inventari.exe.
    static func txt(_ inventory: Inventory) -> Data {
        let day = formatter("ddMMyy"), time = formatter("HHmmss")
        var s = ""
        for e in inventory.entries {
            s += "\(e.code);\(e.qty);\(day.string(from: e.updated));\(time.string(from: e.updated))\r\n"
        }
        return Data(s.utf8)
    }

    static func writeTXT(_ inventory: Inventory) throws -> URL {
        let url = AppPaths.exports.appendingPathComponent("inventari\(formatter("ddMMyy").string(from: inventory.created)).txt")
        try txt(inventory).write(to: url, options: .atomic)
        return url
    }

    static func writePDF(_ inventory: Inventory) throws -> URL {
        let url = AppPaths.exports.appendingPathComponent("inventario_\(formatter("ddMMyy_HHmmss").string(from: Date())).pdf")
        try pdf(inventory).write(to: url, options: .atomic)
        return url
    }

    static func pdf(_ inventory: Inventory) -> Data {
        let page = CGRect(x: 0, y: 0, width: 595.2, height: 841.8)       // A4
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: "Informe d'Inventari",
                               kCGPDFContextCreator as String: "Inventari"]
        let renderer = UIGraphicsPDFRenderer(bounds: page, format: format)

        let margin: CGFloat = 36, rowH: CGFloat = 22
        let codeW: CGFloat = 92, qtyW: CGFloat = 78
        let descW = page.width - 2 * margin - codeW - qtyW
        let columns: [(title: String, width: CGFloat, align: NSTextAlignment)] = [
            ("Producte", codeW, .center), ("Descripció", descW, .left), ("Quantitat", qtyW, .center),
        ]
        let rowFill = UIColor(red: 173 / 255, green: 216 / 255, blue: 230 / 255, alpha: 1)
        let border = UIColor(white: 0.55, alpha: 1)

        func attrs(_ font: UIFont, _ align: NSTextAlignment, _ color: UIColor = .black) -> [NSAttributedString.Key: Any] {
            let p = NSMutableParagraphStyle()
            p.alignment = align
            p.lineBreakMode = .byTruncatingTail
            return [.font: font, .paragraphStyle: p, .foregroundColor: color]
        }
        func drawRow(_ values: [String], y: CGFloat, font: UIFont, fill: UIColor?) {
            var x = margin
            for (i, col) in columns.enumerated() {
                let cell = CGRect(x: x, y: y, width: col.width, height: rowH)
                if let fill { fill.setFill(); UIRectFill(cell) }
                border.setStroke()
                let path = UIBezierPath(rect: cell)
                path.lineWidth = 0.5
                path.stroke()
                let inset = cell.insetBy(dx: 5, dy: (rowH - font.lineHeight) / 2)
                (values[i] as NSString).draw(in: inset, withAttributes: attrs(font, col.align))
                x += col.width
            }
        }

        let dateText = formatter("dd/MM/yyyy HH:mm").string(from: Date())
        return renderer.pdfData { ctx in
            var y: CGFloat = 0
            var pageNumber = 0
            func newPage() {
                ctx.beginPage()
                pageNumber += 1
                y = margin
                if pageNumber == 1 {
                    ("Informe d'Inventari" as NSString).draw(in: CGRect(x: margin, y: y, width: page.width - 2 * margin, height: 24),
                                                             withAttributes: attrs(.boldSystemFont(ofSize: 16), .center))
                    y += 26
                    let summary = "\(dateText) · \(inventory.entries.count) productes · \(inventory.units) unitats"
                    (summary as NSString).draw(in: CGRect(x: margin, y: y, width: page.width - 2 * margin, height: 16),
                                               withAttributes: attrs(.systemFont(ofSize: 10), .center, .darkGray))
                    y += 26
                }
                ("\(pageNumber)" as NSString).draw(in: CGRect(x: margin, y: page.height - margin + 8, width: page.width - 2 * margin, height: 14),
                                                   withAttributes: attrs(.systemFont(ofSize: 9), .right, .gray))
                drawRow(columns.map { $0.title }, y: y, font: .boldSystemFont(ofSize: 11), fill: UIColor(white: 0.92, alpha: 1))
                y += rowH
            }
            newPage()
            for (i, e) in inventory.entries.enumerated() {
                if y + rowH > page.height - margin { newPage() }
                drawRow([e.code, e.name.isEmpty ? "(no és al catàleg)" : e.name, "\(e.qty)"],
                        y: y, font: .systemFont(ofSize: 10.5), fill: i % 2 == 1 ? rowFill : nil)
                y += rowH
            }
        }
    }
}
