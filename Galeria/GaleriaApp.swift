import SwiftUI

@main
struct GaleriaApp: App {
    @StateObject private var galeria = Galeria()
    @StateObject private var nube = OneDrive()

    var body: some Scene {
        WindowGroup {
            Principal()
                .environmentObject(galeria)
                .environmentObject(nube)
                .tint(.azul)
        }
    }
}

extension Color {
    static let azul = Color(red: 0x2F / 255, green: 0x4B / 255, blue: 0xDE / 255)
}

func peso(_ bytes: Int64) -> String {
    let f = ByteCountFormatter()
    f.countStyle = .file
    f.allowedUnits = bytes >= 1_000_000 ? [.useMB, .useGB] : [.useKB]
    return f.string(fromByteCount: bytes)
}

func duracion(_ s: TimeInterval) -> String {
    let t = Int(s.rounded())
    return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
}
