import SwiftUI

struct CountListView: View {
    @EnvironmentObject private var inventory: InventoryStore

    @State private var filter = ""
    @State private var editing: CountEntry?
    @State private var share: ShareItem?
    @State private var confirmNew = false
    @State private var errorText: String?

    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    private static let timeFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd/MM HH:mm"
        return f
    }()

    private var filtered: [CountEntry] {
        let entries = Array(inventory.current.entries.reversed())        // lo último arriba
        let q = Catalog.fold(filter.trimmingCharacters(in: .whitespaces))
        guard !q.isEmpty else { return entries }
        return entries.filter { Catalog.fold("\($0.name) \($0.code)").contains(q) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        summary("Productos", "\(inventory.current.entries.count)")
                        summary("Unidades", "\(inventory.current.units)")
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                } footer: {
                    Text("Empezado el \(Self.dateFormat.string(from: inventory.current.created)). Toca un producto para cambiar la cantidad; desliza para borrarlo.")
                }

                Section("Contado") {
                    if inventory.current.entries.isEmpty {
                        Text("Aún no has contado nada. Ve a Escanear.").foregroundStyle(.secondary)
                    }
                    ForEach(filtered) { entry in
                        Button { editing = entry } label: { row(entry) }
                    }
                    .onDelete { offsets in
                        let codes = offsets.map { filtered[$0].code }
                        codes.forEach { inventory.remove(code: $0) }
                    }
                }

                if !inventory.archived.isEmpty {
                    Section("Inventarios anteriores") {
                        ForEach(inventory.archived) { old in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(Self.dateFormat.string(from: old.created))
                                    Text("\(old.entries.count) productos · \(old.units) unidades")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Menu {
                                    Button("Exportar TXT") { export(old, txt: true, pdf: false) }
                                    Button("Exportar PDF") { export(old, txt: false, pdf: true) }
                                    Button("Borrar", role: .destructive) { inventory.deleteArchived(old) }
                                } label: {
                                    Image(systemName: "ellipsis.circle").font(.title3)
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $filter, prompt: "Filtrar")
            .navigationTitle("Recuento")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { inventory.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                        .disabled(!inventory.canUndo)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button { export(inventory.current, txt: true, pdf: false) } label: {
                            Label("TXT para Octan", systemImage: "doc.plaintext")
                        }
                        Button { export(inventory.current, txt: false, pdf: true) } label: {
                            Label("Informe PDF", systemImage: "doc.richtext")
                        }
                        Button { export(inventory.current, txt: true, pdf: true) } label: {
                            Label("TXT + PDF", systemImage: "doc.on.doc")
                        }
                        Divider()
                        Button(role: .destructive) { confirmNew = true } label: {
                            Label("Empezar inventario nuevo", systemImage: "plus.circle")
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .disabled(inventory.current.entries.isEmpty)
                }
            }
            .confirmationDialog("¿Empezar un inventario nuevo?", isPresented: $confirmNew, titleVisibility: .visible) {
                Button("Empezar nuevo (el actual se guarda en «anteriores»)", role: .destructive) { inventory.startNew() }
            } message: {
                Text("Exporta antes el TXT si todavía no lo has hecho.")
            }
            .sheet(item: $editing) { entry in
                EditCountView(entry: entry)
                    .presentationDetents([.medium])
            }
            .sheet(item: $share) { item in
                ShareSheet(items: item.urls)
            }
            .alert("No se pudo exportar", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorText ?? "")
            }
        }
    }

    private func summary(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2.bold().monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ entry: CountEntry) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name.isEmpty ? "Código fuera del catálogo" : entry.name)
                    .foregroundStyle(entry.inCatalog ? .primary : Color.orange)
                    .lineLimit(2)
                Text("\(entry.code) · \(Self.timeFormat.string(from: entry.updated))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text("\(entry.qty)")
                .font(.title3.bold().monospacedDigit())
                .foregroundStyle(.primary)
        }
    }

    private func export(_ inv: Inventory, txt: Bool, pdf: Bool) {
        do {
            var urls: [URL] = []
            if txt { urls.append(try Exporter.writeTXT(inv)) }
            if pdf { urls.append(try Exporter.writePDF(inv)) }
            share = ShareItem(urls: urls)
        } catch {
            errorText = error.localizedDescription
        }
    }
}

struct EditCountView: View {
    let entry: CountEntry
    @EnvironmentObject private var inventory: InventoryStore
    @Environment(\.dismiss) private var dismiss
    @State private var qtyText = ""
    @State private var recounted = false
    @FocusState private var focused: Bool

    private static let timeFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd/MM HH:mm:ss"
        return f
    }()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(entry.name.isEmpty ? entry.code : entry.name).font(.headline)
                    Text("Código \(entry.code)").foregroundStyle(.secondary)
                }
                Section("Cantidad total") {
                    HStack {
                        Button { step(-1) } label: { Image(systemName: "minus.circle.fill").font(.title) }
                            .buttonStyle(.borderless)
                        TextField("0", text: $qtyText)
                            .keyboardType(.numbersAndPunctuation)
                            .multilineTextAlignment(.center)
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                            .focused($focused)
                        Button { step(1) } label: { Image(systemName: "plus.circle.fill").font(.title) }
                            .buttonStyle(.borderless)
                    }
                }
                Section {
                    LabeledContent("Hora del recuento", value: Self.timeFormat.string(from: entry.updated))
                    Toggle("Lo he vuelto a contar ahora", isOn: $recounted)
                } footer: {
                    Text(recounted
                         ? "Se guardará con la hora de ahora: Octan restará solo las ventas a partir de este momento."
                         : "Corregir un error no cambia la hora: Octan resta las ventas hechas después de esa hora.")
                }
                Section {
                    Button("Quitar del recuento", role: .destructive) {
                        inventory.remove(code: entry.code)
                        dismiss()
                    }
                }
            }
            .navigationTitle("Editar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar") {
                        if let q = Int(qtyText.trimmingCharacters(in: .whitespaces)) {
                            inventory.setQty(code: entry.code, qty: q, recounted: recounted)
                        }
                        dismiss()
                    }
                    .disabled(Int(qtyText.trimmingCharacters(in: .whitespaces)) == nil)
                }
            }
            .onAppear { qtyText = String(inventory.qty(for: entry.code)) }
        }
    }

    private func step(_ delta: Int) {
        qtyText = String((Int(qtyText.trimmingCharacters(in: .whitespaces)) ?? 0) + delta)
    }
}
