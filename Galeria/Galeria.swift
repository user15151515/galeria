import Photos
import SwiftUI

struct Elemento: Identifiable {
    let id: String
    let asset: PHAsset
    let peso: Int64
    let partes: [Int64]   // lo que pesa cada archivo: original, editado...
    var esVideo: Bool { asset.mediaType == .video }
}

@MainActor
final class Galeria: ObservableObject {
    enum Estado { case sinPermiso, leyendo, lista }

    @Published var estado = Estado.leyendo
    @Published var hechos = 0
    @Published var total = 0
    @Published var elementos: [Elemento] = []
    @Published var liberado = Int64(UserDefaults.standard.integer(forKey: "liberado"))

    private var ocupada = false

    func leer() async {
        guard !ocupada else { return }
        ocupada = true
        defer { ocupada = false }
        // Con acceso a solo algunas fotos no se puede ordenar de verdad.
        guard await PHPhotoLibrary.requestAuthorization(for: .readWrite) == .authorized else { estado = .sinPermiso; return }
        if elementos.isEmpty { estado = .leyendo }
        hechos = 0
        elementos = await Task.detached(priority: .userInitiated) { [weak self] in
            Self.medir { h, t in Task { @MainActor in self?.hechos = h; self?.total = t } }
        }.value
        estado = .lista
    }

    private nonisolated static let ruta = URL.cachesDirectory.appending(path: "pesos.json")

    // Medir es lento: solo se mide lo nuevo o lo que ha cambiado.
    private nonisolated static func medir(_ avance: @escaping (Int, Int) -> Void) -> [Elemento] {
        let antes = (try? JSONDecoder().decode([String: [Int64]].self, from: Data(contentsOf: ruta))) ?? [:]
        var ahora: [String: [Int64]] = [:]
        var l: [Elemento] = []
        let todo = PHAsset.fetchAssets(with: nil)
        todo.enumerateObjects { a, i, _ in
            autoreleasepool {
                guard a.mediaType == .image || a.mediaType == .video else { return }
                let clave = a.localIdentifier + "|" + String(Int(a.modificationDate?.timeIntervalSince1970 ?? 0))
                let partes = antes[clave] ?? PHAssetResource.assetResources(for: a).map { ($0.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0 }
                ahora[clave] = partes
                l.append(Elemento(id: a.localIdentifier, asset: a, peso: partes.reduce(0, +), partes: partes))
            }
            if i % 200 == 0 { avance(i, todo.count) }
        }
        try? JSONEncoder().encode(ahora).write(to: ruta)
        return l.sorted { $0.peso > $1.peso }
    }

    // El iPhone siempre pide confirmar. Devuelve nil si se cancela.
    func borrar(_ ids: Set<String>) async -> Int64? {
        let l = elementos.filter { ids.contains($0.id) }
        do {
            try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.deleteAssets(l.map(\.asset) as NSArray) }
        } catch { return nil }
        let n = l.reduce(0) { $0 + $1.peso }
        elementos.removeAll { ids.contains($0.id) }
        liberado += n
        UserDefaults.standard.set(Int(liberado), forKey: "liberado")
        return n
    }

    func ponerACero() {
        liberado = 0
        UserDefaults.standard.set(0, forKey: "liberado")
    }
}
