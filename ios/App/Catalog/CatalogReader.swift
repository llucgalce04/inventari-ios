import Foundation

/// Lee catálogos de productos en cualquiera de los formatos que salen de Octan o de Excel:
///  - .xls Excel 97-2003 (BIFF8 dentro de un contenedor OLE2/CFB)
///  - .xls "crudo" de Octan (BIFF2..5 sin contenedor)
///  - .csv (UTF-8 o Windows-1252, separado por ; , o tabulador, incluido el CSV roto de Octan)
/// y lo interpreta buscando la fila de cabecera (Código / Artículo / Cód. barras / Familia…).
enum CatalogReader {

    enum ReadError: LocalizedError {
        case xlsx, notBIFF, noHeader, empty, corrupt

        var errorDescription: String? {
            switch self {
            case .xlsx: return "Es un .xlsx. Guárdalo como «Libro de Excel 97-2003 (.xls)» o como CSV."
            case .notBIFF: return "El archivo .xls no tiene un formato reconocible."
            case .noHeader: return "No encuentro la fila de cabecera (Código, Artículo, Cód. barras…)."
            case .empty: return "El archivo no contiene productos."
            case .corrupt: return "El archivo está dañado."
            }
        }
    }

    static func read(data: Data) throws -> [Product] {
        let bytes = [UInt8](data)
        if bytes.count >= 4, bytes[0] == 0x50, bytes[1] == 0x4B { throw ReadError.xlsx }
        let grid: [[String]]
        if isBIFF(bytes) {
            grid = try biffGrid(try cfbStream(bytes))
        } else {
            grid = csvGrid(data)
        }
        let products = try interpret(grid)
        guard !products.isEmpty else { throw ReadError.empty }
        return products
    }

    // MARK: - Bytes

    private struct Bytes {
        let b: [UInt8]
        init(_ b: [UInt8]) { self.b = b }
        var count: Int { b.count }
        func u8(_ i: Int) -> Int { i >= 0 && i < b.count ? Int(b[i]) : 0 }
        func u16(_ i: Int) -> Int { u8(i) | (u8(i + 1) << 8) }
        func u32(_ i: Int) -> UInt32 {
            UInt32(u8(i)) | (UInt32(u8(i + 1)) << 8) | (UInt32(u8(i + 2)) << 16) | (UInt32(u8(i + 3)) << 24)
        }
        func f64(_ i: Int) -> Double {
            var v: UInt64 = 0
            for k in 0..<8 { v |= UInt64(u8(i + k)) << (8 * UInt64(k)) }
            return Double(bitPattern: v)
        }
        func slice(_ start: Int, _ length: Int) -> [UInt8] {
            let s = max(0, min(start, b.count)), e = max(s, min(start + length, b.count))
            return Array(b[s..<e])
        }
    }

    private static let cfbMagic: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]

    private static func isBIFF(_ b: [UInt8]) -> Bool {
        if b.count >= 8, Array(b[0..<8]) == cfbMagic { return true }
        return b.count >= 4 && b[0] == 0x09 && [0x00, 0x02, 0x04, 0x08].contains(b[1])
    }

    // MARK: - CFB (OLE2)

    /// Devuelve el stream "Workbook"/"Book". Si el archivo no es OLE2 (BIFF crudo de Octan) lo devuelve tal cual.
    private static func cfbStream(_ b: [UInt8]) throws -> [UInt8] {
        guard b.count >= 512, Array(b[0..<8]) == cfbMagic else { return b }
        let r = Bytes(b)
        let ss = 1 << r.u16(0x1E), mss = 1 << r.u16(0x20)
        guard ss >= 128, ss <= 65536, mss >= 16 else { throw ReadError.corrupt }
        let nFat = Int(r.u32(0x2C)), dir0 = r.u32(0x30), cutoff = Int(r.u32(0x38))
        let miniFat0 = r.u32(0x3C), difat0 = r.u32(0x44), nDifat = Int(r.u32(0x48))

        func sector(_ s: UInt32) -> [UInt8] {
            let start = (Int(s) + 1) * ss
            guard s < 0xFFFFFFFA, start < b.count else { return [] }
            return Array(b[start..<min(start + ss, b.count)])
        }
        var difat: [UInt32] = (0..<109).map { r.u32(0x4C + 4 * $0) }
        var next = difat0
        for _ in 0..<min(nDifat, 100_000) {
            guard next < 0xFFFFFFFA else { break }
            let sec = Bytes(sector(next))
            let n = ss / 4
            for k in 0..<(n - 1) { difat.append(sec.u32(4 * k)) }
            next = sec.u32(4 * (n - 1))
        }
        var fat: [UInt32] = []
        for k in 0..<min(nFat, difat.count) {
            let sec = Bytes(sector(difat[k]))
            for j in 0..<(sec.count / 4) { fat.append(sec.u32(4 * j)) }
        }
        func chain(_ start: UInt32, _ table: [UInt32]) -> [UInt32] {
            var out: [UInt32] = [], seen = Set<UInt32>(), s = start
            while s < 0xFFFFFFFA, Int(s) < table.count, !seen.contains(s) {
                seen.insert(s); out.append(s); s = table[Int(s)]
            }
            return out
        }
        func readChain(_ start: UInt32) -> [UInt8] {
            var out: [UInt8] = []
            for s in chain(start, fat) { out += sector(s) }
            return out
        }

        let dir = readChain(dir0)
        struct Entry { let name: String; let type: Int; let start: UInt32; let size: Int }
        var entries: [Entry] = []
        for k in 0..<(dir.count / 128) {
            let e = Bytes(Array(dir[(k * 128)..<((k + 1) * 128)]))
            let nameLen = min(e.u16(0x40), 64)
            var units: [UInt16] = []
            if nameLen >= 2 { for j in 0..<(nameLen / 2 - 1) { units.append(UInt16(e.u16(2 * j))) } }
            entries.append(Entry(name: String(decoding: units, as: UTF16.self), type: e.u8(0x42),
                                 start: e.u32(0x74), size: Int(e.u32(0x78))))
        }
        guard let root = entries.first else { throw ReadError.corrupt }
        for wanted in ["workbook", "book"] {
            guard let e = entries.first(where: { $0.type == 2 && $0.name.lowercased() == wanted }) else { continue }
            var data: [UInt8]
            if e.size < cutoff {
                let ministream = readChain(root.start)
                let mf = Bytes(readChain(miniFat0))
                let miniFat = (0..<(mf.count / 4)).map { mf.u32(4 * $0) }
                data = []
                for m in chain(e.start, miniFat) {
                    let s = Int(m) * mss
                    if s < ministream.count { data += ministream[s..<min(s + mss, ministream.count)] }
                }
            } else {
                data = readChain(e.start)
            }
            return Array(data.prefix(e.size))
        }
        throw ReadError.notBIFF
    }

    // MARK: - BIFF

    private static func decode8(_ bytes: [UInt8]) -> String {
        if let s = String(bytes: bytes, encoding: .windowsCP1252) { return s }
        return String(decoding: bytes.map { UInt16($0) }, as: UTF16.self)
    }

    private static func unicode(_ d: Bytes, at start: Int, count: Int, high: Bool) -> String {
        var units: [UInt16] = []
        units.reserveCapacity(count)
        for k in 0..<count {
            if high {
                guard start + 2 * k + 1 < d.count else { break }
                units.append(UInt16(d.u16(start + 2 * k)))
            } else {
                guard start + k < d.count else { break }
                units.append(UInt16(d.u8(start + k)))
            }
        }
        return String(decoding: units, as: UTF16.self)
    }

    private static func rk(_ v: UInt32) -> Double {
        var x: Double
        if v & 2 != 0 {
            x = Double(Int32(bitPattern: v & 0xFFFF_FFFC) >> 2)
        } else {
            x = Double(bitPattern: UInt64(v & 0xFFFF_FFFC) << 32)
        }
        if v & 1 != 0 { x /= 100 }
        return x
    }

    private static func fmt(_ x: Double) -> String {
        if x.isFinite, x == x.rounded(), abs(x) < 1e15 { return String(Int64(x)) }
        return String(x)
    }

    /// Tabla de cadenas compartidas (SST) de BIFF8, que puede continuar en registros CONTINUE.
    private static func readSST(_ segs: [[UInt8]]) -> [String] {
        guard let first = segs.first, first.count >= 8 else { return [] }
        let unique = Int(Bytes(first).u32(4))
        var out: [String] = []
        out.reserveCapacity(min(unique, 1_000_000))
        var si = 0, pos = 8

        func take(_ n: Int) -> [UInt8] {
            var res: [UInt8] = [], left = n
            while left > 0, si < segs.count {
                if pos >= segs[si].count { si += 1; pos = 0; continue }
                let k = min(left, segs[si].count - pos)
                res += segs[si][pos..<(pos + k)]
                pos += k; left -= k
            }
            return res
        }

        for _ in 0..<unique {
            if si < segs.count, pos >= segs[si].count { si += 1; pos = 0 }
            guard si < segs.count else { break }
            let h = take(3)
            guard h.count == 3 else { break }
            let cch = Int(h[0]) | (Int(h[1]) << 8)
            let flags = h[2]
            var runs = 0, ext = 0
            if flags & 0x08 != 0 { let x = take(2); if x.count == 2 { runs = Int(x[0]) | (Int(x[1]) << 8) } }
            if flags & 0x04 != 0 { let x = take(4); if x.count == 4 { ext = Int(Bytes(x).u32(0)) } }
            var high = flags & 0x01 != 0
            var got = 0
            var units: [UInt16] = []
            units.reserveCapacity(cch)
            while got < cch, si < segs.count {
                if pos >= segs[si].count {
                    si += 1; pos = 0
                    guard si < segs.count, !segs[si].isEmpty else { break }
                    high = segs[si][0] & 0x01 != 0
                    pos = 1
                    continue
                }
                let seg = segs[si]
                let width = high ? 2 : 1
                let k = min(cch - got, (seg.count - pos) / width)
                if k == 0 { pos = seg.count; continue }
                if high {
                    for j in 0..<k { units.append(UInt16(seg[pos + 2 * j]) | (UInt16(seg[pos + 2 * j + 1]) << 8)) }
                } else {
                    for j in 0..<k { units.append(UInt16(seg[pos + j])) }
                }
                pos += k * width
                got += k
            }
            _ = take(4 * runs + ext)
            out.append(String(decoding: units, as: UTF16.self))
        }
        return out
    }

    /// Celdas de la primera hoja de cálculo como texto.
    private static func biffGrid(_ w: [UInt8]) throws -> [[String]] {
        let r = Bytes(w)
        guard w.count >= 8 else { throw ReadError.notBIFF }
        let bofType = r.u16(0)
        guard [0x0809, 0x0409, 0x0209, 0x0009].contains(bofType) else { throw ReadError.notBIFF }
        let version = r.u16(2) >= 2 ? r.u16(4) : 0
        let biff8 = bofType == 0x0809 && version == 0x0600

        var sst: [String] = []
        var sheetOffset: Int?
        if biff8 {
            var segs: [[UInt8]] = []
            var inSST = false
            var i = 0
            while i + 4 <= w.count {
                let t = r.u16(i), n = r.u16(i + 2)
                let d = Array(w[(i + 4)..<min(i + 4 + n, w.count)])
                i += 4 + n
                if t == 0x00FC { segs = [d]; inSST = true; continue }
                if t == 0x003C, inSST { segs.append(d); continue }
                inSST = false
                if t == 0x0085, d.count >= 6, d[5] == 0, sheetOffset == nil { sheetOffset = Int(Bytes(d).u32(0)) }
                if t == 0x000A { break }
            }
            if !segs.isEmpty { sst = readSST(segs) }
        }

        var rows: [[String]] = []
        func put(_ row: Int, _ col: Int, _ value: String) {
            guard row >= 0, col >= 0, row < 1_048_576, col < 16_384 else { return }
            if rows.count <= row { rows.append(contentsOf: Array(repeating: [], count: row + 1 - rows.count)) }
            if rows[row].count <= col { rows[row].append(contentsOf: Array(repeating: "", count: col + 1 - rows[row].count)) }
            rows[row][col] = value
        }

        var i = biff8 ? (sheetOffset ?? 0) : 0
        var first = true
        var pendingFormula: (Int, Int)?
        while i + 4 <= w.count {
            let t = r.u16(i), n = r.u16(i + 2)
            let d = Bytes(Array(w[(i + 4)..<min(i + 4 + n, w.count)]))
            i += 4 + n
            if first { first = false; continue }          // BOF de la hoja
            if t == 0x000A { break }                       // EOF
            let len = d.count
            switch t {
            case 0x0004:                                   // LABEL (BIFF2)
                guard len >= 8 else { break }
                put(d.u16(0), d.u16(2), decode8(d.slice(8, d.u8(7))))
            case 0x0003:                                   // NUMBER (BIFF2)
                guard len >= 15 else { break }
                put(d.u16(0), d.u16(2), fmt(d.f64(7)))
            case 0x0002:                                   // INTEGER (BIFF2)
                guard len >= 9 else { break }
                put(d.u16(0), d.u16(2), String(d.u16(7)))
            case 0x0203:                                   // NUMBER
                guard len >= 14 else { break }
                put(d.u16(0), d.u16(2), fmt(d.f64(6)))
            case 0x027E:                                   // RK
                guard len >= 10 else { break }
                put(d.u16(0), d.u16(2), fmt(rk(d.u32(6))))
            case 0x00BD:                                   // MULRK
                guard len >= 6 else { break }
                let row = d.u16(0), c0 = d.u16(2)
                for k in 0..<((len - 6) / 6) { put(row, c0 + k, fmt(rk(d.u32(4 + 6 * k + 2)))) }
            case 0x00FD:                                   // LABELSST
                guard len >= 10 else { break }
                let k = Int(d.u32(6))
                if k < sst.count { put(d.u16(0), d.u16(2), sst[k]) }
            case 0x0204, 0x00D6:                           // LABEL / RSTRING (BIFF3-8)
                guard len >= 8 else { break }
                let cch = d.u16(6)
                if biff8 {
                    put(d.u16(0), d.u16(2), unicode(d, at: 9, count: cch, high: d.u8(8) & 1 != 0))
                } else {
                    put(d.u16(0), d.u16(2), decode8(d.slice(8, cch)))
                }
            case 0x0006:                                   // FORMULA: resultado guardado
                guard len >= 14 else { break }
                if d.u8(12) == 0xFF && d.u8(13) == 0xFF {
                    pendingFormula = d.u8(6) == 0 ? (d.u16(0), d.u16(2)) : nil
                } else {
                    put(d.u16(0), d.u16(2), fmt(d.f64(6)))
                    pendingFormula = nil
                }
            case 0x0207:                                   // STRING (resultado de fórmula)
                if let pf = pendingFormula {
                    let cch = d.u16(0)
                    let s = biff8 ? unicode(d, at: 3, count: cch, high: d.u8(2) & 1 != 0) : decode8(d.slice(2, cch))
                    put(pf.0, pf.1, s)
                }
                pendingFormula = nil
            default:
                break
            }
        }
        return rows
    }

    // MARK: - CSV

    private static func csvGrid(_ data: Data) -> [[String]] {
        let bytes = [UInt8](data)
        let text: String
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
            text = String(decoding: bytes.dropFirst(3), as: UTF8.self)
        } else if let s = String(data: data, encoding: .utf8) {
            text = s
        } else {
            text = decode8(bytes)
        }

        let lines = text.components(separatedBy: CharacterSet.newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let sample = Array(lines.prefix(30))
        func occurrences(_ c: Character) -> Int {
            var n = 0
            for line in sample { for ch in line where ch == c { n += 1 } }
            return n
        }
        var delim: Character = ";"
        for c in [",", "\t"] as [Character] where occurrences(c) > occurrences(delim) { delim = c }

        // CSV de Octan: todos los campos entre comillas y sin escapar las comillas internas (45")
        if delim == ",", !sample.isEmpty, sample.allSatisfy({ $0.count >= 2 && $0.hasPrefix("\"") && $0.hasSuffix("\"") }) {
            return lines.map { line in String(line.dropFirst().dropLast()).components(separatedBy: "\",\"") }
        }

        // CSV estándar (RFC 4180)
        let d = delim.unicodeScalars.first!
        let quote: Unicode.Scalar = "\"", cr: Unicode.Scalar = "\r", lf: Unicode.Scalar = "\n"
        let s = Array(text.unicodeScalars)
        var rows: [[String]] = [], row: [String] = []
        var field = String.UnicodeScalarView()
        var inQuotes = false
        func endRow() {
            row.append(String(field)); field = String.UnicodeScalarView()
            if row.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) { rows.append(row) }
            row = []
        }
        var i = 0
        while i < s.count {
            let ch = s[i]
            if inQuotes {
                if ch == quote {
                    if i + 1 < s.count, s[i + 1] == quote { field.append(quote); i += 1 } else { inQuotes = false }
                } else {
                    field.append(ch)
                }
            } else if ch == quote, field.isEmpty {
                inQuotes = true
            } else if ch == d {
                row.append(String(field)); field = String.UnicodeScalarView()
            } else if ch == cr || ch == lf {
                if ch == cr, i + 1 < s.count, s[i + 1] == lf { i += 1 }
                endRow()
            } else {
                field.append(ch)
            }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty { endRow() }
        return rows
    }

    // MARK: - Interpretación

    private enum Role: CaseIterable { case code, barcode, name, family, stock, supplier }

    private static let roleNames: [(Role, [String])] = [
        (.code, ["codigo", "producte", "producto", "codi", "codiproducte", "codigoarticulo", "referencia", "ref", "articulocodigo"]),
        (.barcode, ["codbarras", "codigobarras", "codigodebarras", "codialternatiu", "codibarres", "codbarres", "ean", "barcode", "codigoean"]),
        (.name, ["articulo", "descripcio", "descripcion", "nombre", "nombrearticulo", "denominacion"]),
        (.family, ["familia"]),
        (.stock, ["existencias", "existencies", "stock", "stockactual"]),
        (.supplier, ["codproveedor", "codigoproveedor", "codproveidor"]),
    ]

    static func headerKey(_ s: String) -> String {
        let folded = s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        var v = String.UnicodeScalarView()
        v.append(contentsOf: folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
        return String(v).lowercased()
    }

    private struct Draft {
        let code: String
        let name: String
        let family: String
        let stock: String
        var barcodes: [String] = []
        var suppliers: [String] = []
    }

    private static func interpret(_ grid: [[String]]) throws -> [Product] {
        var header = -1
        var cols: [Role: Int] = [:]
        for (r, row) in grid.prefix(80).enumerated() {
            let keys = row.map(headerKey)
            var m: [Role: Int] = [:]
            for (role, names) in roleNames {
                for n in names {
                    if let idx = keys.firstIndex(of: n) { m[role] = idx; break }
                }
            }
            if m[.code] != nil, m[.name] != nil || m[.barcode] != nil { header = r; cols = m; break }
        }
        guard header >= 0 else { throw ReadError.noHeader }

        func get(_ row: [String], _ role: Role) -> String {
            guard let c = cols[role], c < row.count else { return "" }
            return row[c].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let headerCode = get(grid[header], .code)
        let valueRoles = cols.keys.filter { $0 != .code && $0 != .family }
        let hasFamilyColumn = cols[.family] != nil

        var drafts: [Draft] = []
        var index: [String: Int] = [:]
        var currentFamily = ""
        for row in grid.dropFirst(header + 1) {
            var code = get(row, .code)
            let name = get(row, .name)
            let barcode = get(row, .barcode)
            if code == headerCode { continue }                         // cabecera repetida en cada página
            if !code.isEmpty, !hasFamilyColumn, valueRoles.allSatisfy({ get(row, $0).isEmpty }) {
                currentFamily = code                                    // fila de grupo = familia
                continue
            }
            if code.isEmpty, barcode.isEmpty { continue }               // cabeceras de página, totales…
            if code.isEmpty { code = barcode }
            let key = code + "\u{1}" + headerKey(name)
            let idx: Int
            if let existing = index[key] {
                idx = existing
            } else {
                idx = drafts.count
                index[key] = idx
                drafts.append(Draft(code: code, name: name,
                                    family: hasFamilyColumn ? get(row, .family) : currentFamily,
                                    stock: get(row, .stock)))
            }
            if !barcode.isEmpty, !drafts[idx].barcodes.contains(barcode) { drafts[idx].barcodes.append(barcode) }
            let supplier = get(row, .supplier)
            if !supplier.isEmpty, !drafts[idx].suppliers.contains(supplier) { drafts[idx].suppliers.append(supplier) }
        }
        return drafts.enumerated().map { i, d in
            Product(id: i, code: d.code, name: d.name, family: d.family, barcodes: d.barcodes,
                    stock: d.stock.isEmpty ? nil : d.stock, suppliers: d.suppliers)
        }
    }
}
