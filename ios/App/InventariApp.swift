import SwiftUI
import UIKit

@main
struct InventariApp: App {
    @StateObject private var catalog = CatalogStore()
    @StateObject private var inventory = InventoryStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(catalog)
                .environmentObject(inventory)
                .tint(.orange)
                .onOpenURL { url in catalog.importFile(url) }      // «Abrir en Inventari» desde Archivos/Mail/WhatsApp
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var catalog: CatalogStore
    @EnvironmentObject private var inventory: InventoryStore
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            ScanView(isActive: tab == 0)
                .tabItem { Label("Escanear", systemImage: "barcode.viewfinder") }
                .tag(0)
            CountListView()
                .tabItem { Label("Recuento", systemImage: "list.number") }
                .badge(inventory.current.entries.count)
                .tag(1)
            SettingsView()
                .tabItem { Label("Ajustes", systemImage: "gearshape") }
                .tag(2)
        }
        .alert("Catálogo", isPresented: Binding(get: { catalog.message != nil },
                                                 set: { if !$0 { catalog.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(catalog.message ?? "")
        }
    }
}

/// Fila de producto reutilizable (búsqueda, elección entre varios).
struct ProductRow: View {
    let product: Product

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(product.name.isEmpty ? "(sin descripción)" : product.name)
                .font(.body.weight(.medium))
                .foregroundStyle(.primary)
            HStack(spacing: 10) {
                Text(product.code)
                if let b = product.barcodes.first(where: { $0 != product.code }) { Text(b) }
                if let s = product.stock { Text("stock \(s)") }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ShareItem: Identifiable {
    let id = UUID()
    let urls: [URL]
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
