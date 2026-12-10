import SwiftUI

private let orange = Color(cgColor: 0xFF683E.rgb())
private let panel = Color(cgColor: 0x1D1D20.rgb())
private let subtle = Color.white.opacity(0.61)
private let hairline = Color.white.opacity(0.09)
private let layersPanelWidth: CGFloat = 230

private struct IconTool: View {
    let icon: String
    let help: String
    var active = false
    var action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 14,weight:.medium))
                .foregroundStyle(active ? orange : Color.white.opacity(0.84))
                .frame(width:30,height:29)
                .background(.white.opacity(hovering || active ? 0.095 : 0), in:RoundedRectangle(cornerRadius:6))
                .contentShape(Rectangle())
        }
        .onHover { hovering = $0 }.buttonStyle(.plain).help(help).accessibilityLabel(help)
    }
}

struct Editor: View {
    @ObservedObject var studio: Studio
    @State private var pendingFace: (data: Data, name: String)?
    @State private var naming = false
    @State private var name = ""
    var body: some View {
        VStack(spacing:0) {
            header
            hairline.frame(height:1)
            HStack(spacing:0) {
                Layers(studio:studio).frame(width:layersPanelWidth)
                hairline.frame(width:1)
                Stage(studio:studio)
                hairline.frame(width:1)
                Inspector(studio:studio).frame(width:262)
            }
        }
        .background(panel)
        .tint(orange)
        .sheet(isPresented: $studio.showStore, onDismiss: {
            if let pendingFace {
                self.pendingFace = nil
                studio.importXiaomi(pendingFace.data, name: pendingFace.name)
            }
        }) {
            StoreGallery { data, name in
                pendingFace = (data, name)
                studio.showStore = false
            }
        }
        .sheet(isPresented:$studio.showBluetooth) {
            WatchConnectionView(makeFace:{ try Renderer.compile(studio.face) })
        }
        .alert("Nom du cadran",isPresented:$naming) {
            TextField("Nom",text:$name)
            Button("Annuler",role:.cancel) {}
            Button("Renommer") { studio.change { $0.name = String(name.trimmingCharacters(in:.whitespacesAndNewlines).prefix(64)) } }
                .disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
        }
        .alert("Cadran Studio",isPresented:Binding(get:{ studio.error != nil },set:{ if !$0 { studio.error = nil } })) {
            Button("Fermer",role:.cancel) {}
        } message: { Text(studio.error ?? "") }
        .onChange(of:studio.face.aodEnabled) { _, flag in if !flag { studio.ambient = false } }
    }
    private var header: some View {
        HStack(spacing:3) {
            Text("Cadran Studio").font(.system(size:15,weight:.bold)).padding(.leading,80)
            Rectangle().fill(hairline).frame(width:1,height:22).padding(.horizontal,13)
            IconTool(icon:"folder",help:"Ouvrir un projet ou un cadran Xiaomi (⌘O)") { studio.open() }
            IconTool(icon:"square.and.arrow.down",help:"Enregistrer le projet (⌘S)") { studio.save() }
            IconTool(icon:"arrow.uturn.backward",help:"Annuler (⌘Z)") { studio.undo() }.disabled(!studio.canUndo).opacity(studio.canUndo ? 1 : 0.38)
            IconTool(icon:"arrow.uturn.forward",help:"Rétablir (⇧⌘Z)") { studio.redo() }.disabled(!studio.canRedo).opacity(studio.canRedo ? 1 : 0.38)
            Spacer(minLength:12)
            Button { name = studio.face.name; naming = true } label: {
                HStack(spacing:7) {
                    if studio.dirty { Circle().fill(orange).frame(width:6,height:6) }
                    Text(studio.face.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                    Image(systemName:"pencil").foregroundStyle(subtle).font(.system(size:11))
                }
            }.buttonStyle(.plain).help("Renommer le cadran")
            Spacer(minLength:12)
            Menu {
                Button("Cadran Redmi Watch 6 (.face)…") { studio.exportFace() }
                Button("Projet EasyFace (.fprj)…") { studio.exportEasy() }
                Divider()
                Button("Aperçu du cadran (.png)…") { studio.exportPNG(background:false) }
                Button("Fond seul (.png)…") { studio.exportPNG(background:true) }
            } label: {
                HStack(spacing:7) {
                    Image(systemName:"square.and.arrow.up")
                    Text("Exporter")
                    Image(systemName:"chevron.down").font(.caption2)
                }.padding(.horizontal,12).frame(height:32)
                    .background(.white.opacity(0.075),in:RoundedRectangle(cornerRadius:8))
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(.trailing,7)
            Button { studio.showBluetooth = true } label: {
                Label("Envoyer à la montre",systemImage:"applewatch.radiowaves.left.and.right")
                    .font(.system(size:13,weight:.semibold)).foregroundStyle(.black.opacity(0.90))
                    .padding(.horizontal,14).frame(height:33).background(orange,in:RoundedRectangle(cornerRadius:8))
            }.buttonStyle(.plain).help("Connexion Bluetooth et installation (⌘U)")
        }.frame(height:56).padding(.trailing,16).background(panel)
    }
}

private struct Layers: View {
    @ObservedObject var studio: Studio
    @GestureState private var drop: LayerDrop?
    private let rowHeight: CGFloat = 33
    private let rowSpacing: CGFloat = 2
    private let listInset: CGFloat = 8
    private let listSpace = "layer-list"
    private struct LayerDrop {
        let id: UUID
        let inFront: Bool
    }
    private var visibleLayers: [Element] {
        studio.face.layers.reversed().filter { !$0.onlyAmbient || studio.ambient }
    }
    private static let previews = Dictionary(uniqueKeysWithValues: Face.availablePresets.map { ($0, Renderer.preview(.preset($0),date:Renderer.demo)) })
    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack {
                Text("Modèles").font(.system(size:14,weight:.semibold))
                Spacer()
                Button {
                    studio.change { f in
                        f.layers = []
                        f.photo = nil
                        f.depthForeground = nil
                        f.resetFraming()
                        f.decoration = false
                        f.name = "Sans titre"
                        f.base = 0
                        f.aodEnabled = false
                    }
                    studio.previewing = false
                    studio.framing = false
                } label: { Label("Vierge",systemImage:"plus").foregroundStyle(subtle).font(.system(size:12)) }
                    .buttonStyle(.plain).help("Partir d’un cadran vierge")
            }.padding(.horizontal,17).padding(.top,18).padding(.bottom,14)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 3), spacing: 10) {
                ForEach(Face.availablePresets,id:\.self) { style in
                    let current = style == studio.face.style && (studio.face.decoration || ((style == .tagHeuer || style == .speedmaster) && studio.face.photo != nil))
                    Button { studio.apply(style) } label: {
                        VStack(spacing:5) {
                            Image(decorative:Self.previews[style]!,scale:1).resizable().interpolation(.high)
                                .frame(width:56,height:67).clipShape(RoundedRectangle(cornerRadius:13,style:.circular))
                                .padding(3).overlay(RoundedRectangle(cornerRadius:16,style:.circular).stroke(current ? orange : .white.opacity(0.13),lineWidth:current ? 2 : 1))
                            Text(style == .speedmaster ? "Omega" : style.rawValue).font(.system(size:11,weight:current ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.85)
                                .foregroundStyle(current ? orange : Color.white.opacity(0.80))
                        }
                    }.buttonStyle(.plain).help("Appliquer le modèle \(style.rawValue)")
                }
            }.padding(.horizontal,12).padding(.bottom,12)
            Button { studio.showStore = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "square.grid.2x2").foregroundStyle(orange)
                    Text("Store Xiaomi").font(.system(size: 13, weight: .medium))
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(subtle)
                }.padding(.horizontal, 12).frame(height: 32)
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            }.buttonStyle(.plain).padding(.horizontal, 16).padding(.bottom, 14)
                .help("Parcourir les cadrans Xiaomi de la Redmi Watch 6 (⇧⌘K)")
            hairline.frame(height:1)
            HStack {
                Text("Calques").font(.system(size:14,weight:.semibold))
                    .help("Dépose un calque sur la moitié supérieure ou inférieure d’une ligne pour changer l’empilement.")
                Spacer()
                Menu {
                    AddElementMenu(studio:studio)
                    Divider()
                    Button("Image…",systemImage:"photo") { studio.addImage() }
                } label: {
                    HStack(spacing:5) {
                        Image(systemName:"plus").fontWeight(.semibold)
                        Text("Ajouter")
                    }.font(.system(size:12,weight:.medium)).foregroundStyle(orange)
                        .padding(.horizontal,9).frame(height:27)
                        .background(orange.opacity(0.11),in:RoundedRectangle(cornerRadius:6))
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(studio.face.layers.count >= 128)
            }.padding(.horizontal,17).padding(.top,14).padding(.bottom,9)
            ScrollView {
                VStack(spacing:rowSpacing) {
                    ForEach(visibleLayers) { layer in row(layer) }
                }.coordinateSpace(name: listSpace)
                    .padding(.horizontal,listInset).padding(.bottom,8)
            }
            Button {
                studio.startFraming()
            } label: {
                HStack(spacing:9) {
                    Image(systemName:"crop").frame(width:19)
                    Text("Fond du cadran")
                    Spacer()
                    Image(systemName: "slider.horizontal.3")
                }.padding(.horizontal,10).frame(height:34).contentShape(Rectangle())
                    .background(studio.framing ? orange.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
            }.buttonStyle(.plain).foregroundStyle(studio.framing ? orange : subtle)
                .padding(.horizontal, 8).padding(.vertical, 5)
            hairline.frame(height:1)
            HStack(spacing:9) {
                Image(systemName:"applewatch").font(.system(size:21)).foregroundStyle(subtle)
                VStack(alignment:.leading,spacing:2) {
                    Text("Redmi Watch 6").font(.system(size:12,weight:.semibold))
                    Text("432 × 514 px").font(.system(size:11)).foregroundStyle(subtle)
                }
                Spacer()
            }.padding(.horizontal,18).frame(height:59)
        }.background(panel)
    }
    private func row(_ layer: Element) -> some View {
        let selected = layer.id == studio.selection
        let visible = layer.visible && (!studio.ambient || layer.ambient)
        return HStack(spacing:9) {
            Button {
                studio.selection = layer.id
                studio.previewing = false
            } label: {
                HStack(spacing:9) {
                    Image(systemName:layer.symbol).frame(width:19).foregroundStyle(selected ? orange : subtle)
                    Text(layer.title).lineLimit(1).font(.system(size:13)).minimumScaleFactor(0.82)
                    Spacer(minLength:0)
                }.frame(height:rowHeight).contentShape(Rectangle())
            }.buttonStyle(.plain).opacity(visible ? 1 : 0.48)
                .highPriorityGesture(layerDrag(layer.id))
            Button {
                studio.edit(layer.id) {
                    if studio.ambient { $0.visible = true; $0.ambient = !visible }
                    else { $0.visible.toggle() }
                }
            } label: {
                Image(systemName:visible ? "eye" : "eye.slash").font(.system(size:12)).foregroundStyle(subtle)
                    .frame(width:20,height:30).contentShape(Rectangle())
            }.buttonStyle(.plain).help(visible ? "Masquer ce calque" : "Afficher ce calque")
                .disabled(studio.ambient && (layer.kind == .second || layer.asset?.field == .smallSeconds))
        }.padding(.horizontal,10)
            .background(selected ? orange.opacity(0.14) : Color.clear,in:RoundedRectangle(cornerRadius:7))
            .contentShape(Rectangle())
            .overlay(alignment: drop?.inFront == true ? .top : .bottom) {
                if drop?.id == layer.id {
                    Capsule().fill(orange).frame(height: 2)
                        .allowsHitTesting(false)
                }
            }
            .contextMenu {
                Button("Dupliquer") { studio.selection = layer.id; studio.copySelected() }
                Button("Placer au premier plan") { reorder(layer,front:true) }
                Button("Placer à l’arrière-plan") { reorder(layer,front:false) }
                Divider()
                Button("Supprimer",role:.destructive) { studio.change { $0.layers.removeAll { $0.id == layer.id } } }
            }
    }

    private func layerDrag(_ id: UUID) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named(listSpace))
            .updating($drop) { value, drop, _ in drop = layerDrop(at: value.location) }
            .onEnded { value in
                if let target = layerDrop(at: value.location) {
                    studio.moveLayer(id, relativeTo: target.id, inFront: target.inFront)
                }
            }
    }

    private func layerDrop(at point: CGPoint) -> LayerDrop? {
        let layers = visibleLayers
        let rowStride = rowHeight + rowSpacing
        guard point.x >= 0, point.x < layersPanelWidth - 2 * listInset,
              point.y >= 0, point.y < CGFloat(layers.count) * rowStride else { return nil }
        let index = Int(point.y / rowStride)
        return LayerDrop(id: layers[index].id, inFront: point.y - CGFloat(index) * rowStride < rowHeight / 2)
    }

    private func reorder(_ layer: Element, front: Bool) {
        if let edge = front ? studio.face.layers.last : studio.face.layers.first {
            studio.moveLayer(layer.id, relativeTo: edge.id, inFront: front)
        }
    }
}

private struct Stage: View {
    @ObservedObject var studio: Studio
    @State private var dragged: Element?
    @State private var cropStart: BackgroundPlacement?
    @State private var initialZoom: BackgroundFraming?
    @State private var dragging = false
    var body: some View {
        GeometryReader { geo in
            let scale = max(0.25,min((geo.size.width-94)/486,(geo.size.height-155)/566,1.08)) * studio.zoom
            ZStack {
                Color(cgColor:0x151517.rgb())
                Canvas { ctx,size in
                    var dots = Path()
                    for x in stride(from:12.0,through:size.width,by:21) {
                        for y in stride(from:12.0,through:size.height,by:21) {
                            dots.addEllipse(in:CGRect(x:x,y:y,width:1.35,height:1.35))
                        }
                    }
                    ctx.fill(dots,with:.color(.white.opacity(0.105)))
                }.contentShape(Rectangle()).onTapGesture { studio.selection = nil; studio.framing = false }
                ScrollView([.vertical,.horizontal],showsIndicators:false) {
                    watch.scaleEffect(scale)
                        .frame(width:432*scale,height:514*scale)
                        .padding(.horizontal,46*scale).padding(.vertical,35*scale)
                        .frame(minWidth:geo.size.width,minHeight:geo.size.height-126)
                }.padding(.top,61).padding(.bottom,65)
                VStack {
                    HStack(spacing:2) {
                        mode(false,"Cadran","sun.max")
                        mode(true,"Veille","moon")
                    }.padding(3).background(Color(cgColor:0x252528.rgb()),in:RoundedRectangle(cornerRadius:10))
                        .overlay(RoundedRectangle(cornerRadius:10).stroke(hairline))
                    Spacer()
                    if studio.framing {
                        Button { studio.framing = false } label: {
                            Label("Terminer le recadrage", systemImage: "checkmark")
                                .padding(.vertical, 7).padding(.horizontal, 12)
                                .background(orange, in: Capsule())
                        }.buttonStyle(.plain).foregroundStyle(.black)
                    } else if let feedback = studio.feedback {
                        Text(feedback).font(.callout).padding(10).background(.ultraThickMaterial,in:Capsule())
                    }
                    HStack(spacing:5) {
                        IconTool(icon: "minus", help: studio.framing ? "Réduire le fond" : "Réduire le zoom") { changeZoom(-1) }
                        Button("\(Int(((studio.framing ? studio.face.photoScale : studio.zoom) * 100).rounded())) %") {
                            if studio.framing { studio.change { $0.zoomBackground(to: 1) } }
                            else { studio.zoom = 1 }
                        }
                        .buttonStyle(.plain).monospacedDigit().frame(minWidth: 52)
                        .help(studio.framing ? "Ramener le zoom du fond à 100 %" : "Adapter à la fenêtre")
                        IconTool(icon: "plus", help: studio.framing ? "Agrandir le fond" : "Agrandir le cadran") { changeZoom(1) }
                        hairline.frame(width:1,height:18).padding(.horizontal,4)
                        IconTool(icon:"grid",help:"Grille d’alignement (⌘G)",active:studio.grid) { studio.grid.toggle() }
                        hairline.frame(width:1,height:18).padding(.horizontal,4)
                        Button { studio.previewing.toggle() } label: {
                            Label(studio.previewing ? "Modifier" : "Aperçu",systemImage:studio.previewing ? "pencil" : "play.fill")
                                .font(.system(size:12,weight:.medium)).padding(.horizontal,8).frame(height:29)
                        }.buttonStyle(.plain).foregroundStyle(studio.previewing ? orange : .white).help("Heure réelle et données simulées")
                    }.padding(5).background(Color(cgColor:0x252528.rgb()),in:RoundedRectangle(cornerRadius:11))
                        .overlay(RoundedRectangle(cornerRadius:11).stroke(hairline))
                }.padding(.vertical,19)
            }.clipped()
        }
    }
    private func mode(_ value: Bool, _ title: String, _ symbol: String) -> some View {
        Button {
            if value && !studio.face.aodEnabled { studio.change { $0.aodEnabled = true } }
            studio.ambient = value
            studio.selection = nil
        } label: {
            Label(title,systemImage:symbol)
                .font(.system(size:12,weight:.medium)).frame(width:95,height:29)
                .foregroundStyle(studio.ambient == value ? .white : subtle)
                .background(.white.opacity(studio.ambient == value ? 0.13 : 0),in:RoundedRectangle(cornerRadius:7))
        }.buttonStyle(.plain).help(value ? "Affichage permanent (Always-On Display)" : "Affichage normal")
    }
    private var watch: some View {
        ZStack {
            WatchCase()
            dial
                .frame(width:432,height:514)
                .overlay { if !studio.previewing { guides } }
                .clipShape(RoundedRectangle(cornerRadius:101,style:.circular))
        }.frame(width:432,height:514)
            .contentShape(RoundedRectangle(cornerRadius:101,style:.circular))
            .gesture(move,including:studio.previewing ? .none : .all)
            .simultaneousGesture(magnify, including: studio.framing ? .all : .subviews)
            .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                guard !studio.ambient,
                      let layer = studio.face.layers.last(where: { $0.shortcutBounds?.contains(tap.location) == true }),
                      let shortcut = layer.shortcut else { return }
                studio.message("Sur la montre · \(shortcut.title)")
            }, including: studio.previewing ? .all : .none)
            .accessibilityLabel("Aperçu du cadran \(studio.face.name)")
    }
    @ViewBuilder private var dial: some View {
        let face = studio.face
        let base = Renderer.background(face, aod: studio.ambient)
        let scene = studio.ambient ? nil : Renderer.spatialScene(face)
        if studio.previewing, let scene {
            let weather = studio.weatherSample, bluetoothConnected = studio.bluetoothConnected
            PointerDrivenPreview(intervalMS: refreshInterval(scene.layers + scene.backLayers)) { date, viewpoint in
                scene.render(at: date, viewpoint: viewpoint, weather: weather, bluetoothConnected: bluetoothConnected)
            }
        } else if studio.previewing, !studio.ambient, face.hasDepthRelief, let foreground = Renderer.depthSprite(face) {
            let layers = Renderer.sprites(face, includeDepthForeground: false)
            let weather = studio.weatherSample, bluetoothConnected = studio.bluetoothConnected
            PointerDrivenPreview(intervalMS: refreshInterval(layers)) { date, viewpoint in
                Renderer.render(layers, on: base, date: date, weather: weather, bluetoothConnected: bluetoothConnected,
                                depthPreview: (foreground, viewpoint))
            }
        } else {
            let layers = scene.map { $0.layers + $0.backLayers } ?? Renderer.sprites(face, aod: studio.ambient)
            let selected = studio.selected
            let editingSeconds = selected?.kind == .hands || selected?.asset?.field == .secondHand
            let showMovement = editingSeconds && layers.contains { $0.field == .secondHand }
            let editingAnimation = !studio.ambient && (selected?.pulseHeart == true || selected?.asset?.animation != nil)
            let weather = studio.weatherSample, bluetoothConnected = studio.bluetoothConnected
            let bitmapAt: (Date) -> CGImage = { date in
                if let scene { return scene.render(at: date, weather: weather, bluetoothConnected: bluetoothConnected) }
                return Renderer.render(layers, on: base, date: date, weather: weather, bluetoothConnected: bluetoothConnected)
            }
            if studio.previewing || showMovement || editingAnimation {
                let start = Date(timeIntervalSinceReferenceDate: floor(Date.now.timeIntervalSinceReferenceDate))
                TimelineView(.periodic(from: start, by: Double(refreshInterval(layers)) / 1000)) { context in
                    Image(decorative: bitmapAt(context.date), scale: 1).resizable().interpolation(.high)
                }
            } else {
                Image(decorative: bitmapAt(Renderer.demo), scale: 1).resizable().interpolation(.high)
            }
        }
    }

    private func refreshInterval(_ layers: [Sprite]) -> Int {
        layers.map { $0.animation?.frameDelayMS ?? $0.intervalMS }.min() ?? 1000
    }

    private var guides: some View {
        Canvas { ctx,_ in
            if studio.grid {
                var lines = Path()
                for x in stride(from:0,through:432,by:24) {
                    lines.move(to:CGPoint(x:x,y:0)); lines.addLine(to:CGPoint(x:x,y:514))
                }
                for y in stride(from:17,through:514,by:24) {
                    lines.move(to:CGPoint(x:0,y:y)); lines.addLine(to:CGPoint(x:432,y:y))
                }
                ctx.stroke(lines,with:.color(.white.opacity(0.25)),lineWidth:0.7)
            }
            if let e = studio.selected, e.visible && (!studio.ambient || e.ambient) && (studio.ambient || !e.onlyAmbient) {
                let b = e.rect.insetBy(dx:-3,dy:-3)
                ctx.stroke(Path(roundedRect:b,cornerRadius:5),with:.color(orange),lineWidth:1.6)
                for x in [b.minX,b.maxX] { for y in [b.minY,b.maxY] {
                    ctx.fill(Path(ellipseIn:CGRect(x:x-3.5,y:y-3.5,width:7,height:7)),with:.color(.white))
                }}
            }
        }.allowsHitTesting(false)
    }
    private var magnify: some Gesture {
        MagnifyGesture().onChanged { value in
            guard studio.framing else { return }
            if initialZoom == nil {
                initialZoom = studio.face.backgroundFraming
                studio.begin()
            }
            guard let initialZoom else { return }
            let anchor = CGPoint(x: 432 * value.startAnchor.x, y: 514 * value.startAnchor.y)
            studio.change { $0.zoomBackground(to: initialZoom.scale * value.magnification, around: anchor, from: initialZoom) }
        }.onEnded { _ in
            if initialZoom != nil { studio.end() }
            initialZoom = nil
        }
    }

    private func changeZoom(_ direction: Int) {
        if studio.framing {
            let factor = direction > 0 ? 1.15 : 1 / 1.15
            studio.change { $0.zoomBackground(to: $0.photoScale * factor) }
        } else {
            studio.zoom = min(2, max(0.5, studio.zoom + Double(direction) * 0.1))
        }
    }

    private var move: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local).onChanged { value in
            let dx = Int(value.translation.width.rounded())
            let dy = Int(value.translation.height.rounded())
            if studio.framing {
                if cropStart == nil {
                    cropStart = studio.face.placement
                    studio.begin()
                }
                guard var newPosition = cropStart else { return }
                newPosition.move(dx: dx, dy: dy)
                studio.change { $0.placement = newPosition }
                return
            }
            if !dragging {
                dragging = true
                let matches = studio.face.layers.reversed().filter {
                    $0.visible && (!studio.ambient || $0.ambient) && (studio.ambient || !$0.onlyAmbient) && $0.rect.contains(value.startLocation)
                }
                dragged = matches.first(where: { $0.id == studio.selection && $0.kind != .hands })
                    ?? matches.first(where: { $0.kind != .hands && !$0.rect.contains(Renderer.screen) }) ?? matches.first
                studio.selection = dragged?.id
                if dragged != nil { studio.begin() }
            }
            guard let element = dragged else { return }
            let hasOffset = dx != 0 || dy != 0
            guard hasOffset || studio.selected != element else { return }
            studio.edit(element.id) { item in
                item.x = element.x + dx
                item.y = element.y + dy
                if studio.grid && hasOffset {
                    item.x = Int((Double(item.x)/12).rounded())*12
                    item.y = 257 + Int((Double(item.y-257)/12).rounded())*12
                }
            }
        }.onEnded { _ in
            if dragged != nil || cropStart != nil { studio.end() }
            cropStart = nil
            dragged = nil
            dragging = false
        }
    }
}

private struct PointerDrivenPreview: View {
    let intervalMS: Int
    let render: (Date, CGPoint) -> CGImage

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var viewpoint = CGPoint.zero
    @State private var start = Date(timeIntervalSinceReferenceDate: floor(Date.now.timeIntervalSinceReferenceDate))

    var body: some View {
        GeometryReader { geometry in
            TimelineView(.periodic(from: start, by: Double(intervalMS) / 1000)) { context in
                let bitmap = render(context.date, reduceMotion ? .zero : viewpoint)
                Image(decorative: bitmap, scale: 1).resizable().interpolation(.high)
            }
            .onContinuousHover { phase in
                if case .active(let location) = phase, !reduceMotion,
                   geometry.size.width > 0, geometry.size.height > 0 {
                    viewpoint = CGPoint(x: min(1, max(-1, 2 * location.x / geometry.size.width - 1)),
                                        y: min(1, max(-1, 2 * location.y / geometry.size.height - 1)))
                } else {
                    viewpoint = .zero
                }
            }
            .onChange(of: reduceMotion) { _, enabled in
                if enabled { viewpoint = .zero }
            }
        }
    }
}
