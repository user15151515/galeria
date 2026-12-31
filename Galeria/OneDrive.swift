import SwiftUI
import WebKit

enum Subida { case si, duda, no }

struct Mes: Codable {
    var sig: String
    var archivos: [Archivo]
}
struct Archivo: Codable {
    var n: String
    var s: Int64
}

// Lee la lista del álbum del móvil con la sesión de la propia web de OneDrive.
// La contraseña la pide y la recibe Microsoft: la app no la ve. Solo lee nombres y tamaños.
@MainActor
final class OneDrive: ObservableObject {
    enum Paso: Equatable { case nada, entrando, leyendo(Double), error(String) }

    @Published var paso = Paso.nada
    @Published var fecha = UserDefaults.standard.object(forKey: "listaFecha") as? Date
    @Published private(set) var version = 0

    private var meses: [String: Mes] = [:]
    private var porSegundo: [Int: [(video: Bool, peso: Int64)]] = [:]
    private var otros = Set<Int64>()
    private static let ruta = URL.applicationSupportDirectory.appending(path: "onedrive.json")

    lazy var web: WKWebView = {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .default()
        let w = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 700), configuration: c)
        // Con la web de escritorio la lista se lee igual que desde el ordenador.
        w.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Safari/605.1.15"
        return w
    }()

    init() {
        if let d = try? Data(contentsOf: Self.ruta), let m = try? JSONDecoder().decode([String: Mes].self, from: d) {
            meses = m
            indexar()
        }
    }

    // ---- Comparar ----
    func estado(_ e: Elemento) -> Subida {
        let grandes = e.partes.filter { $0 > 0 }
        if let f = e.asset.creationDate {
            let s = Int(f.timeIntervalSince1970.rounded(.down))
            let l = (s - 1...s + 1).flatMap { porSegundo[$0] ?? [] }.filter { $0.video == e.esVideo }
            if l.contains(where: { a in grandes.contains { abs($0 - a.peso) * 10 <= max($0, a.peso) } }) { return .si }
            if !l.isEmpty { return .duda }
        }
        return grandes.contains { $0 > 5_000_000 && otros.contains($0) } ? .si : .no
    }

    // "20261128_213253000_iOS.MOV": la fecha va en hora universal.
    private static func segundo(_ n: String) -> Int? {
        let c = Array(n.utf8)
        guard c.count > 18, c[8] == 95, n.contains("_iOS") else { return nil }
        func num(_ a: Int, _ b: Int) -> Int32? {
            var v: Int32 = 0
            for x in c[a..<b] { guard x >= 48, x <= 57 else { return nil }; v = v * 10 + Int32(x - 48) }
            return v
        }
        guard let a = num(0, 4), let m = num(4, 6), let d = num(6, 8), let h = num(9, 11), let mi = num(11, 13), let s = num(13, 15) else { return nil }
        var t = tm()
        t.tm_year = a - 1900; t.tm_mon = m - 1; t.tm_mday = d; t.tm_hour = h; t.tm_min = mi; t.tm_sec = s
        return timegm(&t)
    }

    private func indexar() {
        porSegundo = [:]
        otros = []
        for a in meses.values.flatMap(\.archivos) {
            let ext = (a.n as NSString).pathExtension.lowercased()
            if let s = Self.segundo(a.n) { porSegundo[s, default: []].append((["mov", "mp4", "m4v"].contains(ext), a.s)) } else { otros.insert(a.s) }
        }
        version += 1
    }

    // ---- Leer ----
    private static let comun = """
    const st = window._spPageContextInfo?.webServerRelativeUrl?.match(/^\\/personal\\/[^/]+$/)?.[0]
      || performance.getEntriesByType('resource').map(r => r.name.match(/^https:\\/\\/onedrive\\.live\\.com(\\/personal\\/[^/?]+)\\//)?.[1]).find(Boolean) || '';
    const listar = async (p) => {
      let u = `${st}/_api/v2.1/drive/root:${encodeURI(p)}:/children?$top=1000&$select=name,size,folder`, o = [];
      for (let fallos = 0; u;) {
        const r = await fetch(u, { credentials: 'same-origin', headers: { accept: 'application/json' } }).catch(() => null);
        if (!r || r.status === 429 || r.status >= 500) {
          if (++fallos > 6) throw new Error('OneDrive no responde');
          await new Promise(k => setTimeout(k, Math.min(60, Number(r?.headers.get('retry-after')) || 2 ** fallos) * 1000));
          continue;
        }
        if (!r.ok) throw new Error('HTTP ' + r.status);
        const j = await r.json();
        o.push(...j.value);
        u = j['@odata.nextLink'];
      }
      return o;
    };
    const archivos = (l) => l.filter(x => !x.folder).map(x => ({ n: x.name, s: x.size }));

    """

    private func js(_ cuerpo: String, _ datos: [String: Any] = [:]) async throws -> Data {
        let r = try await web.callAsyncJavaScript(Self.comun + cuerpo, arguments: datos, in: nil, contentWorld: .page)
        return Data((r as? String ?? "").utf8)
    }

    // Abre OneDrive y espera a que haya sesión. Se cancela al cerrar la pantalla.
    func actualizar() async {
        paso = .entrando
        web.load(URLRequest(url: URL(string: "https://onedrive.live.com/login")!))
        do {
            while true {
                try await Task.sleep(for: .seconds(1.5))
                guard web.url?.host() == "onedrive.live.com", !web.isLoading else { continue }
                if let d = try? await js("return st"), !d.isEmpty { break }
            }
            paso = .leyendo(0)
            try await leer()
            paso = .nada
        } catch is CancellationError {
            paso = .nada
        } catch {
            paso = Task.isCancelled ? .nada : .error("No se ha podido leer OneDrive. Prueba otra vez.")
        }
    }

    private struct Carpeta: Decodable { let ruta: String; let sig: String; let cuantos: Int }
    private struct Indice: Decodable { let carpetas: [Carpeta]; let sueltos: [String: [Archivo]] }

    private func leer() async throws {
        let i = try JSONDecoder().decode(Indice.self, from: await js("""
        let album = '', anios = null;
        for (const p of ['/Imágenes/Álbum de la cámara', '/Imágenes/Camera Roll', '/Pictures/Camera Roll', '/Imatges/Àlbum de la càmera']) {
          try { anios = await listar(p); album = p; break; } catch (e) { if (!/404/.test(e.message)) throw e; }
        }
        if (!anios) throw new Error('sin álbum');
        const carpetas = [], sueltos = { [album]: archivos(anios) };
        await Promise.all(anios.filter(x => x.folder).map(async (a) => {
          const ruta = `${album}/${a.name}`, h = await listar(ruta);
          sueltos[ruta] = archivos(h);
          for (const m of h) if (m.folder) carpetas.push({ ruta: `${ruta}/${m.name}`, sig: `${m.size}:${m.folder.childCount}`, cuantos: m.folder.childCount });
        }));
        return JSON.stringify({ carpetas, sueltos });
        """))
        // Los meses que no han cambiado no se vuelven a leer.
        var nuevos = i.sueltos.mapValues { Mes(sig: "", archivos: $0) }
        var faltan: [Carpeta] = []
        for c in i.carpetas { if let m = meses[c.ruta], m.sig == c.sig { nuevos[c.ruta] = m } else { faltan.append(c) } }
        let total = max(1, faltan.reduce(0) { $0 + $1.cuantos })
        var hechos = 0
        for k in stride(from: 0, to: faltan.count, by: 4) {
            try Task.checkCancellation()
            let grupo = Array(faltan[k..<min(k + 4, faltan.count)])
            let r = try JSONDecoder().decode([[Archivo]].self, from: await js("return JSON.stringify((await Promise.all(rutas.map(listar))).map(archivos))", ["rutas": grupo.map(\.ruta)]))
            guard r.count == grupo.count else { throw URLError(.cannotParseResponse) }
            for (c, a) in zip(grupo, r) { nuevos[c.ruta] = Mes(sig: c.sig, archivos: a); hechos += c.cuantos }
            paso = .leyendo(Double(hechos) / Double(total))
        }
        meses = nuevos
        indexar()
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(meses).write(to: Self.ruta)
        fecha = Date()
        UserDefaults.standard.set(fecha, forKey: "listaFecha")
    }

    func salir() async {
        let tipos = WKWebsiteDataStore.allWebsiteDataTypes()
        await WKWebsiteDataStore.default().removeData(ofTypes: tipos, modifiedSince: .distantPast)
        try? FileManager.default.removeItem(at: Self.ruta)
        meses = [:]
        fecha = nil
        UserDefaults.standard.removeObject(forKey: "listaFecha")
        indexar()
    }
}

struct Web: UIViewRepresentable {
    let vista: WKWebView
    func makeUIView(context: Context) -> WKWebView { vista }
    func updateUIView(_ v: WKWebView, context: Context) {}
}

struct ConectarOneDrive: View {
    @EnvironmentObject var nube: OneDrive
    @Environment(\.dismiss) private var cerrar

    var body: some View {
        NavigationStack {
            ZStack {
                Web(vista: nube.web).ignoresSafeArea(edges: .bottom)
                switch nube.paso {
                case .leyendo(let p):
                    VStack(spacing: 14) {
                        Text("Leyendo OneDrive").font(.headline)
                        ProgressView(value: p).frame(width: 200)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.systemBackground))
                case .error(let t):
                    Text(t).multilineTextAlignment(.center).padding(30)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(.systemBackground))
                default: EmptyView()
                }
            }
            .navigationTitle("OneDrive")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { cerrar() } } }
        }
        .task {
            await nube.actualizar()
            if nube.paso == .nada { cerrar() }
        }
    }
}
