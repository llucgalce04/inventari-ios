import Foundation

struct Product: Identifiable, Hashable {
    let id: Int              // -1 = código que no está en el catálogo
    let code: String         // código de artículo de Octan (el que va al TXT)
    let name: String
    let family: String
    let barcodes: [String]
    let stock: String?       // existencias según Octan
    let suppliers: [String]

    var inCatalog: Bool { id >= 0 }

    static func unknown(_ code: String) -> Product {
        Product(id: -1, code: code, name: "", family: "", barcodes: [code], stock: nil, suppliers: [])
    }
}

/// Catálogo en memoria con índices para encontrar un producto al instante por código de barras o código.
final class Catalog {
    let products: [Product]
    let barcodeCount: Int
    let familyCount: Int

    private var byBarcode: [String: [Int]] = [:]
    private var byCode: [String: [Int]] = [:]
    private var byBarcodeNorm: [String: [Int]] = [:]
    private var byCodeNorm: [String: [Int]] = [:]
    private let searchText: [String]

    init(products: [Product]) {
        self.products = products
        var barcodes = Set<String>()
        for p in products {
            for b in p.barcodes {
                barcodes.insert(b)
                byBarcode[b, default: []].append(p.id)
                byBarcodeNorm[Catalog.norm(b), default: []].append(p.id)
            }
            byCode[p.code, default: []].append(p.id)
            byCodeNorm[Catalog.norm(p.code), default: []].append(p.id)
        }
        barcodeCount = barcodes.count
        familyCount = Set(products.map(\.family)).count
        searchText = products.map { Catalog.fold("\($0.name) \($0.code) \($0.barcodes.joined(separator: " "))") }
    }

    /// Ceros a la izquierda fuera: "010509" y "10509" (o UPC-A con y sin el 0 de EAN-13) son el mismo código.
    static func norm(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty, t.allSatisfy({ $0.isASCII && $0.isNumber }) {
            let z = t.drop { $0 == "0" }
            return z.isEmpty ? "0" : String(z)
        }
        return t.uppercased()
    }

    static func fold(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
    }

    /// Productos que corresponden a lo leído (normalmente 1; varios si el código es ambiguo).
    func lookup(_ raw: String) -> [Product] {
        let v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return [] }
        var variants = [v]
        if let upca = Barcode.expandUPCE(v) { variants.append(upca) }
        let tables: [(String) -> [Int]?] = [
            { self.byBarcode[$0] }, { self.byCode[$0] },
            { self.byBarcodeNorm[Catalog.norm($0)] }, { self.byCodeNorm[Catalog.norm($0)] },
        ]
        for table in tables {
            for candidate in variants {
                if let ids = table(candidate), !ids.isEmpty {
                    var seen = Set<Int>()
                    return ids.filter { seen.insert($0).inserted }.map { products[$0] }
                }
            }
        }
        return []
    }

    func search(_ text: String, limit: Int = 200) -> [Product] {
        let tokens = Catalog.fold(text).split(separator: " ").map(String.init)
        guard !tokens.isEmpty else { return [] }
        var out: [Product] = []
        for (i, s) in searchText.enumerated() where tokens.allSatisfy({ s.contains($0) }) {
            out.append(products[i])
            if out.count >= limit { break }
        }
        return out
    }
}

enum Barcode {
    /// Dígito de control GTIN (EAN-8, UPC-A, EAN-13, ITF-14).
    static func gtinValid(_ s: String) -> Bool {
        let digits = s.compactMap { $0.isASCII ? $0.wholeNumberValue : nil }
        guard digits.count == s.count, [8, 12, 13, 14].contains(digits.count), let check = digits.last else { return false }
        var sum = 0
        for (i, d) in digits.dropLast().reversed().enumerated() { sum += d * (i % 2 == 0 ? 3 : 1) }
        return (10 - sum % 10) % 10 == check
    }

    /// UPC-E (8 dígitos) → UPC-A (12 dígitos).
    static func expandUPCE(_ s: String) -> String? {
        let d = Array(s)
        guard d.count == 8, d.allSatisfy({ $0.isASCII && $0.isNumber }), d[0] == "0" || d[0] == "1" else { return nil }
        let m = Array(d[1...6])
        let body: String
        switch m[5] {
        case "0", "1", "2": body = "\(m[0])\(m[1])\(m[5])0000\(m[2])\(m[3])\(m[4])"
        case "3": body = "\(m[0])\(m[1])\(m[2])00000\(m[3])\(m[4])"
        case "4": body = "\(m[0])\(m[1])\(m[2])\(m[3])00000\(m[4])"
        default: body = "\(m[0])\(m[1])\(m[2])\(m[3])\(m[4])0000\(m[5])"
        }
        return "\(d[0])\(body)\(d[7])"
    }

    /// ¿Es creíble esta lectura? Para EAN/UPC exige dígito de control correcto.
    static func plausible(_ value: String, symbology: String) -> Bool {
        guard !value.isEmpty, value.count <= 64 else { return false }
        let sym = symbology.lowercased()
        if (sym.contains("upce") || sym.contains("upc-e")) && value.count == 8 {
            if let a = expandUPCE(value) { return gtinValid(a) }
            return false
        }
        if sym.contains("ean") || sym.contains("upc") {
            return gtinValid(value)
        }
        return value.count >= 3
    }
}
