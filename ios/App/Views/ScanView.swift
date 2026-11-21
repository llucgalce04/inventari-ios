import SwiftUI
import UIKit

struct ScanView: View {
    let isActive: Bool

    @EnvironmentObject private var catalogStore: CatalogStore
    @EnvironmentObject private var inventory: InventoryStore
    @StateObject private var scanner = ScannerController()

    @AppStorage("autoAdd") private var autoAdd = false
    @AppStorage("sound") private var sound = true
    @AppStorage("haptics") private var haptics = true

    @State private var pending: Pending?
    @State private var qtyText = ""
    @State private var manual = ""
    @State private var toast: Toast?
    @State private var flash = false
    @State private var showSearch = false
    @FocusState private var focused: Field?

    private enum Field: Hashable { case qty, manual }

    struct Pending: Equatable {
        var value: String
        var matches: [Product]
        var selected: Product?
    }

    struct Toast: Identifiable, Equatable {
        let id = UUID()
        let text: String
        let undoable: Bool
    }

    /// Recuadro de lectura: 86 % del ancho y 38 % del alto de la vista de cámara.
    private let roi = CGSize(width: 0.86, height: 0.38)

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                cameraArea
                    .frame(height: pending == nil ? 300 : 180)
                    .animation(.easeInOut(duration: 0.2), value: pending == nil)
                ScrollView {
                    panel
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle("Escanear")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { showSearch = true } label: { Image(systemName: "magnifyingglass") }
                        .disabled(catalogStore.catalog == nil)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if scanner.hasTorch {
                        Button { scanner.setTorch(!scanner.torchOn) } label: {
                            Image(systemName: scanner.torchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                        }
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    if focused == .qty {
                        Button("Cancelar") { cancelPending() }
                        Spacer()
                        Button("Añadir \(currentQty)") { confirm() }.bold()
                    } else {
                        Spacer()
                        Button("Buscar") { submitManual() }.bold()
                    }
                }
            }
            .sheet(isPresented: $showSearch) {
                if let catalog = catalogStore.catalog {
                    ProductSearchView(catalog: catalog) { product in
                        choose(product, scanned: pending?.value ?? product.barcodes.first ?? product.code)
                    }
                }
            }
        }
        .onAppear {
            scanner.onScan = { value in handleScan(value) }
            scanner.setPauseOnAccept(!autoAdd)
            updateRunning()
        }
        .onChange(of: isActive) { _ in updateRunning() }
        .onChange(of: autoAdd) { value in scanner.setPauseOnAccept(!value) }
        .onChange(of: qtyText) { value in
            let digits = String(value.filter { $0.isASCII && $0.isNumber }.prefix(6))
            if digits != value { qtyText = digits }
        }
    }

    // MARK: - Cámara

    private var cameraArea: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                switch scanner.state {
                case .denied:
                    cameraMessage("Sin permiso para la cámara",
                                  "Actívalo en Ajustes › Inventari › Cámara.", showSettings: true)
                case .unavailable:
                    cameraMessage("Cámara no disponible", "Puedes escribir el código abajo.", showSettings: false)
                default:
                    CameraPreview(scanner: scanner, roi: roi)
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(flash ? Color.green : (pending == nil ? Color.white : Color.white.opacity(0.35)), lineWidth: flash ? 5 : 2.5)
                        .frame(width: geo.size.width * roi.width, height: geo.size.height * roi.height)
                    if pending == nil {
                        Rectangle()
                            .fill(Color.red.opacity(0.85))
                            .frame(width: geo.size.width * roi.width - 28, height: 2)
                    }
                    if scanner.state == .idle {
                        ProgressView().tint(.white).scaleEffect(1.3)
                    }
                }
                VStack {
                    Spacer()
                    if let toast { toastView(toast) }
                }
                .padding(10)
            }
        }
        .clipped()
        .task(id: toast?.id) {
            guard toast != nil else { return }
            do {
                try await Task.sleep(nanoseconds: 3_500_000_000)
                toast = nil
            } catch {}
        }
    }

    private func cameraMessage(_ title: String, _ detail: String, showSettings: Bool) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "camera.fill").font(.largeTitle)
            Text(title).font(.headline)
            Text(detail).font(.subheadline).multilineTextAlignment(.center)
            if showSettings, let url = URL(string: UIApplication.openSettingsURLString) {
                Button("Abrir Ajustes") { UIApplication.shared.open(url) }.buttonStyle(.borderedProminent)
            }
        }
        .foregroundStyle(.white)
        .padding()
    }

    private func toastView(_ t: Toast) -> some View {
        HStack(spacing: 12) {
            Text(t.text).font(.subheadline.weight(.medium)).lineLimit(2)
            Spacer(minLength: 0)
            if t.undoable {
                Button("Deshacer") {
                    inventory.undo()
                    toast = nil
                }
                .font(.subheadline.bold())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Panel inferior

    @ViewBuilder private var panel: some View {
        if catalogStore.catalog == nil {
            VStack(alignment: .leading, spacing: 10) {
                if catalogStore.isLoading {
                    HStack { ProgressView(); Text("Cargando catálogo…") }
                } else {
                    Label("No hay catálogo", systemImage: "exclamationmark.triangle.fill").font(.headline).foregroundStyle(.orange)
                    Text("Importa el .xls o .csv del catálogo en la pestaña Ajustes.").foregroundStyle(.secondary)
                }
            }
        } else if let p = pending {
            pendingPanel(p)
        } else {
            idlePanel
        }
    }

    private var idlePanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(autoAdd ? "Modo rápido: cada lectura suma 1 unidad" : "Pon el código de barras dentro del recuadro",
                  systemImage: autoAdd ? "bolt.fill" : "barcode.viewfinder")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            HStack {
                TextField("Código de barras o código", text: $manual)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .focused($focused, equals: .manual)
                    .onSubmit { submitManual() }
                    .textFieldStyle(.roundedBorder)
                Button("Buscar") { submitManual() }
                    .buttonStyle(.bordered)
                    .disabled(manual.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            Toggle(isOn: $autoAdd) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sumar 1 automáticamente")
                    Text("Sin pedir cantidad: útil para contar unidad a unidad.").font(.caption).foregroundStyle(.secondary)
                }
            }

            if let last = inventory.current.entries.max(by: { $0.updated < $1.updated }) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Último contado").font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Text(last.name.isEmpty ? last.code : last.name).lineLimit(1)
                        Spacer()
                        Text("\(last.qty)").font(.headline.monospacedDigit())
                    }
                }
                .padding(12)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    @ViewBuilder private func pendingPanel(_ p: Pending) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let product = p.selected {
                productCard(product, scanned: p.value)
                qtyEditor
                HStack(spacing: 12) {
                    Button("Cancelar", role: .cancel) { cancelPending() }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                    Button { confirm() } label: {
                        Text("Añadir \(currentQty)").bold().frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
            } else if p.matches.count > 1 {
                Label("El código \(p.value) corresponde a \(p.matches.count) productos", systemImage: "questionmark.circle.fill")
                    .font(.headline)
                Text("Elige cuál estás contando:").foregroundStyle(.secondary)
                ForEach(p.matches) { m in
                    Button { choose(m, scanned: p.value) } label: { ProductRow(product: m) }
                        .buttonStyle(.bordered)
                }
                Button("Cancelar", role: .cancel) { cancelPending() }
            } else {
                Label("\(p.value) no está en el catálogo", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundStyle(.orange)
                Text("Búscalo por nombre o cuéntalo con este código tal cual (saldrá así en el TXT).")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button { showSearch = true } label: {
                    Label("Buscar producto por nombre", systemImage: "magnifyingglass").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Button { choose(.unknown(p.value), scanned: p.value) } label: {
                    Label("Contar con el código \(p.value)", systemImage: "number").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button("Cancelar", role: .cancel) { cancelPending() }
            }
        }
    }

    private func productCard(_ product: Product, scanned: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(product.name.isEmpty ? "Código fuera del catálogo" : product.name)
                .font(.title3.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                Label(product.code, systemImage: "number")
                if scanned != product.code { Label(scanned, systemImage: "barcode") }
            }
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(.secondary)
            if !product.family.isEmpty {
                Text(product.family).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            HStack(spacing: 10) {
                stat("Ya contado", "\(inventory.qty(for: product.code))")
                if let s = product.stock { stat("Stock Octan", s) }
            }
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.bold().monospacedDigit())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
    }

    private var qtyEditor: some View {
        HStack(spacing: 12) {
            Button { adjust(-1) } label: {
                Image(systemName: "minus").font(.title2.bold()).frame(width: 52, height: 52)
            }
            .buttonStyle(.bordered)
            TextField("1", text: $qtyText)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .font(.system(size: 36, weight: .bold, design: .rounded))
                .focused($focused, equals: .qty)
                .frame(height: 60)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
            Button { adjust(1) } label: {
                Image(systemName: "plus").font(.title2.bold()).frame(width: 52, height: 52)
            }
            .buttonStyle(.bordered)
        }
    }

    // MARK: - Lógica

    private var currentQty: Int { Int(qtyText) ?? 1 }

    private func adjust(_ delta: Int) {
        qtyText = String(max(0, currentQty + delta))
    }

    /// En segundo plano iOS pausa y reanuda la cámara él solo (más rápido que apagarla y encenderla).
    /// Al cambiar de pestaña se deja encendida 15 s por si se vuelve enseguida.
    private func updateRunning() {
        if isActive {
            scanner.start()
            if pending != nil { scanner.pause() }
        } else {
            scanner.stop(after: 15)
        }
    }

    private func submitManual() {
        let value = manual.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        manual = ""
        focused = nil
        handleScan(value)
    }

    private func handleScan(_ value: String) {
        guard let catalog = catalogStore.catalog else { scanner.resume(); return }
        guard pending == nil else { return }
        let matches = catalog.lookup(value)

        if autoAdd, matches.count == 1 {
            let product = matches[0]
            let total = inventory.add(code: product.code, name: product.name, qty: 1, inCatalog: true)
            Feedback.success(sound: sound, haptics: haptics)
            pulse()
            toast = Toast(text: "+1 · \(product.name) → \(total)", undoable: true)
            return
        }

        if matches.isEmpty {
            Feedback.warning(sound: sound, haptics: haptics)
        } else {
            Feedback.success(sound: sound, haptics: haptics)
            pulse()
        }
        scanner.pause()
        qtyText = ""
        pending = Pending(value: value, matches: matches, selected: matches.count == 1 ? matches[0] : nil)
        if matches.count == 1 { focused = .qty }
    }

    private func choose(_ product: Product, scanned: String) {
        scanner.pause()
        qtyText = ""
        pending = Pending(value: scanned, matches: [product], selected: product)
        focused = .qty
    }

    private func confirm() {
        guard let product = pending?.selected else { return }
        let qty = currentQty
        let total = inventory.add(code: product.code, name: product.name, qty: qty, inCatalog: product.inCatalog)
        let name = product.name.isEmpty ? product.code : product.name
        toast = Toast(text: "+\(qty) · \(name) → \(total)", undoable: true)
        closePending()
    }

    private func cancelPending() {
        closePending()
    }

    private func closePending() {
        pending = nil
        qtyText = ""
        focused = nil
        scanner.resume()
    }

    private func pulse() {
        flash = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { flash = false }
    }
}
