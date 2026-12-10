import AppKit
import CoreBluetooth

@main
struct Checks {
    @MainActor static func main() throws {
        var shadedTag = Face.preset(.tagHeuer)
        let hands = shadedTag.layers.firstIndex { $0.kind == .hands }!
        let smallNeedle = shadedTag.layers.firstIndex { $0.asset?.field == .batteryHand }!
        let originalHands = Renderer.sprites(shadedTag).filter { $0.field.isHand }
        let originalStandby = Renderer.png(Renderer.preview(shadedTag, date: Renderer.demo, aod: true))
        shadedTag.layers[hands].handShadow = true
        shadedTag.layers[smallNeedle].handShadow = true
        let savedShadow = try Face.decode(JSONEncoder().encode(shadedTag))
        precondition(savedShadow == shadedTag)
        let shadedSprites = Renderer.sprites(savedShadow).filter { $0.field.isHand }
        let shadedExport = try FaceImport.read(Renderer.compile(shadedTag)).layers.filter { $0.field.isHand }
        precondition(shadedSprites.map(\.field) == [.batteryHand, .batteryHand, .hourHand, .minuteHand, .secondHand,
                                                   .hourHand, .minuteHand, .secondHand])
        let shadowIndices = [0, 2, 3, 4], visibleIndices = [1, 5, 6, 7]
        for (index, original) in originalHands.enumerated() {
            let shadow = shadedSprites[shadowIndices[index]], hand = shadedSprites[visibleIndices[index]]
            let nativeShadow = shadedExport[shadowIndices[index]], nativeHand = shadedExport[visibleIndices[index]]
            precondition(Renderer.png(hand.images[0]) == Renderer.png(original.images[0]))
            precondition(shadow.field == hand.field && shadow.intervalMS == hand.intervalMS && shadow.needleSweep == hand.needleSweep)
            precondition(nativeShadow.field == nativeHand.field && nativeShadow.intervalMS == nativeHand.intervalMS && nativeShadow.needleSweep == nativeHand.needleSweep)
            for (shade, needle) in [(shadow, hand), (nativeShadow, nativeHand)] {
                precondition(CGFloat(shade.x - needle.x) + shade.pivot!.x - needle.pivot!.x == 3)
                precondition(CGFloat(shade.y - needle.y) + shade.pivot!.y - needle.pivot!.y == 4)
            }
        }
        precondition(Renderer.png(Renderer.preview(shadedTag, date: Renderer.demo, aod: true)) == originalStandby)
        let sharpBitmap = Renderer.image(24, 40) { context in
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 24, height: 40))
        }
        var blurFace = Face.preset(.orbit)
        var sharpHand = Element(sprite: Sprite(field: .minuteHand, x: 200, y: 220, images: [sharpBitmap],
                                               pivot: CGPoint(x: 12, y: 30)), ambient: false)
        sharpHand.handShadow = true
        blurFace.layers = [sharpHand]
        let feathered = NSBitmapImageRep(cgImage: Renderer.sprites(blurFace)[0].images[0])
        let penumbra = (3...14).map { x in feathered.colorAt(x: x, y: 25)!.alphaComponent }
        precondition(penumbra[0] < penumbra[3] && penumbra[3] < penumbra[6] && penumbra[6] < penumbra[11])
        precondition(penumbra[11] < 0.4)
        blurFace.layers[0].handShadowDistance = 11
        let moreDepth = Renderer.sprites(blurFace)
        precondition(moreDepth[0].x + Int(moreDepth[0].pivot!.x) == moreDepth[1].x + Int(moreDepth[1].pivot!.x) + 7)
        precondition(moreDepth[0].y + Int(moreDepth[0].pivot!.y) == moreDepth[1].y + Int(moreDepth[1].pivot!.y) + 9)

        var imageLayer = Element(sprite: Sprite(field: .image, x: 190, y: 210, images: [sharpBitmap]), ambient: false)
        imageLayer.assetScale = 1.5
        precondition(imageLayer.width == 36 && imageLayer.height == 60)
        imageLayer.assetAspectUnlocked = true
        imageLayer.resizeAsset(.width, to: 72)
        precondition(imageLayer.width == 72 && imageLayer.height == 60)
        imageLayer.assetAspectUnlocked = nil
        imageLayer.resizeAsset(.height, to: 90)
        precondition(imageLayer.width == 108 && imageLayer.height == 90 && imageLayer.validAssetTransform)
        var scaledHand = sharpHand
        scaledHand.assetAspectUnlocked = true
        scaledHand.resizeAsset(.height, to: 80)
        blurFace.layers = [scaledHand]
        let stretchedHand = Renderer.sprites(blurFace).last!
        precondition(stretchedHand.images[0].width == 24 && stretchedHand.images[0].height == 80)
        precondition(stretchedHand.x + Int(stretchedHand.pivot!.x) == 212 && stretchedHand.y + Int(stretchedHand.pivot!.y) == 250)

        var withDepth = Face.preset(.orbit)
        withDepth.decoration = false
        withDepth.darkness = 0
        let background = Renderer.image(432, 514) { context in
            context.setFillColor(0x152436.rgb())
            context.fill(Renderer.screen)
        }
        let subject = Renderer.image(432, 514) { context in
            context.setFillColor(0xD85A12.rgb())
            context.fill(CGRect(x: 202, y: 180, width: 28, height: 150))
        }
        withDepth.photo = Renderer.png(background)
        let noDepth = Renderer.png(Renderer.preview(withDepth, date: Renderer.demo))
        let depthStandby = Renderer.png(Renderer.preview(withDepth, date: Renderer.demo, aod: true))
        withDepth.depthForeground = try DepthEffect.normalizedSubject(Renderer.png(subject), matching: withDepth.photo)
        let decodedDepth = try Face.decode(JSONEncoder().encode(withDepth))
        precondition(decodedDepth == withDepth)
        let depthResult = Renderer.preview(decodedDepth, date: Renderer.demo)
        precondition(Renderer.png(depthResult) != noDepth)
        let subjectPixel = NSBitmapImageRep(cgImage: depthResult).colorAt(x: 216, y: 257)!
        precondition(subjectPixel.redComponent > 0.7 && subjectPixel.greenComponent < 0.45)
        let exportedDepth = try FaceImport.read(Renderer.compile(decodedDepth))
        precondition(exportedDepth.warnings.isEmpty && exportedDepth.layers.last?.field == .image)
        precondition(Renderer.png(Renderer.preview(decodedDepth, date: Renderer.demo, aod: true)) == depthStandby)
        precondition((try? DepthEffect.normalizedSubject(Renderer.png(background))) == nil)
        precondition((try? DepthEffect.normalizedSubject(Renderer.png(subject), matching: Renderer.png(sharpBitmap))) == nil)
        withDepth.depthRelief = true
        let relief = try Face.decode(JSONEncoder().encode(withDepth))
        precondition(relief.hasDepthRelief && relief == withDepth)
        let reliefArt = Renderer.png(Renderer.preview(relief, date: Renderer.demo))
        precondition(reliefArt != Renderer.png(depthResult))
        let front = Renderer.depthSprite(relief)!
        let behind = Renderer.sprites(relief, includeDepthForeground: false)
        let reliefBase = Renderer.background(relief)
        func spatialPreview(_ point: CGPoint) -> Data {
            Renderer.png(Renderer.render(behind, on: reliefBase, date: Renderer.demo, depthPreview: (front, point)))
        }
        precondition(spatialPreview(.zero) == reliefArt)
        precondition(spatialPreview(CGPoint(x: -1, y: 1)) != spatialPreview(CGPoint(x: 1, y: -1)))
        let exportedRelief = try FaceImport.read(Renderer.compile(relief))
        precondition(exportedRelief.warnings.isEmpty && exportedRelief.layers.last?.pivot == nil && exportedRelief.layers.last?.animation == nil)
        precondition(Renderer.png(Renderer.preview(relief, date: Renderer.demo, aod: true)) == depthStandby)
        var groupedFace = Face.preset(.orbit)
        let marker = Renderer.image(12, 12) { context in
            context.setFillColor(0xDB6231.rgb())
            context.fill(CGRect(x: 0, y: 0, width: 12, height: 12))
        }
        var firstMarker = Element(sprite: Sprite(field: .image, x: 70, y: 80, images: [marker]), ambient: false)
        var secondMarker = Element(sprite: Sprite(field: .image, x: 130, y: 80, images: [marker]), ambient: false)
        firstMarker.spatialPlane = .front
        secondMarker.spatialPlane = .front
        let fixedHands = groupedFace.layers.first { $0.kind == .hands }!
        groupedFace.layers = [firstMarker, fixedHands, secondMarker]
        groupedFace.spatialStrength = 70
        groupedFace.spatialBackdrop = .back
        let groupedCopy = try Face.decode(JSONEncoder().encode(groupedFace))
        precondition(groupedCopy == groupedFace)
        let scene = Renderer.spatialScene(groupedCopy)!
        precondition(scene.overscan == 16 && scene.back?.width == 464 && scene.front?.height == 514)
        precondition(scene.layers.filter { $0.field.isHand }.map(\.field) == [.hourHand, .minuteHand, .secondHand])
        let tilted = scene.render(at: Renderer.demo, viewpoint: CGPoint(x: 1, y: 0))
        let tiltedImage = NSBitmapImageRep(cgImage: tilted)
        for x in [80, 140] {
            precondition(tiltedImage.colorAt(x: x, y: 85)!.redComponent > 0.6)
        }
        let groupedExport = try Renderer.compile(groupedCopy)
        precondition(groupedExport[30] == 0x44)
        let rereadScene = try FaceImport.read(groupedExport)
        precondition(rereadScene.layers.contains { $0.field == .hourHand } && rereadScene.aod?.isEmpty == false)
        var linkedFace = groupedCopy
        var linkedDay = Element(.day, 300, 360, 28, 0xFFFFFF)
        linkedDay.spatialPlane = .back
        linkedFace.layers[1].spatialPlane = .back
        linkedFace.layers.append(linkedDay)
        let linkedSaved = try Face.decode(JSONEncoder().encode(linkedFace))
        let linkedScene = Renderer.spatialScene(linkedSaved)!
        precondition(linkedScene.backLayers.map(\.field) == [.hourHand, .minuteHand, .secondHand, .day])
        let linkedExport = try FaceImport.read(Renderer.compile(linkedSaved))
        precondition(!linkedExport.layers.contains { $0.field.isHand || $0.field == .day })
        precondition(linkedExport.aod?.contains { $0.field == .hourHand } == true)
        linkedFace.layers[1].spatialPlane = nil
        linkedFace.layers[3].spatialPlane = nil
        let unlockedExport = try FaceImport.read(Renderer.compile(linkedFace))
        precondition(unlockedExport.layers.contains { $0.field == .day })
        precondition(unlockedExport.layers.contains { $0.field == .hourHand })
        let layerOrder = Studio()
        layerOrder.replace(groupedCopy, url: nil)
        layerOrder.selection = firstMarker.id
        precondition(layerOrder.moveLayer(firstMarker.id, relativeTo: secondMarker.id, inFront: true))
        precondition(layerOrder.face.layers.map(\.id) == [fixedHands.id, secondMarker.id, firstMarker.id])
        precondition(layerOrder.selection == firstMarker.id && layerOrder.face.layers.last?.spatialPlane == .front)
        layerOrder.undo()
        precondition(layerOrder.face == groupedCopy)
        withDepth.photoAspectLocked = false
        withDepth.resizeBackground(to: 1.25, vertical: false)
        withDepth.resizeBackground(to: 0.75, vertical: true)
        precondition(withDepth.photoScale == 1.25 && withDepth.photoVerticalScale == 0.75)
        withDepth.photoAspectLocked = true
        withDepth.resizeBackground(to: 1.5, vertical: true)
        precondition(withDepth.photoScale == 2.5 && withDepth.photoVerticalScale == 1.5)
        let stretchedBackground = try Face.decode(JSONEncoder().encode(withDepth))
        precondition(stretchedBackground == withDepth)
        withDepth.layers.append(imageLayer)
        let savedImageSize = try Face.decode(JSONEncoder().encode(withDepth)).layers.last
        precondition(savedImageSize?.width == 108 && savedImageSize?.height == 90)

        var bluetoothFace = Face.preset(.orbit)
        var status = Element(sprite: Sprite(field: .image, x: 200, y: 207, images: [sharpBitmap]), ambient: false)
        var appearances = BluetoothAppearance()
        appearances[.connected].tint = 0x37C861
        let offlineIcon = Renderer.image(12, 12) { context in
            context.setFillColor(0xE83220.rgb())
            context.fillEllipse(in: CGRect(x: 0, y: 0, width: 12, height: 12))
        }
        appearances[.disconnected].image = Renderer.png(offlineIcon)
        status.bluetoothAppearance = appearances
        bluetoothFace.layers = [status]
        bluetoothFace.aodEnabled = false
        let reopenedBluetooth = try Face.decode(JSONEncoder().encode(bluetoothFace))
        precondition(reopenedBluetooth == bluetoothFace)
        let bluetoothFile = try Renderer.compile(reopenedBluetooth)
        let bluetoothLayer = try FaceImport.read(bluetoothFile).layers[0]
        precondition(bluetoothLayer.field == .bluetooth && bluetoothLayer.images.count == 2)
        precondition(bluetoothLayer.images.allSatisfy { $0.width == 24 && $0.height == 40 })
        let bluetoothOn = NSBitmapImageRep(cgImage: Renderer.preview(bluetoothFace, date: Renderer.demo, bluetoothConnected: true))
        let bluetoothOff = NSBitmapImageRep(cgImage: Renderer.preview(bluetoothFace, date: Renderer.demo, bluetoothConnected: false))
        precondition(bluetoothOn.colorAt(x: 212, y: 225)!.greenComponent > 0.6)
        precondition(bluetoothOff.colorAt(x: 212, y: 225)!.redComponent > 0.7)
        let bluetoothEditor = Studio()
        try bluetoothEditor.importProject(FaceImport.read(bluetoothFile))
        let bluetoothReimport = try FaceImport.read(Renderer.compile(bluetoothEditor.face)).layers[0]
        precondition(bluetoothReimport.field == .bluetooth && bluetoothReimport.images.map(Renderer.png) == bluetoothLayer.images.map(Renderer.png))

        var interactif = Face.preset(.orbit)
        let touchedHeart = interactif.layers.firstIndex { $0.kind == .heart }!
        let touchedWeather = interactif.layers.firstIndex { $0.kind == .weather }!
        interactif.layers[touchedHeart].shortcut = .heartRate
        interactif.layers[touchedHeart].pulseHeart = true
        interactif.layers[touchedHeart].ambient = true
        interactif.layers[touchedWeather].shortcut = .weather
        let decodedShortcuts = try Face.decode(JSONEncoder().encode(interactif))
        precondition(decodedShortcuts == interactif)
        let shortcuts = Renderer.sprites(interactif).filter { $0.shortcut != nil }
        precondition(shortcuts.map(\.shortcut) == [.weather, .heartRate])
        precondition(Renderer.sprites(interactif, aod: true).allSatisfy { $0.shortcut == nil })
        let animations = Renderer.sprites(interactif).filter { $0.animation != nil }
        precondition(animations.count == 1 && animations[0].animation?.repeatCount == 0)
        precondition(Set(animations[0].images.map(Renderer.png)).count >= 3)
        precondition(Renderer.sprites(interactif, aod: true).allSatisfy { $0.animation == nil })
        let exportedShortcuts = try FaceImport.read(Renderer.compile(interactif))
        let importedShortcuts = exportedShortcuts.layers.filter { $0.shortcut != nil }
        precondition(exportedShortcuts.warnings.isEmpty && importedShortcuts.map(\.shortcut) == shortcuts.map(\.shortcut))
        let importedAnimations = exportedShortcuts.layers.filter { $0.animation != nil }
        precondition(importedAnimations.map(\.animation) == animations.map(\.animation))
        precondition(importedAnimations.map { $0.images.count } == animations.map { $0.images.count })
        for (reference, actual) in zip(shortcuts, importedShortcuts) {
            precondition(reference.x == actual.x && reference.y == actual.y)
            precondition(reference.images[0].width == actual.images[0].width && reference.images[0].height == actual.images[0].height)
        }
        let touchStudio = Studio()
        try touchStudio.importProject(exportedShortcuts)
        precondition(touchStudio.face.layers.filter(\.isShortcutRegion).count == 2)
        let touchCopy = try Face.decode(JSONEncoder().encode(touchStudio.face))
        precondition(touchCopy == touchStudio.face)
        let compiledTouchCopy = try FaceImport.read(Renderer.compile(touchCopy))
        precondition(compiledTouchCopy.layers.compactMap(\.shortcut) == [.weather, .heartRate])
        precondition(compiledTouchCopy.layers.compactMap(\.animation) == animations.compactMap(\.animation))
        let tag = Face.preset(.tagHeuer)
        let activeTag = Renderer.sprites(tag)
        let batteryNeedle = activeTag.first { $0.field == .batteryHand }!
        precondition(batteryNeedle.needleSweep == NeedleSweep(start: -1350, travel: 2700))
        precondition(batteryNeedle.x + Int(batteryNeedle.pivot!.x) == 314 && batteryNeedle.y + Int(batteryNeedle.pivot!.y) == 252)
        precondition(!activeTag.contains { $0.field == .smallSeconds })
        let dimTag = Renderer.sprites(tag, aod: true)
        let activeSeconds = activeTag.first { $0.field == .secondHand }!
        precondition(dimTag.map(\.field) == [.image, .hourHand, .minuteHand, .image, .image])
        precondition(dimTag[3].x == activeSeconds.x && dimTag[3].y == activeSeconds.y)
        var tickingTag = tag
        let tagHands = tag.layers.firstIndex { $0.kind == .hands }!
        tickingTag.layers[tagHands].ambientSecondHand = .ticking
        let tickingOutput = try FaceImport.read(Renderer.compile(tickingTag))
        precondition(tickingOutput.aod?.first { $0.field == .secondHand }?.intervalMS == 1000)
        precondition(tickingOutput.layers.first { $0.field == .secondHand }?.intervalMS == activeSeconds.intervalMS)
        let tickingEditor = Studio()
        try tickingEditor.importProject(tickingOutput)
        precondition(tickingEditor.face.layers.first { $0.onlyAmbient && $0.asset?.field == .secondHand }?.ambientSecondHand == .ticking)
        let legacyTag = try Face.decode(Data(contentsOf: URL(fileURLWithPath: "Presets/TAG Heuer.cadran")))
        let oldHand = legacyTag.layers.first { $0.asset?.field == .smallSeconds }!
        let legacyEditor = Studio()
        legacyEditor.replace(legacyTag, url: nil)
        legacyEditor.edit(oldHand.id) { $0.x += 8; $0.assetTint = 0x11DBA0; $0.assetScale = 0.8 }
        let movedTag = legacyEditor.face
        legacyEditor.selection = oldHand.id
        legacyEditor.convertSelectedSubdialToBattery()
        let upgradedHand = legacyEditor.selected!
        precondition(upgradedHand.asset?.field == .batteryHand && upgradedHand.title == "Aiguille de batterie")
        precondition(upgradedHand.x == oldHand.x + 8 && upgradedHand.assetTint == 0x11DBA0 && upgradedHand.assetScale == 0.8)
        precondition(legacyEditor.face.layers.contains { $0.layerName == "Graduations de batterie" })
        legacyEditor.undo()
        precondition(legacyEditor.face == movedTag)
        let pivotID = legacyTag.layers.first { $0.layerName == "Pivot central" }!.id
        legacyEditor.edit(pivotID) { $0.x += 6; $0.assetScale = 1.4; $0.assetTint = 0x93BAFF }
        legacyEditor.selection = pivotID
        let beforeReplacement = legacyEditor.face
        let oldPivot = legacyEditor.selected!
        let artwork = Renderer.image(58, 18) { context in
            context.setFillColor(0xB45B27.rgb())
            context.fill(CGRect(x: 0, y: 0, width: 58, height: 18))
        }
        precondition(!legacyEditor.replaceLayerImage(oldHand.id, with: artwork))
        precondition(legacyEditor.face == beforeReplacement)
        precondition(legacyEditor.replaceLayerImage(pivotID, with: artwork))
        let newPivot = legacyEditor.selected!
        precondition(newPivot.id == oldPivot.id && newPivot.title == oldPivot.title && newPivot.rect == oldPivot.rect)
        precondition(newPivot.assetScale == oldPivot.assetScale && newPivot.assetTint == oldPivot.assetTint && newPivot.ambient == oldPivot.ambient)
        precondition(newPivot.asset?.pngs != oldPivot.asset?.pngs && newPivot.validAsset)
        let bitmap = NSBitmapImageRep(data: newPivot.asset!.pngs[0])!
        precondition(bitmap.colorAt(x: 11, y: 0)?.alphaComponent == 0)
        precondition(bitmap.colorAt(x: 11, y: 11)?.alphaComponent == 1)
        let afterReplacement = legacyEditor.face
        legacyEditor.undo()
        precondition(legacyEditor.face == beforeReplacement)
        legacyEditor.redo()
        precondition(legacyEditor.face == afterReplacement)
        let savedReplacement = try Face.decode(JSONEncoder().encode(afterReplacement))
        precondition(savedReplacement == afterReplacement)
        _ = try Renderer.compile(savedReplacement)
        let watchAddress = WatchBLE.addressBytes("02:13:24:35:46:57")!
        let beacon: [String: Any] = [
            CBAdvertisementDataServiceDataKey: [CBUUID(string: "FE95"): Data([0x50, 0x20, 0xCD, 0x67, 1]) + Data(watchAddress.reversed())]
        ]
        precondition(WatchBLE.advertisement(beacon, matches: watchAddress), "Une annonce Xiaomi sans nom doit pouvoir identifier la montre")
        precondition(!WatchBLE.advertisement(beacon, matches: WatchBLE.addressBytes("02:13:24:35:46:58")))
        precondition(!WatchBLE.advertisement([CBAdvertisementDataManufacturerDataKey: Data([0x4C, 0]) + watchAddress], matches: watchAddress))

        for style in Style.allCases {
            var face = Face.preset(style)
            precondition(face.style == style)
            if style == .tagHeuer || style == .speedmaster {
                let sprites = Renderer.sprites(face)
                let main = sprites.filter { $0.field.isHand && !$0.field.isGaugeHand }
                precondition(main.count == 3)
                for hand in main {
                    precondition(hand.x + Int(hand.pivot!.x) == 216)
                    precondition(hand.y + Int(hand.pivot!.y) == (style == .tagHeuer ? 253 : 257))
                }
                let ambient = Renderer.sprites(face, aod: true)
                let clockFields: [Field] = [.image, .hourHand, .minuteHand, .image]
                precondition(ambient.map(\.field) == (style == .tagHeuer ? clockFields + [.image] : clockFields))
                precondition(face.layers.filter { $0.asset?.field == .image }.allSatisfy { $0.layerName != nil })
                let base = Renderer.background(face)
                func dial(_ field: Field, _ count: Int, _ delta: Double) {
                    let layers = sprites.filter { $0.field == field }
                    precondition(layers.count == 1 && layers[0].images.count == count)
                    func render(_ offset: Double) -> Data {
                        Renderer.png(Renderer.render(layers, on: base, date: Renderer.demo.addingTimeInterval(offset)))
                    }
                    precondition(render(0) != render(delta))
                    precondition(render(0) == render(delta * Double(count)))
                    if field == .smallMinutes { precondition(render(0) == render(1800)) }
                    if field == .smallHours { precondition(render(0) != render(43200)) }
                }
                if style == .tagHeuer {
                    precondition(sprites.contains { $0.field == .temperature && $0.images.count == 11 })
                    precondition(sprites.contains { $0.field == .heart } && sprites.contains { $0.field == .day })
                } else {
                    dial(.smallMinutes, 60, 60)
                    dial(.smallHours, 24, 3600)
                }
            }
            let restored = try Face.decode(JSONEncoder().encode(face))
            precondition(restored == face)
            let preview = Renderer.preview(face, date: Renderer.demo)
            precondition(preview.width == 432 && preview.height == 514)
            let background = Renderer.background(face)
            precondition(Renderer.png(preview) != Renderer.png(background))
            let folder = URL(fileURLWithPath: CommandLine.arguments[1])
            try Renderer.png(preview).write(to: folder.appendingPathComponent(style.rawValue + ".png"))
            let binary = try Renderer.compile(face)
            precondition(binary.count > 1024)
            try binary.write(to: folder.appendingPathComponent(style.rawValue + ".face"))
            precondition(binary[28] == 2)
            let unpacked = try FaceImport.read(binary)
            precondition(unpacked.warnings.isEmpty)
            precondition(unpacked.layers.map(\.field) == Renderer.sprites(face).map(\.field))
            precondition(unpacked.aod?.map(\.field) == Renderer.sprites(face, aod: true).map(\.field))
            let regenerated = try WatchExport.compile(name: face.name, background: unpacked.background!,
                                                    preview: FaceImport.preview(binary), layers: unpacked.layers,
                                                    projectID: face.id, aod: unpacked.aod)
            precondition(binary == regenerated)
            precondition((try? FaceImport.read(Data(binary.prefix(176)))) == nil)
            let copy = Studio()
            try copy.importProject(unpacked)
            precondition(copy.file == nil && copy.face.id != face.id)
            let resizable: [Field] = [.hour, .weatherIcon, .batteryHand, .smallMinutes]
            let target = copy.face.layers.first { resizable.contains($0.asset?.field ?? .image) }!
            copy.edit(target.id) { $0.assetScale = 0.75; $0.assetTint = 0x44ff88 }
            let copyRead = try Face.decode(JSONEncoder().encode(copy.face))
            let tinted = try Renderer.compile(copyRead)
            precondition(copyRead.layers.first { $0.id == target.id }!.width < target.width)
            precondition(tinted != binary)
            let project = folder.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at:project) }
            let easyFace = style == .tagHeuer ? legacyTag : face
            try WatchExport.writeEasyFace(name:easyFace.name,background:Renderer.background(easyFace),
                                          preview:Renderer.preview(easyFace,date:Renderer.demo),
                                          layers:Renderer.sprites(easyFace),projectID:easyFace.id,
                                          aod:Renderer.sprites(easyFace,aod:true),
                                          aodPreview:Renderer.preview(easyFace,date:Renderer.demo,aod:true),to:project)
            let imported = try EasyImport.read(project.appendingPathComponent("main.fprj"))
            precondition(imported.warnings.isEmpty)
            var other = easyFace
            other.layers = imported.layers.map { Element(sprite:$0,ambient:false) }
            other.layers += (imported.aod ?? []).map { Element(sprite:$0,ambient:true) }
            other.decoration = false
            other.photo = imported.background.map(Renderer.png)
            other.aodBrightness = 1
            other.darkness = 0
            let importedFace = try Face.decode(JSONEncoder().encode(other))
            let binary2 = try Renderer.compile(importedFace)
            let easyBinary = style == .tagHeuer ? try Renderer.compile(easyFace) : binary
            precondition(easyBinary == binary2)
            face.aodEnabled = false
            let single = try Renderer.compile(face)
            precondition(single[28] == 1)
            face.layers[0].x = -100_000
            precondition((try? Face.decode(JSONEncoder().encode(face))) == nil)
        }
        var forecast = Face.preset(.orbit)
        let weatherLayer = forecast.layers.firstIndex { $0.kind == .weather }!
        let sprites = Renderer.sprites(forecast)
        let skies = sprites.first { $0.field == .weatherIcon }!
        let degrees = sprites.first { $0.field == .temperature }!
        precondition(skies.images.count == 25 && degrees.images.count == 11)
        let empty = Renderer.png(Renderer.image(skies.images[0].width, skies.images[0].height) { _ in })
        precondition(skies.images.allSatisfy { Renderer.png($0) != empty })
        func sample(_ code: Int, _ temperature: Int) -> Data {
            Renderer.png(Renderer.preview(forecast, date: Renderer.demo,
                                          weather: WeatherSample(code: code, temperature: temperature)))
        }
        precondition(sample(0, 7) != sample(7, 7))
        precondition(sample(14, 7) != sample(14, -7))
        precondition(sample(99, 0) == sample(999, 0))
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        try sample(14, -12).write(to: directory.appendingPathComponent("Neige.png"))
        precondition(!Renderer.sprites(forecast, aod: true).contains { $0.field == .weatherIcon })
        forecast.layers[weatherLayer].ambient = true
        let sleep = Renderer.sprites(forecast, aod: true)
        precondition(sleep.contains { $0.field == .weatherIcon } && sleep.contains { $0.field == .temperature })
        _ = try Renderer.compile(forecast)
        let oldTemperature = Sprite(field: .temperature, x: 0, y: 0, images: Array(degrees.images.prefix(10)))
        let oldLayer = Element(sprite: oldTemperature, ambient: false)
        precondition(oldLayer.validAsset && oldLayer.width == 2 * degrees.images[0].width)
        let simulation = Studio()
        simulation.weatherSample = WeatherSample(code: 14, temperature: -5)
        precondition(!simulation.dirty && !simulation.canUndo)
        for kind in [Kind.weather, .temperature, .weatherIcon] {
            var element = Element(kind, 216, 257, 26, 0xffffff)
            for size in [element.limits.lowerBound, element.limits.upperBound] {
                element.size = size
                element.x = 432
                element.y = 514
                element.constrain()
                forecast.layers = [element]
                forecast.aodEnabled = false
                _ = try Renderer.compile(forecast)
            }
        }
        var dial = Face.preset(.orbit)
        let handIndex = dial.layers.firstIndex { $0.kind == .hands }!
        let start = Renderer.demo
        func snapshot(_ seconds: Double) -> Data {
            Renderer.png(Renderer.preview(dial, date: start.addingTimeInterval(seconds)))
        }
        let first = snapshot(0)
        precondition(first != snapshot(0.5), "Le balayage doit progresser entre deux secondes")
        let smoothFile = try Renderer.compile(dial)
        dial.layers[handIndex].smoothSeconds = false
        precondition(first == snapshot(0.5) && first != snapshot(1), "Le mouvement par seconde doit rester fixe puis avancer")
        let stepFile = try Renderer.compile(dial)
        // The second-hand pointer begins with source 0x1118, type 0x30.
        let pointer = Data([0x18, 0x11, 0x00, 0x30, 0x00, 0x00])
        precondition(smoothFile.range(of: pointer + Data([0x1e, 0x00])) != nil)
        precondition(stepFile.range(of: pointer + Data([0xe8, 0x03])) != nil)
        precondition(zip(smoothFile, stepFile).filter { $0 != $1 }.count == 2)
        dial.layers[handIndex].secondIntervalMS = nil
        let legacy = try Face.decode(JSONEncoder().encode(dial))
        let legacyFile = try Renderer.compile(legacy)
        precondition(legacyFile == stepFile)
        dial.layers[handIndex].secondsHand = false
        let noHand = try Renderer.compile(dial)
        dial.layers[handIndex].smoothSeconds = true
        let noSweep = try Renderer.compile(dial)
        precondition(noHand == noSweep)
        let editor = Studio()
        let original = editor.face
        editor.change { $0.layers[0].visible.toggle() }
        precondition(editor.face != original)
        editor.undo()
        precondition(editor.face == original)
        editor.redo()
        precondition(editor.face != original)
        for shape in HandStyle.Shape.allCases {
            var analog = Face.preset(.orbit)
            let n = analog.layers.firstIndex(where:{ $0.kind == .hands })!
            var hands = analog.layers[n].resolvedHands
            hands[0].shape = shape
            hands[1].thickness = 5
            hands[2].ink = 0x0080ff
            analog.layers[n].handStyles = hands
            let reread = try Face.decode(JSONEncoder().encode(analog))
            precondition(reread == analog)
            precondition(Renderer.sprites(analog,aod:true).map(\.field) == [.hourHand,.minuteHand])
            _ = try Renderer.compile(analog)
        }
        var gauges = Face.preset(.orbit)
        let gaugesIndex = gauges.layers.firstIndex { $0.kind == .hands }!
        let functions: [Field] = [.batteryHand, .stepGoalHand, .calorieGoalHand]
        let sweeps = [NeedleSweep(start: -900, travel: 1800), NeedleSweep(), NeedleSweep(start: 0, travel: 1200)]
        var styles = gauges.layers[gaugesIndex].resolvedHands
        for index in styles.indices {
            styles[index].function = functions[index]
            styles[index].needleSweep = sweeps[index]
        }
        gauges.layers[gaugesIndex].handStyles = styles
        let gaugeProject = try Face.decode(JSONEncoder().encode(gauges))
        precondition(gaugeProject == gauges)
        let gaugeBinary = try Renderer.compile(gaugeProject)
        let decodedGauges = try FaceImport.read(gaugeBinary)
        precondition(decodedGauges.warnings.isEmpty)
        let pointers = decodedGauges.layers.filter { $0.field.isHand }
        precondition(pointers.map(\.field) == functions && pointers.map(\.needleSweep) == sweeps.map(Optional.some))
        precondition(pointers.map { $0.field.source } == [0x4108, 0x2110, 0x2310])
        precondition(decodedGauges.aod?.map(\.field) == functions)
        precondition(pointers.allSatisfy { $0.intervalMS == 1000 })
        let gaugeBase = Renderer.background(gauges)
        let previewGauge = Renderer.png(Renderer.render(pointers, on: gaugeBase, date: start))
        precondition(previewGauge == Renderer.png(Renderer.render(pointers, on: gaugeBase, date: start.addingTimeInterval(30))))
        var turned = pointers
        turned[0].needleSweep = NeedleSweep(start: 300, travel: 1800)
        precondition(previewGauge != Renderer.png(Renderer.render(turned, on: gaugeBase, date: start)))
        let tagImport = Studio()
        try tagImport.importProject(FaceImport.read(Renderer.compile(.preset(.tagHeuer))))
        var modifiedTag = tagImport.face
        let importedIndex = modifiedTag.layers.firstIndex { $0.asset?.field == .hourHand && !$0.onlyAmbient }!
        modifiedTag.layers[importedIndex].asset?.field = .batteryHand
        modifiedTag.layers[importedIndex].asset?.needleSweep = sweeps[0]
        let reopenedTag = try Face.decode(JSONEncoder().encode(modifiedTag))
        let exportedTag = try FaceImport.read(Renderer.compile(reopenedTag))
        let battery = exportedTag.layers.first { $0.field == .batteryHand && $0.needleSweep == sweeps[0] }!
        precondition(battery.needleSweep == sweeps[0] && battery.pivot == reopenedTag.layers[importedIndex].asset?.pivot)
        var gaugeFace = Face.preset(.orbit)
        var ring = Element(.gauge, 180, 170, 128, 0x11DBA0)
        ring.ambient = true
        var thermometer = Element(.gauge, 220, 350, 148, 0xE55640)
        thermometer.gauge?.source = .temperature
        thermometer.gauge?.shape = .roundedRectangle
        thermometer.gauge?.height = 28
        thermometer.gauge?.fill = .solid
        thermometer.gauge?.track = nil
        gaugeFace.layers = [ring, thermometer]
        let editableGauges = try Face.decode(JSONEncoder().encode(gaugeFace))
        precondition(editableGauges == gaugeFace)
        let gaugeData = try Renderer.compile(editableGauges)
        let gaugeImport = try FaceImport.read(gaugeData)
        precondition(gaugeImport.warnings.isEmpty && gaugeImport.layers.map(\.field) == [.battery, .temperature])
        precondition(gaugeImport.layers.allSatisfy { $0.progress != nil })
        precondition(gaugeImport.layers[1].progress?.min == -20 && gaugeImport.layers[1].progress?.max == 50)
        precondition(gaugeImport.aod?.count == 1 && gaugeImport.aod?.first?.progress != nil)
        let rebuiltGauges = Studio()
        try rebuiltGauges.importProject(gaugeImport)
        let reimportedGauges = try Face.decode(JSONEncoder().encode(rebuiltGauges.face))
        let reexportedGauges = try FaceImport.read(Renderer.compile(reimportedGauges))
        precondition(reexportedGauges.layers.map(\.progress) == gaugeImport.layers.map(\.progress))
        let thermometerID = reimportedGauges.layers.first { $0.asset?.field == .temperature }!.id
        rebuiltGauges.edit(thermometerID) { $0.assetScale = 0.5 }
        let resizedGauges = try FaceImport.read(Renderer.compile(rebuiltGauges.face))
        precondition(resizedGauges.layers[1].progress?.geometry == .linear(startX: 0, startY: 7, endX: 74, endY: 7, thickness: 14))
        let cold = Renderer.preview(gaugeFace, date: start, weather: WeatherSample(code: 0, temperature: -14))
        let warm = Renderer.preview(gaugeFace, date: start, weather: WeatherSample(code: 0, temperature: 33))
        precondition(Renderer.png(cold) != Renderer.png(warm))
        let move = Studio()
        precondition(!move.nudge(dx: 1, dy: 0))
        move.selection = move.face.layers[0].id
        let origin = move.selected!
        move.begin()
        precondition(move.nudge(dx: -1, dy: 0))
        precondition(move.nudge(dx: 0, dy: 10))
        move.end()
        precondition(move.selected!.x == origin.x - 1 && move.selected!.y == origin.y + 10)
        move.undo()
        precondition(move.selected == origin)
        move.previewing = true
        precondition(!move.nudge(dx: 1, dy: 0))
        move.startFraming()
        let fixedLayers = move.face.layers
        let plain = Renderer.png(Renderer.background(move.face))
        precondition(move.nudge(dx: 10, dy: -1))
        precondition(move.face.layers == fixedLayers && move.face.placement.x == 10 && move.face.placement.y == -1)
        precondition(Renderer.png(Renderer.background(move.face)) != plain)
        move.undo()
        precondition(Renderer.png(Renderer.background(move.face)) == plain)
        move.change {
            $0.photo = Renderer.png(Renderer.background(.preset(.dune)))
            $0.photoScale = 24
            $0.placement.rotation = 35
            $0.placement.mirrored = true
            $0.placement.x = -150
        }
        let crop = try Face.decode(JSONEncoder().encode(move.face))
        precondition(crop == move.face)
        let view = Renderer.png(Renderer.background(crop))
        move.change { $0.resetFraming() }
        precondition(Renderer.png(Renderer.background(move.face)) != view)
        precondition(move.face.photoScale == 1 && move.face.placement == BackgroundPlacement())
        var anchored = move.face
        let anchor = CGPoint(x: 80, y: 112)
        anchored.zoomBackground(to: 2, around: anchor)
        precondition(anchored.photoScale == 2 && anchored.placement.x == 136 && anchored.placement.y == 145)
        anchored.zoomBackground(to: 1, around: anchor)
        precondition(anchored.placement == BackgroundPlacement())
        let tone = Renderer.image(432, 514) { context in
            context.setFillColor(0x56b3fa.rgb())
            context.fill(Renderer.screen)
        }
        var oversized = Element(sprite: Sprite(field: .image, x: 0, y: 0, images: [tone]), ambient: false)
        oversized.assetScale = 64
        oversized.x = -oversized.width / 2 + 5
        var collage = move.face
        collage.layers = [oversized]
        collage.aodEnabled = false
        let reopenedCollage = try Face.decode(JSONEncoder().encode(collage))
        let clipped = Renderer.sprites(reopenedCollage)
        precondition(clipped.count == 1 && clipped[0].x == 0 && clipped[0].images[0].width == 5)
        precondition(clipped[0].images[0].height == 514 && reopenedCollage.layers[0].x < 0)
        let compiledCollage = try FaceImport.read(Renderer.compile(reopenedCollage))
        precondition(compiledCollage.warnings.isEmpty && compiledCollage.layers.first?.images.first?.width == 5)
        move.selection = move.face.layers[1].id
        precondition(!move.framing)
        precondition(move.nudge(dx: 1000, dy: -1000))
        precondition(move.selected!.rect.maxX == 432 && move.selected!.rect.minY == 0)
        let library = Studio()
        for kind in Kind.allCases where ![.bitmap,.custom].contains(kind) { library.add(kind) }
        for source in Field.extras { library.addSource(source) }
        _ = try Renderer.compile(library.face)
        print("OK • 6 modèles, compteurs TAG Heuer et Omega, météo, jauges circulaires et linéaires, aiguilles, trotteuse 30 et 1000 ms, veille, historique, déplacement, recadrage, import Xiaomi, projets natifs et EasyFace")
    }
}
