import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var catalogStore: CatalogStore
    @AppStorage("autoAdd") private var autoAdd = false
    @AppStorage("sound") private var sound = true
    @AppStorage("haptics") private var haptics = true
    @State private var importing = false

    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(v) (\(b))"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if catalogStore.isLoading {
                        HStack(spacing: 10) { ProgressView(); Text("Leyendo catálogo…") }
                    }
                    LabeledContent("En uso", value: catalogStore.sourceName)
                    if let c = catalogStore.catalog {
                        LabeledContent("Productos", value: "\(c.products.count)")
                        LabeledContent("Códigos de barras", value: "\(c.barcodeCount)")
                        LabeledContent("Familias", value: "\(c.familyCount)")
                    }
                    Button { importing = true } label: {
                        Label("Importar otro catálogo (.xls o .csv)", systemImage: "square.and.arrow.down")
                    }
                    if !catalogStore.usingBundled && CatalogStore.bundledURL != nil {
                        Button(role: .destructive) { catalogStore.restoreBundled() } label: {
                            Label("Volver al catálogo incluido", systemImage: "arrow.counterclockwise")
                        }
                    }
                } header: {
                    Text("Catálogo")
                } footer: {
                    Text("Por defecto se usa el catálogo que va dentro de la app. Si importas otro (el XLS o CSV de Octan tal cual, o uno corregido), se queda guardado y se usa hasta que vuelvas al incluido.")
                }

                Section {
                    Toggle("Sumar 1 automáticamente", isOn: $autoAdd)
                    Toggle("Pitido", isOn: $sound)
                    Toggle("Vibración", isOn: $haptics)
                } header: {
                    Text("Lectura")
                } footer: {
                    Text("Lee con dos motores a la vez (el lector nativo de iOS y Vision) y solo acepta un código cuando coincide varias veces y su dígito de control es correcto. Toca la imagen para enfocar; usa la linterna con poca luz.")
                }

                Section {
                    LabeledContent("Formato", value: "código;cantidad;ddmmaa;hhmmss")
                    LabeledContent("Archivo", value: "inventariDDMMAA.txt")
                } header: {
                    Text("TXT para Octan")
                } footer: {
                    Text("Igual que el programa de PC. Los archivos exportados también quedan en Archivos › En mi iPhone › Inventari › Exportaciones.")
                }

                Section {
                    LabeledContent("Versión", value: version)
                }
            }
            .navigationTitle("Ajustes")
            .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
                if case .success(let url) = result { catalogStore.importFile(url) }
            }
        }
    }
}
