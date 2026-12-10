import AppKit
import UniformTypeIdentifiers

struct ImportedAsset: Codable, Equatable {
    var field: Field
    var width: Int
    var height: Int
    let pngs: [Data]
    let pivot: CGPoint?
    var needleSweep: NeedleSweep? = nil
    var progress: WatchExport.Progress? = nil
    var animation: WatchExport.Animation? = nil

    var columns: Int { progress == nil ? field.columns(forFrameCount: pngs.count) : 1 }
}

extension Element {
    var validAsset: Bool {
        guard let a = asset else {
            if kind == .custom { return source.map { Field.extras.contains($0) } ?? false }
            return kind != .bitmap && source == nil
        }
        let columns = a.columns
        guard kind == .bitmap, (1...432).contains(a.width), (1...514).contains(a.height),
              a.width % columns == 0,
              a.field.isHand == (a.pivot != nil),
              a.needleSweep.map({ a.field.isGaugeHand && $0.valid }) != false else { return false }
        if let animation = a.animation {
            guard a.field == .image, a.progress == nil, animation.valid(frameCount: a.pngs.count) else { return false }
        } else if let progress = a.progress {
            guard a.pngs.count == 2, a.field.supportsProgress,
                  progress.valid(width: a.width, height: a.height) else { return false }
        } else if !a.field.accepts(frameCount: a.pngs.count) { return false }
        if let p = a.pivot, !(0..<Double(a.width)).contains(p.x) || !(0..<Double(a.height)).contains(p.y) { return false }
        return a.pngs.allSatisfy {
            guard let source = CGImageSourceCreateWithData($0 as CFData, nil),
                  let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString:Any],
                  info[kCGImagePropertyPixelWidth] as? Int == a.width/columns,
                  info[kCGImagePropertyPixelHeight] as? Int == a.height else { return false }
            return CGImageSourceCreateImageAtIndex(source, 0, nil) != nil
        }
    }

    init(sprite: Sprite, ambient: Bool) {
        let columns = sprite.progress == nil ? sprite.field.columns(forFrameCount: sprite.images.count) : 1
        let w = sprite.images[0].width * columns, h = sprite.images[0].height
        self.init(.bitmap, sprite.x + w/2, sprite.y + h/2, h, 0xffffff)
        asset = ImportedAsset(field: sprite.field, width: w, height: h,
                              pngs: sprite.images.map(Renderer.png), pivot: sprite.pivot,
                              needleSweep: sprite.needleSweep, progress: sprite.progress, animation: sprite.animation)
        if let shortcut = sprite.shortcut, !ambient {
            self.shortcut = shortcut
            shortcutRegionOnly = true
        }
        if sprite.field == .secondHand {
            secondIntervalMS = sprite.intervalMS
            if ambient { ambientSecondHand = .ticking }
        }
        self.onlyAmbient = ambient
        self.ambient = ambient
        constrain()
    }
}

extension Studio {
    func importEasy(_ url: URL) {
        do { try importProject(EasyImport.read(url)) }
        catch { self.error = "Import EasyFace impossible. \(error.localizedDescription)" }
    }

    func importProject(_ input: EasyImport.Result, name: String? = nil) throws {
        var f = Face.preset(.sprint)
        f.name = String((name ?? input.name).prefix(64))
        f.decoration = false
        f.base = 0
        f.darkness = 0
        f.photo = input.background.map(Renderer.png)
        f.aodBrightness = 1
        f.aodEnabled = input.aod?.isEmpty == false
        f.layers = input.layers.map { Element(sprite: $0, ambient: false) }
        f.layers += (input.aod ?? []).map { Element(sprite: $0, ambient: true) }
        guard f.layers.count <= 128, f.layers.allSatisfy(\.validAsset) else { throw CocoaError(.fileReadCorruptFile) }
        replace(f, url: nil)
        if face.id == f.id {
            if !input.warnings.isEmpty {
                error = "Import partiel. " + input.warnings.prefix(8).joined(separator:"\n")
            } else {
                message("\(f.layers.count) calques importés")
            }
        }
    }

    func importXiaomi(_ url: URL) {
        do {
            if ["mwz", "zip"].contains(url.pathExtension.lowercased()) {
                let data = try XiaomiPackage.resource(at: url)
                importXiaomi(data, name: url.deletingPathExtension().lastPathComponent)
            } else {
                do { try importProject(FaceImport.read(url)) }
                catch {
                    guard let image = try? FaceImport.preview(url) else { throw error }
                    offerBackground(image, name: url.deletingPathExtension().lastPathComponent, cause: error)
                }
            }
        } catch { self.error = "Import Xiaomi impossible. \(error.localizedDescription)" }
    }

    func importXiaomi(_ data: Data, name: String) {
        do { try importProject(FaceImport.read(data), name: name) }
        catch {
            if let image = try? FaceImport.preview(data) { offerBackground(image, name: name, cause: error) }
            else { self.error = "Import Xiaomi impossible. \(error.localizedDescription)" }
        }
    }

    private func offerBackground(_ image: CGImage, name: String, cause: Error) {
        let alert = NSAlert()
        alert.messageText = "Utiliser l’aperçu comme fond ?"
        alert.informativeText = "\(cause.localizedDescription)\nL’aperçu est une image fixe. Les chiffres et les aiguilles qui y figurent resteront immobiles."
        alert.addButton(withTitle: "Utiliser comme fond")
        alert.addButton(withTitle: "Annuler")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        var copy = Face.preset(.sprint)
        copy.name = String(name.prefix(64))
        copy.photo = Renderer.png(image)
        copy.darkness = 0
        copy.decoration = false
        copy.layers = []
        copy.aodEnabled = false
        replace(copy, url: nil)
        if face.id == copy.id { startFraming() }
    }

    func addImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard let img = Renderer.photoImage(try Data(contentsOf: url)) else { throw CocoaError(.fileReadCorruptFile) }
            let scale = min(1, 432 / CGFloat(img.width), 514 / CGFloat(img.height))
            let w = max(1, Int(CGFloat(img.width)*scale)), h = max(1, Int(CGFloat(img.height)*scale))
            let icon = Renderer.image(w,h) { c in Renderer.draw(img,at:CGRect(x:0,y:0,width:w,height:h),in:c) }
            let sprite = Sprite(field:.image,x:216-w/2,y:257-h/2, images:[icon])
            var item = Element(sprite:sprite,ambient:ambient)
            if max(w, h) > 200 { item.assetScale = 200 / Double(max(w, h)) }
            change { $0.layers.append(item) }
            selection = item.id
        } catch { self.error = error.localizedDescription }
    }

    func replaceLayerImage(_ id: UUID) {
        guard face.layers.contains(where: { $0.id == id && $0.isStaticImage }) else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.prompt = "Remplacer"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard let image = Renderer.photoImage(try Data(contentsOf: url)) else { throw CocoaError(.fileReadCorruptFile) }
            if replaceLayerImage(id, with: image) { message("Image remplacée") }
        } catch { self.error = "Impossible de lire cette image. \(error.localizedDescription)" }
    }

    @discardableResult
    func replaceLayerImage(_ id: UUID, with image: CGImage) -> Bool {
        guard let asset = face.layers.first(where: { $0.id == id && $0.isStaticImage })?.asset else { return false }
        let replacement: CGImage
        if image.width == asset.width && image.height == asset.height {
            replacement = image
        } else {
            let width = CGFloat(asset.width), height = CGFloat(asset.height)
            let scale = min(width / CGFloat(image.width), height / CGFloat(image.height))
            let w = CGFloat(image.width) * scale, h = CGFloat(image.height) * scale
            replacement = Renderer.image(asset.width, asset.height) { context in
                context.interpolationQuality = .high
                Renderer.draw(image, at: CGRect(x: (width - w) / 2, y: (height - h) / 2, width: w, height: h), in: context)
            }
        }
        let updated = ImportedAsset(field: .image, width: asset.width, height: asset.height,
                                    pngs: [Renderer.png(replacement)], pivot: nil)
        edit(id) { $0.asset = updated }
        return true
    }

    func exportFace() {
        guard let url = destination("face") else { return }
        do {
            try Renderer.compile(face).write(to: url,options:.atomic)
            message("Cadran exporté")
        } catch { self.error = error.localizedDescription }
    }
    func exportPNG(background: Bool) {
        guard let url = destination("png") else { return }
        do {
            let bitmap = background ? Renderer.background(face) : Renderer.preview(face, date: previewing ? Date() : Renderer.demo,
                                                                                    aod: ambient, weather: weatherSample,
                                                                                    bluetoothConnected: bluetoothConnected)
            try Renderer.png(bitmap).write(to:url,options:.atomic)
            message("Image enregistrée")
        } catch { self.error = error.localizedDescription }
    }
    func exportEasy() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.prompt = "Exporter ici"
        p.message = "Choisissez où créer le dossier du projet EasyFace."
        guard p.runModal() == .OK, let folder = p.url else { return }
        do {
            let name = face.name.replacingOccurrences(of:"/",with:"-") + " — EasyFace"
            var target = folder.appendingPathComponent(name)
            var index = 2
            while FileManager.default.fileExists(atPath:target.path) {
                target = folder.appendingPathComponent("\(name) \(index)")
                index += 1
            }
            let aod = face.aodEnabled ? Renderer.sprites(face,aod:true) : nil
            try Renderer.validate(face,aod)
            try WatchExport.writeEasyFace(name:face.name,background:Renderer.background(face),
                                           preview:Renderer.preview(face,date:Renderer.demo),layers:Renderer.sprites(face),
                                           projectID:face.id,aod:aod,aodPreview:face.aodEnabled ? Renderer.preview(face,date:Renderer.demo,aod:true) : nil,to:target)
            NSWorkspace.shared.activateFileViewerSelecting([target])
        } catch { self.error = error.localizedDescription }
    }
}
