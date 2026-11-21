import Combine
import Foundation

enum AppPaths {
    static var support: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Carpeta visible en la app Archivos → En mi iPhone → Inventari → Exportaciones
    static var exports: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = docs.appendingPathComponent("Exportaciones", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

/// Decide qué catálogo se usa: el importado (si lo hay) o el que va dentro de la app (catalogo.xls).
final class CatalogStore: ObservableObject {
    @Published private(set) var catalog: Catalog?
    @Published private(set) var isLoading = false
    @Published private(set) var sourceName = "Sin catálogo"
    @Published private(set) var usingBundled = true
    @Published var message: String?

    static let bundledURL = Bundle.main.url(forResource: "catalogo", withExtension: "xls")
        ?? Bundle.main.url(forResource: "catalogo", withExtension: "csv")

    private let importedFile = AppPaths.support.appendingPathComponent("catalogo-importado.bin")
    private let importedNameKey = "importedCatalogName"

    init() { reload() }

    func reload() {
        if FileManager.default.fileExists(atPath: importedFile.path) {
            let name = UserDefaults.standard.string(forKey: importedNameKey) ?? "Catálogo importado"
            load(url: importedFile, name: name, bundled: false)
        } else if let url = Self.bundledURL {
            load(url: url, name: "Incluido en la app", bundled: true)
        } else {
            catalog = nil
            sourceName = "Sin catálogo"
            usingBundled = true
        }
    }

    private func load(url: URL, name: String, bundled: Bool) {
        isLoading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try CatalogReader.read(data: try Data(contentsOf: url)) }
            DispatchQueue.main.async {
                self.isLoading = false
                switch result {
                case .success(let products):
                    self.catalog = Catalog(products: products)
                    self.sourceName = name
                    self.usingBundled = bundled
                case .failure(let error):
                    self.message = "No se pudo leer el catálogo (\(name)): \(error.localizedDescription)"
                    if !bundled {                       // si el importado falla, vuelve al incluido
                        try? FileManager.default.removeItem(at: self.importedFile)
                        if let b = Self.bundledURL { self.load(url: b, name: "Incluido en la app", bundled: true) }
                    }
                }
            }
        }
    }

    /// Importa un .xls/.csv elegido en Archivos o recibido con «Abrir en Inventari». Solo lo guarda si se lee bien.
    func importFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        let data = try? Data(contentsOf: url)
        if scoped { url.stopAccessingSecurityScopedResource() }
        let name = url.lastPathComponent
        guard let data else { message = "No se pudo abrir \(name)."; return }
        isLoading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try CatalogReader.read(data: data) }
            DispatchQueue.main.async {
                self.isLoading = false
                switch result {
                case .success(let products):
                    do {
                        try data.write(to: self.importedFile, options: .atomic)
                        UserDefaults.standard.set(name, forKey: self.importedNameKey)
                    } catch {
                        self.message = "Se ha leído, pero no se pudo guardar: \(error.localizedDescription)"
                    }
                    let catalog = Catalog(products: products)
                    self.catalog = catalog
                    self.sourceName = name
                    self.usingBundled = false
                    self.message = "Catálogo importado: \(products.count) productos, \(catalog.barcodeCount) códigos de barras."
                case .failure(let error):
                    self.message = "\(name): \(error.localizedDescription)"
                }
            }
        }
    }

    func restoreBundled() {
        try? FileManager.default.removeItem(at: importedFile)
        UserDefaults.standard.removeObject(forKey: importedNameKey)
        reload()
    }
}
