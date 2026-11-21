import SwiftUI

/// Buscar un producto por nombre, código o código de barras (para códigos ilegibles o que no están).
struct ProductSearchView: View {
    let catalog: Catalog
    let onPick: (Product) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        NavigationStack {
            List {
                if text.trimmingCharacters(in: .whitespaces).isEmpty {
                    Text("Escribe parte del nombre (p. ej. «donuts xoco»), el código o el código de barras.")
                        .foregroundStyle(.secondary)
                } else {
                    let results = catalog.search(text)
                    if results.isEmpty {
                        Text("Sin resultados").foregroundStyle(.secondary)
                    }
                    ForEach(results) { product in
                        Button {
                            onPick(product)
                            dismiss()
                        } label: {
                            ProductRow(product: product)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Nombre o código")
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .navigationTitle("Buscar producto")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } }
            }
        }
    }
}
