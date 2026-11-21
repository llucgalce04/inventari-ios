import Combine
import Foundation

struct CountEntry: Codable, Identifiable, Equatable {
    var code: String          // código de artículo (Octan)
    var name: String
    var qty: Int
    var updated: Date         // fecha/hora de la última vez que se tocó (va al TXT)
    var inCatalog: Bool
    var id: String { code }
}

struct Inventory: Codable, Identifiable, Equatable {
    var id = UUID()
    var created = Date()
    var entries: [CountEntry] = []

    var units: Int { entries.reduce(0) { $0 + $1.qty } }
}

/// El recuento en curso y los anteriores. Se guarda en disco tras cada cambio (no se pierde nada si se cierra la app).
final class InventoryStore: ObservableObject {
    @Published private(set) var current = Inventory()
    @Published private(set) var archived: [Inventory] = []
    @Published private(set) var canUndo = false

    private struct Snapshot { let code: String; let before: CountEntry?; let index: Int? }
    private var undoStack: [Snapshot] = []

    private struct Saved: Codable { var current: Inventory; var archived: [Inventory] }
    private let file = AppPaths.support.appendingPathComponent("inventarios.json")

    init() {
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            current = saved.current
            archived = saved.archived
        }
    }

    func qty(for code: String) -> Int {
        current.entries.first { $0.code == code }?.qty ?? 0
    }

    /// Suma `qty` al producto (como hacía el programa de PC). Devuelve el total acumulado.
    @discardableResult
    func add(code: String, name: String, qty: Int, inCatalog: Bool) -> Int {
        let now = Date()
        if let i = current.entries.firstIndex(where: { $0.code == code }) {
            push(Snapshot(code: code, before: current.entries[i], index: i))
            current.entries[i].qty += qty
            current.entries[i].updated = now
            if current.entries[i].name.isEmpty { current.entries[i].name = name }
            save()
            return current.entries[i].qty
        }
        push(Snapshot(code: code, before: nil, index: nil))
        current.entries.append(CountEntry(code: code, name: name, qty: qty, updated: now, inCatalog: inCatalog))
        save()
        return qty
    }

    /// Corrige la cantidad. Octan resta las ventas hechas DESPUÉS de la hora de cada línea, así que corregir
    /// un error no cambia la hora del recuento; solo `recounted` (lo he vuelto a contar ahora) la pone a ahora.
    func setQty(code: String, qty: Int, recounted: Bool = false) {
        guard let i = current.entries.firstIndex(where: { $0.code == code }) else { return }
        guard current.entries[i].qty != qty || recounted else { return }
        push(Snapshot(code: code, before: current.entries[i], index: i))
        current.entries[i].qty = qty
        if recounted { current.entries[i].updated = Date() }
        save()
    }

    func remove(code: String) {
        guard let i = current.entries.firstIndex(where: { $0.code == code }) else { return }
        push(Snapshot(code: code, before: current.entries[i], index: i))
        current.entries.remove(at: i)
        save()
    }

    /// Deshace el último cambio (añadir, editar o borrar). Devuelve qué producto se ha restaurado.
    @discardableResult
    func undo() -> String? {
        guard let last = undoStack.popLast() else { return nil }
        if let before = last.before {
            if let i = current.entries.firstIndex(where: { $0.code == last.code }) {
                current.entries[i] = before
            } else {
                current.entries.insert(before, at: min(last.index ?? current.entries.count, current.entries.count))
            }
        } else {
            current.entries.removeAll { $0.code == last.code }
        }
        canUndo = !undoStack.isEmpty
        save()
        return last.before?.name ?? last.code
    }

    /// Archiva el recuento actual (si tiene algo) y empieza uno nuevo.
    func startNew() {
        if !current.entries.isEmpty { archived.insert(current, at: 0) }
        current = Inventory()
        undoStack.removeAll()
        canUndo = false
        save()
    }

    func deleteArchived(_ inventory: Inventory) {
        archived.removeAll { $0.id == inventory.id }
        save()
    }

    private func push(_ s: Snapshot) {
        undoStack.append(s)
        if undoStack.count > 300 { undoStack.removeFirst(undoStack.count - 300) }
        canUndo = true
    }

    private func save() {
        let saved = Saved(current: current, archived: archived)
        if let data = try? JSONEncoder().encode(saved) { try? data.write(to: file, options: .atomic) }
    }
}
