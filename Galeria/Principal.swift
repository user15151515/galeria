import AVKit
import Photos
import SwiftUI

struct Principal: View {
    enum Tipo: String, CaseIterable { case todo = "Todo", videos = "Vídeos", fotos = "Fotos" }
    enum Donde: String, CaseIterable { case todo = "Todo", si = "En OneDrive", no = "Sin subir" }

    @EnvironmentObject var galeria: Galeria
    @EnvironmentObject var nube: OneDrive
    @AppStorage("usoOneDrive") private var usoOneDrive = true
    @Environment(\.scenePhase) private var fase

    @State private var tipo = Tipo.todo
    @State private var donde = Donde.todo
    @State private var elegidos = Set<String>()
    @State private var viendo: Elemento?
    @State private var ajustes = false
    @State private var conectar = false
    @State private var preguntar = false
    @State private var borrado: Int64?
    @State private var visibles: [Elemento] = []
    @State private var estados: [String: Subida] = [:]

    private var conNube: Bool { usoOneDrive && nube.fecha != nil }
    private var sinSubir: Int { conNube ? elegidos.filter { estados[$0] != .si }.count : 0 }
    private var pesoElegido: Int64 { galeria.elementos.reduce(0) { elegidos.contains($1.id) ? $0 + $1.peso : $0 } }

    var body: some View {
        VStack(spacing: 0) {
            cabecera
            switch galeria.estado {
            case .sinPermiso: sinPermiso
            case .leyendo: leyendo
            case .lista: cuadricula
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { if !elegidos.isEmpty { barra } }
        .animation(.snappy, value: elegidos.isEmpty)
        .task { await galeria.leer(); comparar() }
        .onChange(of: nube.version) { comparar() }
        .onChange(of: usoOneDrive) { if !usoOneDrive { donde = .todo }; filtrar() }
        .onChange(of: tipo) { filtrar() }
        .onChange(of: donde) { filtrar() }
        .onChange(of: fase) { if fase == .active, galeria.estado != .leyendo { Task { await galeria.leer(); comparar() } } }
        .sheet(isPresented: $ajustes) { Ajustes() }
        .sheet(isPresented: $conectar) { ConectarOneDrive() }
        .fullScreenCover(item: $viendo) { Visor(elemento: $0) }
        .confirmationDialog(sinSubir == 1 ? "1 no está en OneDrive" : "\(sinSubir) no están en OneDrive", isPresented: $preguntar, titleVisibility: .visible) {
            Button("Borrar igualmente", role: .destructive) { borrar() }
            Button("Quitarlos de la selección") { elegidos = elegidos.filter { estados[$0] == .si } }
        } message: { Text("Si los borras, no tendrás copia.") }
        .alert("Has liberado \(peso(borrado ?? 0))", isPresented: Binding(get: { borrado != nil }, set: { if !$0 { borrado = nil } })) {
            Button("Abrir Fotos") { UIApplication.shared.open(URL(string: "photos-redirect://")!) }
            Button("Vale", role: .cancel) {}
        } message: { Text("El espacio se recupera al vaciar Eliminado, en Fotos.") }
    }

    // ---- Partes ----
    private var cabecera: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Has liberado").font(.footnote).foregroundStyle(.secondary)
                    Text(galeria.liberado == 0 ? "0 MB" : peso(galeria.liberado)).font(.system(size: 32, weight: .semibold)).contentTransition(.numericText())
                }
                Spacer()
                Button { ajustes = true } label: { Image(systemName: "gearshape").font(.title3).frame(width: 44, height: 44) }
                    .foregroundStyle(.secondary).accessibilityLabel("Ajustes")
            }
            HStack(spacing: 18) {
                ForEach(Tipo.allCases, id: \.self) { t in
                    Button(t.rawValue) { tipo = t }
                        .fontWeight(tipo == t ? .semibold : .regular)
                        .foregroundStyle(tipo == t ? Color.primary : .secondary)
                }
                Spacer()
                if conNube {
                    Menu {
                        Picker("OneDrive", selection: $donde) { ForEach(Donde.allCases, id: \.self) { Text($0.rawValue) } }
                    } label: {
                        Image(systemName: donde == .todo ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill").frame(width: 44, height: 30, alignment: .trailing)
                    }
                    .accessibilityLabel("Filtrar por OneDrive")
                } else if usoOneDrive {
                    Button("Conectar OneDrive") { conectar = true }.font(.subheadline)
                }
            }
        }
        .padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 12)
    }

    private var cuadricula: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 14) {
                ForEach(visibles) { e in
                    Celda(elemento: e, elegido: elegidos.contains(e.id), subida: conNube ? estados[e.id] ?? .no : nil)
                        .onTapGesture { if elegidos.remove(e.id) == nil { elegidos.insert(e.id) } }
                        .onLongPressGesture(minimumDuration: 0.3) { viendo = e }
                }
            }
            .padding(.horizontal, 14).padding(.bottom, 20)
            if visibles.isEmpty { Text("Nada por aquí").foregroundStyle(.secondary).padding(.top, 80) }
        }
        .sensoryFeedback(.selection, trigger: elegidos)
    }

    private var leyendo: some View {
        VStack(spacing: 14) {
            Text("Pesando tu galería").font(.headline)
            ProgressView(value: Double(galeria.hechos), total: Double(max(galeria.total, galeria.hechos, 1))).frame(width: 200)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var sinPermiso: some View {
        VStack(spacing: 14) {
            Text("Falta el permiso para ver todas tus fotos").font(.headline).multilineTextAlignment(.center)
            Button("Abrir Ajustes") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
        }
        .padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var barra: some View {
        HStack(spacing: 16) {
            Button { elegidos = [] } label: { Image(systemName: "xmark").frame(width: 32, height: 44) }
                .foregroundStyle(.secondary).accessibilityLabel("Quitar la selección")
            VStack(alignment: .leading, spacing: 1) {
                Text("\(elegidos.count) · \(peso(pesoElegido))").fontWeight(.semibold).monospacedDigit()
                if sinSubir > 0 { Text("\(sinSubir) sin subir").font(.caption).foregroundStyle(.orange) }
            }
            Spacer()
            Button { if sinSubir > 0 { preguntar = true } else { borrar() } } label: {
                Text("Borrar").fontWeight(.semibold).padding(.horizontal, 22).frame(height: 44).background(Color.azul, in: .capsule).foregroundStyle(.white)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.bar)
        .transition(.move(edge: .bottom))
    }

    // ---- Acciones ----
    private func comparar() {
        estados = Dictionary(uniqueKeysWithValues: galeria.elementos.map { ($0.id, nube.estado($0)) })
        elegidos.formIntersection(estados.keys)
        filtrar()
    }

    private func filtrar() {
        visibles = galeria.elementos.filter { e in
            (tipo == .todo || (tipo == .videos) == e.esVideo) && (!conNube || donde == .todo || (donde == .si) == (estados[e.id] == .si))
        }
    }

    private func borrar() {
        let ids = elegidos
        Task {
            guard let n = await galeria.borrar(ids) else { return }
            elegidos = []
            filtrar()
            borrado = n
        }
    }
}

struct Celda: View {
    let elemento: Elemento
    let elegido: Bool
    let subida: Subida?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Color(.secondarySystemBackground)
                .aspectRatio(1, contentMode: .fit)
                .overlay { Miniatura(asset: elemento.asset) }
                .overlay(alignment: .bottomLeading) {
                    if elemento.esVideo {
                        Text(duracion(elemento.asset.duration)).font(.caption2.weight(.semibold)).monospacedDigit().foregroundStyle(.white)
                            .padding(.horizontal, 5).padding(.vertical, 2).background(.black.opacity(0.55), in: .capsule).padding(5)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if elegido { Image(systemName: "checkmark.circle.fill").font(.title3).symbolRenderingMode(.palette).foregroundStyle(.white, Color.azul).padding(5) }
                }
                .clipShape(.rect(cornerRadius: 10))
                .overlay { if elegido { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.azul, lineWidth: 3) } }
            Text(peso(elemento.peso)).font(.subheadline.weight(.semibold)).monospacedDigit().padding(.top, 4)
            switch subida {
            case .si: Text("En OneDrive").font(.caption2).foregroundStyle(.secondary)
            case .duda: Text("Sin confirmar").font(.caption2).foregroundStyle(.orange)
            case .no: Text("Sin subir").font(.caption2).foregroundStyle(.orange)
            case nil: EmptyView()
            }
        }
        .lineLimit(1)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(elegido ? [.isButton, .isSelected] : .isButton)
    }
}

struct Miniatura: View {
    let asset: PHAsset
    @State private var imagen: UIImage?

    var body: some View {
        ZStack { if let imagen { Image(uiImage: imagen).resizable().scaledToFill() } }
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .clipped()
            .task(id: asset.localIdentifier) {
                let o = PHImageRequestOptions()
                o.deliveryMode = .opportunistic
                o.resizeMode = .fast
                o.isNetworkAccessAllowed = true
                PHCachingImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 360, height: 360), contentMode: .aspectFill, options: o) { i, _ in
                    if let i { DispatchQueue.main.async { imagen = i } }
                }
            }
    }
}

struct Visor: View {
    let elemento: Elemento
    @Environment(\.dismiss) private var cerrar
    @State private var imagen: UIImage?
    @State private var video: AVPlayer?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let video { VideoPlayer(player: video) } else if let imagen { Image(uiImage: imagen).resizable().scaledToFit() } else { ProgressView().tint(.white) }
        }
        .overlay(alignment: .topLeading) {
            Button { cerrar() } label: { Image(systemName: "xmark").font(.headline).foregroundStyle(.white).frame(width: 44, height: 44).background(.black.opacity(0.5), in: .circle) }
                .padding(.horizontal, 14).accessibilityLabel("Cerrar")
        }
        .overlay(alignment: .top) {
            VStack(spacing: 0) {
                Text(peso(elemento.peso)).font(.headline)
                if let f = elemento.asset.creationDate { Text(f.formatted(date: .abbreviated, time: .omitted)).font(.caption) }
            }
            .foregroundStyle(.white).padding(.top, 4)
        }
        .onAppear(perform: cargar)
        .onDisappear { video?.pause() }
    }

    private func cargar() {
        if elemento.esVideo {
            let o = PHVideoRequestOptions()
            o.isNetworkAccessAllowed = true
            PHImageManager.default().requestPlayerItem(forVideo: elemento.asset, options: o) { i, _ in
                DispatchQueue.main.async { if let i { video = AVPlayer(playerItem: i); video?.play() } }
            }
        } else {
            let o = PHImageRequestOptions()
            o.isNetworkAccessAllowed = true
            PHImageManager.default().requestImage(for: elemento.asset, targetSize: CGSize(width: 1500, height: 2600), contentMode: .aspectFit, options: o) { i, _ in
                DispatchQueue.main.async { if let i { imagen = i } }
            }
        }
    }
}

struct Ajustes: View {
    @EnvironmentObject var galeria: Galeria
    @EnvironmentObject var nube: OneDrive
    @AppStorage("usoOneDrive") private var usoOneDrive = true
    @Environment(\.dismiss) private var cerrar
    @State private var conectar = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("Uso OneDrive", isOn: $usoOneDrive).tint(.azul)
                    if usoOneDrive {
                        Button { conectar = true } label: {
                            HStack {
                                Text(nube.fecha == nil ? "Conectar" : "Actualizar lista")
                                Spacer()
                                if let f = nube.fecha { Text(f.formatted(.relative(presentation: .named))).foregroundStyle(.secondary) }
                            }
                        }
                        if nube.fecha != nil { Button("Cerrar sesión", role: .destructive) { Task { await nube.salir() } } }
                    }
                }
                Section { Button("Poner a cero lo liberado") { galeria.ponerACero() }.disabled(galeria.liberado == 0) }
            }
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { cerrar() } } }
            .sheet(isPresented: $conectar) { ConectarOneDrive() }
        }
    }
}
