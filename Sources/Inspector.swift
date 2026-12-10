import SwiftUI

private let well = Color(cgColor: 0x2A2A2E.rgb())
private let muted = Color(white: 0.72)
private let orangeControl = Color(cgColor: 0xFF683E.rgb())

struct Inspector: View {
    @ObservedObject var studio: Studio
    @State private var selectedHand = HandPart.hour

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                if let element = studio.selected {
                    properties(element)
                } else if studio.framing {
                    backgroundEditor
                } else {
                    appearance
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 19)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .id(studio.selection?.uuidString ?? (studio.framing ? "crop" : "face"))
        .font(.system(size: 13))
        .foregroundStyle(Color(white: 0.95))
        .buttonStyle(.plain)
        .toggleStyle(.switch)
        .tint(orangeControl)
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.82)
    }

    private var rule: some View {
        Rectangle().fill(.white.opacity(0.10)).frame(height: 1).padding(.vertical, 3)
    }

    private func setting<T>(_ path: WritableKeyPath<Face, T>) -> Binding<T> {
        Binding(get: { studio.face[keyPath: path] },
                set: { value in studio.change { $0[keyPath: path] = value } })
    }

    private func layer<T>(_ e: Element, _ path: WritableKeyPath<Element, T>) -> Binding<T> {
        Binding(get: { (studio.face.layers.first { $0.id == e.id } ?? e)[keyPath: path] },
                set: { value in studio.edit(e.id) { $0[keyPath: path] = value } })
    }

    private func palette(_ path: WritableKeyPath<Face, Int>) -> Binding<Int> {
        Binding(get: { studio.face[keyPath: path] },
                set: { value in studio.change { $0.recolor(path, value) } })
    }

    @ViewBuilder private var appearance: some View {
        heading("Apparence")
        spatialSceneEditor
        rule
        swatches("Couleur d’accent", palette(\.accent),
                 [0xFF6036, 0xFFBE45, 0xC6FA58, 0x4DE0AC, 0x66B6FF, 0xAC88FF, 0xFF6999])
        swatches("Couleur du texte", palette(\.ink),
                 [0xF5F4F0, 0xC3C5CC, 0xFFE6BA, 0xC8F3DE, 0x98DFFF, 0xD6C7FF, 0xFFB4C7])
        let fonts = Set(studio.face.layers.filter(\.hasFont).map(\.font))
        fontMenu(fonts.count == 1 ? fonts.first : nil) { font in
            studio.change { face in
                for index in face.layers.indices where face.layers[index].hasFont {
                    face.layers[index].font = font
                }
            }
        }
        .disabled(fonts.isEmpty)
        rule
        heading("Arrière-plan")
        action("Modifier le fond", icon: "crop", perform: studio.startFraming)
        if studio.face.photo == nil {
            action("Importer une photo", icon: "photo", perform: studio.importPhoto)
        }
        rule
        HStack {
            heading("Affichage permanent")
            Spacer()
            Toggle("Affichage permanent", isOn: Binding(get: { studio.face.aodEnabled }, set: { enabled in
                studio.change { $0.aodEnabled = enabled }
                if !enabled { studio.ambient = false }
            })).labelsHidden().controlSize(.small)
        }
        if studio.face.aodEnabled {
            slider("Luminosité", setting(\.aodBrightness), 0.15...1)
        }
    }

    @ViewBuilder private var backgroundEditor: some View {
        Button { studio.framing = false } label: {
            Label("Apparence", systemImage: "chevron.left").foregroundStyle(muted)
        }
        heading("Fond du cadran")
        Text("Fais glisser le fond sur le cadran. Utilise les boutons − et + ou saisis le zoom souhaité.")
            .font(.callout).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 8) {
            action(studio.face.photo == nil ? "Importer une photo" : "Changer la photo",
                   icon: "photo", perform: studio.importPhoto)
            if studio.face.photo != nil {
                Button {
                    studio.change {
                        $0.photo = nil
                        $0.depthForeground = nil
                        $0.resetFraming()
                    }
                } label: {
                    Image(systemName: "xmark").frame(width: 31, height: 31).background(well, in: .rect(cornerRadius: 7))
                }.help("Retirer la photo")
            }
        }
        swatches("Couleur de fond", palette(\.base),
                 [0x080809, 0x252629, 0x382038, 0x45231B, 0x142F26, 0x081525, 0xF5F4F0])
        if studio.face.style != .tagHeuer && studio.face.style != .speedmaster {
            toggle("Décor du modèle", setting(\.decoration))
        }
        if studio.face.photo != nil || studio.face.decoration || studio.face.depthForeground != nil {
            rule
            backgroundZoom
            if let data = studio.face.photo ?? studio.face.depthForeground, let photo = Renderer.photoImage(data) {
                let baseSize = Renderer.backgroundPhotoBounds(photo).size
                toggle("Verrouiller les proportions", setting(\.photoAspectLocked))
                HStack(spacing: 8) {
                    backgroundDimension("Largeur", base: Double(baseSize.width), vertical: false)
                    backgroundDimension("Hauteur", base: Double(baseSize.height), vertical: true)
                }
            }
            HStack(spacing: 8) {
                coordinate("X", setting(\.placement.x), center: 0, icon: "align.horizontal.center", signed: true)
                coordinate("Y", setting(\.placement.y), center: 0, icon: "align.vertical.center", signed: true)
            }
            Text("Flèches pour déplacer de 1 px, Maj + flèche pour 10 px.")
                .font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            slider("Rotation", setting(\.placement.rotation), -180...180, degrees: true)
            toggle("Effet miroir", setting(\.placement.mirrored))
            if studio.face.photo != nil {
                slider("Assombrir", setting(\.darkness), 0...1)
                action("Voir la photo entière", icon: "arrow.down.right.and.arrow.up.left") {
                    guard let photo = studio.face.photo, let image = Renderer.photoImage(photo) else { return }
                    let sx = 432 / Double(image.width), sy = 514 / Double(image.height)
                    studio.change {
                        $0.resetFraming()
                        $0.photoScale = max(Face.backgroundZoomRange.lowerBound, min(sx, sy) / max(sx, sy))
                    }
                }
            }
            action("Réinitialiser le cadrage", icon: "arrow.counterclockwise") {
                studio.change { $0.resetFraming() }
            }
        }
        rule
        heading("Effet de profondeur")
        Text("Le sujet peut passer devant une partie de l’heure sur le cadran actif.")
            .font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
        if studio.face.photo != nil {
            action(studio.generatingDepth ? "Détourage en cours…" : "Détourer le sujet de la photo",
                   icon: "person.crop.rectangle", perform: studio.generateDepthForeground)
                .disabled(studio.generatingDepth)
        }
        action("Importer un sujet PNG…", icon: "photo.on.rectangle", perform: studio.importDepthForeground)
            .disabled(studio.generatingDepth)
        if studio.face.depthForeground != nil {
            toggle("Relief 3D", Binding(get: { studio.face.hasDepthRelief }, set: { enabled in
                studio.change { $0.depthRelief = enabled ? true : nil }
            })).help("En aperçu sur Mac, déplace le pointeur pour faire bouger le sujet et le fond.")
            action("Retirer le sujet", icon: "xmark", perform: studio.removeDepthForeground)
                .disabled(studio.generatingDepth)
        }
    }

    @ViewBuilder private var spatialSceneEditor: some View {
        let strength = setting(\.spatialStrength)
        heading("Scène spatiale au poignet")
        toggle("Activer la scène", Binding(
            get: { strength.wrappedValue != nil },
            set: { enabled in strength.wrappedValue = enabled ? (strength.wrappedValue ?? 40) : nil }
        ))
        if strength.wrappedValue != nil {
            slider("Intensité du mouvement", Binding(
                get: { Double(strength.wrappedValue ?? 40) / 100 },
                set: { strength.wrappedValue = Int(($0 * 100).rounded()) }
            ), 0...1)
            spatialPlanePicker("Plan du fond", setting(\.spatialBackdrop), choices: [.fixed, .back])
            Text("Sur Mac, active « Aperçu » et déplace le pointeur sur le cadran. Pour appliquer le réglage sur la montre, utilise « Envoyer à la montre ».")
                .font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func properties(_ e: Element) -> some View {
        Button { studio.selection = nil } label: {
            Label("Apparence", systemImage: "chevron.left").foregroundStyle(muted)
        }
        HStack(spacing: 8) {
            Image(systemName: e.symbol).foregroundStyle(orangeControl)
            heading(e.title.isEmpty ? e.kind.rawValue : e.title).help(e.title)
            Spacer(minLength: 0)
            Button { studio.edit(e.id) { $0.visible.toggle() } } label: {
                Image(systemName: e.visible ? "eye" : "eye.slash").frame(width: 23, height: 23)
            }.help(e.visible ? "Masquer ce calque" : "Afficher ce calque")
        }
        if e.kind == .text {
            TextField("Texte du cadran", text: Binding(get: { e.text }, set: { text in
                studio.edit(e.id) { $0.text = String(text.prefix(40)) }
            }))
            .textFieldStyle(.plain).padding(9).background(well, in: .rect(cornerRadius: 7))
        }
        rule
        heading("Position")
        HStack(spacing: 9) {
            coordinate("X", layer(e, \.x), center: 216, icon: "align.horizontal.center", signed: e.isStaticImage)
            coordinate("Y", layer(e, \.y), center: 257, icon: "align.vertical.center", signed: e.isStaticImage)
        }
        Text("Flèches pour déplacer de 1 px, Maj + flèche pour 10 px.")
            .font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
        if let gauge = e.gauge {
            gaugeEditor(e, gauge)
        } else if e.asset == nil {
            pixelSlider(e.kind == .hands ? "Diamètre" : "Taille", layer(e, \.size), e.limits)
            rule
            heading("Style")
            if e.hasFont {
                fontMenu(e.font) { font in studio.edit(e.id) { $0.font = font } }
            }
            if e.kind == .hands {
                handShadowToggle(e)
                handEditor(e, part: selectedHand)
            } else {
                if e.isMetric { toggle("Afficher l’icône", layer(e, \.showIcon)) }
                swatches("Couleur", layer(e, \.color),
                         [0xF5F4F0, 0xFF6036, 0xFFBE45, 0xC6FA58, 0x4DE0AC, 0x66B6FF, 0xAC88FF])
            }
        } else {
            if e.isStaticImage && !e.isShortcutRegion {
                action("Remplacer l’image…", icon: "photo") { studio.replaceLayerImage(e.id) }
            } else if e.canConvertSubdialHand {
                action("Utiliser comme jauge de batterie", icon: "battery.75percent",
                       perform: studio.convertSelectedSubdialToBattery)
            }
            ImportedLayerEditor(studio: studio, element: e)
            if let asset = e.asset, asset.field.isHand {
                rule
                handShadowToggle(e)
                functionPicker(Binding(get: { asset.field }, set: { field in
                    studio.edit(e.id) {
                        $0.asset?.field = field
                        if !field.isGaugeHand { $0.asset?.needleSweep = nil }
                    }
                }))
                if asset.field.isGaugeHand {
                    sweepEditor(Binding(get: { asset.needleSweep ?? NeedleSweep() }, set: { sweep in
                        studio.edit(e.id) { $0.asset?.needleSweep = sweep }
                    }))
                }
                if asset.field == .secondHand && !e.onlyAmbient { motionPicker(e) }
            }
        }
        if studio.face.spatialStrength != nil && e.canFollowBackdrop {
            rule
            if e.canUseSpatialPlane {
                spatialPlanePicker("Plan de profondeur", layer(e, \.spatialPlane))
                    .help("Les images d’un même plan bougent ensemble.")
            }
            toggle("Lier au fond", Binding(get: { e.spatialPlane == .back }, set: { enabled in
                studio.change { face in
                    guard let index = face.layers.firstIndex(where: { $0.id == e.id }) else { return }
                    face.layers[index].spatialPlane = enabled ? .back : nil
                    if enabled { face.spatialBackdrop = .back }
                }
            })).help("Ce calque suit le mouvement du fond quand tu inclines le poignet.")
        }
        if e.supportsBluetoothAppearance {
            rule
            bluetoothAppearanceEditor(e)
        }
        if !e.onlyAmbient {
            if e.canPulseHeart {
                toggle("Pulsation", Binding(
                    get: { e.pulseHeart == true },
                    set: { enabled in studio.edit(e.id) { $0.pulseHeart = enabled ? true : nil } }
                )).help("Animation décorative sur le cadran actif.")
            }
            rule
            shortcutPicker(e)
        }
        let field = e.asset?.field ?? e.source ?? e.kind.field
        let sky = field == .weatherIcon || field == .weatherCode
        let degrees = e.kind == .weather || field == .temperature || e.gauge?.source == .temperature
        if sky || degrees {
            rule
            heading("Simulation météo")
            if sky {
                Picker("Ciel", selection: $studio.weatherSample.code) {
                    ForEach(WeatherSample.conditions, id: \.code) { option in
                        Label(option.title, systemImage: WeatherSample.symbol(option.code)).tag(option.code)
                    }
                }
            }
            if degrees {
                let minimum = e.asset?.pngs.count == 10 ? 0 : -60
                HStack {
                    Text("Température").foregroundStyle(muted)
                    Spacer()
                    Text("\(studio.weatherSample.temperature) °C").monospacedDigit()
                    Stepper("Température en degrés Celsius", value: $studio.weatherSample.temperature,
                            in: minimum...60).labelsHidden().fixedSize()
                }
            }
            Text("Ces valeurs servent à l’aperçu. Sur la montre, Mi Fitness fournit la météo locale.")
                .font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
        }
        if !e.isShortcutRegion && e.kind != .second && e.asset?.field != .smallSeconds {
            rule
            toggle("Visible en veille", Binding(get: { e.ambient }, set: { enabled in
                studio.edit(e.id) {
                    $0.ambient = enabled
                    if !enabled { $0.onlyAmbient = false }
                }
            }))
            if e.ambient {
                if e.asset?.field == .secondHand { ambientSecondPicker(e, canHide: false) }
                toggle("Uniquement en veille", layer(e, \.onlyAmbient))
            }
        }
        rule
        HStack(spacing: 8) {
            action("Dupliquer", icon: "plus.square.on.square", perform: studio.copySelected)
                .disabled(studio.face.layers.count >= 128)
            action("Supprimer", icon: "trash", perform: studio.removeSelected)
                .foregroundStyle(Color(red: 1, green: 0.5, blue: 0.48))
        }
    }

    private func spatialPlanePicker(_ title: String, _ plane: Binding<SpatialPlane?>,
                                    choices: [SpatialPlane] = SpatialPlane.allCases) -> some View {
        Picker(title, selection: Binding(
            get: { plane.wrappedValue ?? .fixed },
            set: { plane.wrappedValue = $0 == .fixed ? nil : $0 }
        )) {
            ForEach(choices, id: \.self) { choice in
                Text(choice.title).tag(choice)
            }
        }
    }

    @ViewBuilder private func bluetoothAppearanceEditor(_ element: Element) -> some View {
        let nativeBluetooth = element.kind == .bluetooth || element.asset?.field == .bluetooth
        let appearance = layer(element, \.bluetoothAppearance)
        if !nativeBluetooth {
            toggle("Selon la connexion Bluetooth", Binding(
                get: { appearance.wrappedValue != nil },
                set: { enabled in
                    appearance.wrappedValue = enabled ? (appearance.wrappedValue ?? BluetoothAppearance()) : nil
                }
            ))
        }
        if nativeBluetooth || appearance.wrappedValue != nil {
            let state: BluetoothAppearance.State = studio.bluetoothConnected ? .connected : .disconnected
            let variant = Binding(get: { (appearance.wrappedValue ?? BluetoothAppearance())[state] }, set: { updated in
                var options = appearance.wrappedValue ?? BluetoothAppearance()
                options[state] = updated
                appearance.wrappedValue = nativeBluetooth && options == BluetoothAppearance() ? nil : options
            })
            let originalTint = element.assetTint ?? element.color
            VStack(alignment: .leading, spacing: 7) {
                Text("Aperçu Bluetooth").foregroundStyle(muted).accessibilityHidden(true)
                Picker("Aperçu Bluetooth", selection: $studio.bluetoothConnected) {
                    ForEach(BluetoothAppearance.State.allCases, id: \.isConnected) { state in
                        Text(state.title).tag(state.isConnected)
                    }
                }
                .labelsHidden().pickerStyle(.segmented).controlSize(.small)
                .accessibilityLabel("Aperçu Bluetooth")
                .help("Choisis l’état à modifier et à afficher sur le Mac. La montre suit sa connexion Bluetooth.")
            }
            toggle("Couleur personnalisée", Binding(
                get: { variant.wrappedValue.tint != nil },
                set: { enabled in
                    variant.wrappedValue.tint = enabled ? (variant.wrappedValue.tint ?? originalTint) : nil
                }
            ))
            if variant.wrappedValue.tint != nil {
                swatches("Couleur de cet état", Binding(get: { variant.wrappedValue.tint ?? originalTint },
                                                        set: { variant.wrappedValue.tint = $0 }),
                         [0xF5F4F0, 0xFF6036, 0xFFBE45, 0xC6FA58, 0x4DE0AC, 0x66B6FF, 0xAC88FF])
            }
            HStack(spacing: 8) {
                let hasImage = variant.wrappedValue.image != nil
                action(hasImage ? "Changer l’image…" : "Choisir une image…", icon: "photo") {
                    studio.chooseBluetoothImage(for: element.id, state: state)
                }.help("Choisir l’image affichée pour cet état Bluetooth")
                if hasImage {
                    Button { variant.wrappedValue.image = nil } label: {
                        Image(systemName: "xmark").frame(width: 32, height: 32).background(well, in: .rect(cornerRadius: 7))
                    }
                    .accessibilityLabel("Rétablir l’image d’origine")
                    .help("Rétablir l’image d’origine pour cet état Bluetooth")
                }
            }
        }
    }

    private func shortcutPicker(_ element: Element) -> some View {
        let help = switch element.shortcut {
        case .heartRate:
            "Ce calque ouvre Fréquence cardiaque sur la montre. Lance la mesure dans cette app."
        case .weather:
            "Ce calque ouvre Météo sur la montre. Mi Fitness fournit les données météo."
        default:
            "Sur le cadran actif de la montre, touche ce calque pour ouvrir l’app choisie."
        }
        return VStack(alignment: .leading, spacing: 6) {
            Text("Au toucher").foregroundStyle(muted).accessibilityHidden(true)
            Picker("Au toucher", selection: layer(element, \.shortcut)) {
                Text("Aucune action").tag(WatchShortcut?.none)
                ForEach(WatchShortcut.allCases, id: \.self) { shortcut in
                    Label("Ouvrir \(shortcut.title)", systemImage: shortcut.symbol).tag(Optional(shortcut))
                }
            }
            .labelsHidden()
            .accessibilityLabel("Au toucher")
            .help(help)
        }
    }

    private func gaugeEditor(_ e: Element, _ current: Gauge) -> some View {
        let storedGauge = layer(e, \.gauge)
        let gauge = Binding(get: { storedGauge.wrappedValue ?? current },
                            set: { storedGauge.wrappedValue = $0 })
        let defaultTrack = 0x30353D
        let track = Binding(get: { gauge.wrappedValue.track ?? defaultTrack },
                            set: { gauge.wrappedValue.track = $0 })
        let range = current.source.range
        let unit = switch current.source {
        case .temperature: "°C"
        case .heart: "bpm"
        default: "%"
        }
        return VStack(alignment: .leading, spacing: 15) {
            rule
            heading("Jauge")
            Picker("Donnée", selection: gauge.source) {
                ForEach(GaugeSource.allCases, id: \.self) { source in
                    Text(source.title).tag(source)
                }
            }.help("La jauge couvre les valeurs de \(range.lowerBound) à \(range.upperBound) \(unit).")
            Picker("Forme", selection: gauge.shape) {
                ForEach(Gauge.Shape.allCases, id: \.self) { shape in
                    Text(shape.title).tag(shape)
                }
            }
            pixelSlider(current.shape.isRectangular ? "Largeur" : "Diamètre", layer(e, \.size), e.limits)
            if current.shape.isRectangular {
                pixelSlider("Hauteur", gauge.height, Gauge.heightRange)
            }
            Picker("Remplissage", selection: gauge.fill) {
                ForEach(Gauge.Fill.allCases, id: \.self) { fill in
                    Text(fill.title).tag(fill)
                }
            }
            if current.fill == .outline {
                let maximum = min(Gauge.strokeRange.upperBound, (min(e.size, current.height(for: e.size)) - 1) / 2)
                let stroke = Binding(get: { min(gauge.wrappedValue.stroke, maximum) },
                                     set: { gauge.wrappedValue.stroke = $0 })
                pixelSlider("Épaisseur", stroke, Gauge.strokeRange.lowerBound...maximum)
            }
            swatches("Couleur de la progression", layer(e, \.color),
                     [0xF5F4F0, 0xFF6036, 0xFFBE45, 0xC6FA58, 0x4DE0AC, 0x66B6FF, 0xAC88FF])
            toggle("Fond coloré", Binding(get: { gauge.wrappedValue.track != nil },
                                          set: { gauge.wrappedValue.track = $0 ? defaultTrack : nil }))
            if current.track != nil {
                swatches("Couleur du fond", track,
                         [defaultTrack, 0x111113, 0x567085, 0x684D59, 0x315A47, 0xF5F4F0])
            }
        }
    }

    @ViewBuilder private func handEditor(_ e: Element, part: HandPart) -> some View {
        let index = part.rawValue
        let style = Binding<HandStyle>(get: {
            (studio.face.layers.first { $0.id == e.id } ?? e).resolvedHands[index]
        }, set: { updated in
            studio.edit(e.id) { item in
                var styles = item.resolvedHands
                styles[index] = updated
                item.handStyles = styles
            }
        })
        let value = style.wrappedValue
        let function = value.function ?? part.field
        let color = Binding<Int>(get: { style.wrappedValue.ink ?? (part == .second ? studio.face.accent : e.color) },
                                 set: { style.wrappedValue.ink = $0 })
        let thickness = Binding<Double>(get: { Double(style.wrappedValue.thickness ?? part.width(for: e.size)) },
                                        set: { style.wrappedValue.thickness = Int($0.rounded()) })
        Picker("Aiguille", selection: $selectedHand) {
            ForEach(HandPart.allCases, id: \.self) { hand in Text("Aiguille \(hand.rawValue + 1)") }
        }
        .labelsHidden().pickerStyle(.segmented).controlSize(.small)
        if part == .second {
            toggle("Afficher l’aiguille 3", layer(e, \.secondsHand))
        }
        functionPicker(Binding(get: { style.wrappedValue.function ?? part.field }, set: { field in
            var updated = style.wrappedValue
            updated.function = field == part.field ? nil : field
            if !field.isGaugeHand { updated.needleSweep = nil }
            style.wrappedValue = updated
        }))
        if function.isGaugeHand {
            sweepEditor(Binding(get: { style.wrappedValue.needleSweep ?? NeedleSweep() }, set: { sweep in
                style.wrappedValue.needleSweep = sweep
            }))
        }
        if function == .secondHand && (part != .second || e.secondsHand) {
            ambientSecondPicker(e, canHide: true)
            if !e.onlyAmbient { motionPicker(e) }
        }
        if value.png == nil {
            Picker("Forme", selection: style.shape) {
                ForEach(HandStyle.Shape.allCases, id: \.self) { Text($0.rawValue) }
            }
        } else {
            slider("Pivot horizontal", style.pivotX, 0...1)
            slider("Pivot vertical", style.pivotY, 0...1)
            toggle("Teinter l’image", Binding(get: { value.ink != nil }, set: { tint in
                style.wrappedValue.ink = tint ? color.wrappedValue : nil
            }))
        }
        slider("Longueur", style.length, 0.15...1)
        slider("Épaisseur", thickness, 1...42, pixels: true)
        if value.png == nil || value.ink != nil {
            swatches("Couleur", color, [0xF5F4F0, 0xFF6036, 0xFFBE45, 0xC6FA58, 0x4DE0AC, 0x66B6FF, 0xAC88FF])
        }
        action(value.png == nil ? "Importer une aiguille PNG" : "Remplacer l’aiguille PNG", icon: "photo") {
            do {
                guard let image = try HandStyle.chooseImage() else { return }
                let normalized = Renderer.image(image.width, image.height) { c in
                    Renderer.draw(image, at: CGRect(x: 0, y: 0, width: image.width, height: image.height), in: c)
                }
                var updated = value
                updated.png = Renderer.png(normalized)
                updated.ink = nil
                updated.pivotX = 0.5
                updated.pivotY = 0.86
                let length = Double(e.size / 2) * value.length
                let width = length * Double(image.width) / Double(image.height)
                updated.thickness = min(42, max(1, Int(width.rounded())))
                guard updated.valid else { throw CocoaError(.fileReadCorruptFile) }
                style.wrappedValue = updated
            } catch {
                studio.error = "Impossible d’importer cette aiguille. Choisissez une image PNG valide."
            }
        }
        Button("Réinitialiser cette aiguille") {
            var original = e
            original.handStyles = nil
            style.wrappedValue = original.resolvedHands[index]
        }.foregroundStyle(muted)
    }

    private func functionPicker(_ function: Binding<Field>) -> some View {
        Picker("Fonction", selection: function) {
            ForEach(Field.allCases.filter(\.isHand), id: \.self) { field in
                let title = switch field {
                case .hourHand: "Heures"
                case .minuteHand: "Minutes"
                case .secondHand: "Secondes"
                default: field.title
                }
                Text(title).tag(field)
            }
        }
    }

    private func sweepEditor(_ sweep: Binding<NeedleSweep>) -> some View {
        func angle(_ title: String, _ key: WritableKeyPath<NeedleSweep, Int>,
                   _ range: ClosedRange<Double>, help: String) -> some View {
            let value = Binding<Double>(get: { Double(sweep.wrappedValue[keyPath: key]) / 10 }, set: { degrees in
                guard degrees.isFinite else { return }
                let tenths = min(range.upperBound, max(range.lowerBound, degrees * 10))
                sweep.wrappedValue[keyPath: key] = Int(tenths.rounded())
            })
            return HStack {
                Text(title).foregroundStyle(muted)
                Spacer()
                TextField(title, value: value, format: .number.precision(.fractionLength(0...1)))
                    .textFieldStyle(.roundedBorder).monospacedDigit()
                    .multilineTextAlignment(.trailing).frame(width: 64)
                Text("°")
            }.help(help)
        }
        return VStack(spacing: 6) {
            angle("Départ à 0 %", \.start, Double(Int16.min)...Double(Int16.max), help: "0° pointe vers midi. Les angles augmentent dans le sens horaire.")
            angle("Amplitude", \.travel, 1...Double(UInt16.max), help: "Angle parcouru entre 0 % et 100 %.")
        }
    }

    private func ambientSecondPicker(_ element: Element, canHide: Bool) -> some View {
        let selection = Binding<SecondHandInAmbient?>(
            get: {
                if !canHide { return element.ambientSecondHand ?? .fixed }
                return element.ambient ? element.ambientSecondHand : nil
            },
            set: { mode in
                studio.edit(element.id) {
                    $0.ambientSecondHand = mode
                    if mode != nil { $0.ambient = true }
                }
            }
        )
        return Picker("Trotteuse en veille", selection: selection) {
            if canHide { Text("Masquée").tag(SecondHandInAmbient?.none) }
            ForEach(SecondHandInAmbient.allCases, id: \.self) { mode in
                Text(mode.title).tag(Optional(mode))
            }
        }
        .help("Le mode Par seconde s’anime sur le Mac. La cadence en veille dépend de la montre.")
    }

    @ViewBuilder private func handShadowToggle(_ element: Element) -> some View {
        if !element.onlyAmbient {
            toggle("Ombre portée", Binding(
                get: { element.handShadow == true },
                set: { enabled in studio.edit(element.id) { $0.handShadow = enabled ? true : nil } }
            ))
            .help("Sur le cadran actif, l’ombre garde la même direction quand l’aiguille tourne.")
            if element.handShadow == true {
                let distance = layer(element, \.handShadowDistance)
                pixelSlider("Distance de l’ombre", Binding(
                    get: { distance.wrappedValue ?? 5 },
                    set: { distance.wrappedValue = $0 == 5 ? nil : $0 }
                ), 1...18)
            }
        }
    }

    private func motionPicker(_ element: Element) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Mouvement").foregroundStyle(muted)
            Picker("Mouvement de la trotteuse", selection: Binding(
                get: { element.smoothSeconds },
                set: { continuous in
                    studio.edit(element.id) { $0.smoothSeconds = continuous }
                    studio.ambient = false
                }
            )) {
                Text("Par seconde").tag(false)
                Text("Continu").tag(true)
            }
            .labelsHidden().pickerStyle(.segmented)
            .help("Le mouvement continu s’applique au cadran actif. L’animation en veille se règle séparément.")
        }
    }

    private func coordinate(_ axis: String, _ value: Binding<Int>, center: Int, icon: String, signed: Bool = false) -> some View {
        HStack(spacing: 6) {
            Text(axis).foregroundStyle(muted)
            TextField(axis, value: value, formatter: signed ? PointFormatter.offset : PointFormatter.shared)
                .textFieldStyle(.plain).monospacedDigit().frame(minWidth: 29)
            Button { value.wrappedValue = center } label: {
                Image(systemName: icon).foregroundStyle(muted).frame(width: 18, height: 22)
            }.help(axis == "X" ? "Centrer horizontalement" : "Centrer verticalement")
        }
        .padding(.horizontal, 9).frame(height: 32).background(well, in: .rect(cornerRadius: 7))
    }

    private func action(_ title: String, icon: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(title).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 32)
            .background(well, in: .rect(cornerRadius: 7))
            .contentShape(Rectangle())
        }
    }

    private func toggle(_ title: String, _ value: Binding<Bool>) -> some View {
        HStack {
            Text(title)
            Spacer()
            Toggle(title, isOn: value).labelsHidden().controlSize(.small)
        }
    }

    private func fontMenu(_ font: Typeface?, change: @escaping (Typeface) -> Void) -> some View {
        HStack {
            Text("Police").foregroundStyle(muted)
            Spacer()
            Menu {
                ForEach(Typeface.allCases, id: \.self) { choice in
                    Button { change(choice) } label: {
                        if choice == font { Label(choice.rawValue, systemImage: "checkmark") }
                        else { Text(choice.rawValue) }
                    }
                }
            } label: {
                HStack {
                    Text(font?.rawValue ?? "Mixte")
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 10)).foregroundStyle(muted)
                }
                .padding(.horizontal, 10).frame(width: 140, height: 30)
                .background(well, in: .rect(cornerRadius: 7))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden)
            .padding(.horizontal, 10).frame(width: 140, height: 30)
            .background(well, in: .rect(cornerRadius: 7))
        }
    }

    private func slider(_ label: String, _ value: Binding<Double>, _ range: ClosedRange<Double>,
                        pixels: Bool = false, degrees: Bool = false) -> some View {
        VStack(spacing: 5) {
            HStack {
                Text(label).foregroundStyle(muted)
                Spacer()
                let n = Int((value.wrappedValue * (pixels || degrees ? 1 : 100)).rounded())
                Text(degrees ? "\(n)°" : pixels ? "\(n) px" : "\(n) %").monospacedDigit()
            }
            Slider(value: value, in: range) { editing in
                if editing { studio.begin() } else { studio.end() }
            }
            .controlSize(.small)
            .accessibilityLabel(label)
        }
    }

    private func pixelSlider(_ label: String, _ value: Binding<Int>, _ range: ClosedRange<Int>) -> some View {
        let pixels = Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0.rounded()) })
        return slider(label, pixels, Double(range.lowerBound)...Double(range.upperBound), pixels: true)
    }

    private var backgroundZoom: some View {
        let percent = Binding<Double>(get: { studio.face.photoScale * 100 }, set: { value in
            studio.change { $0.zoomBackground(to: value / 100) }
        })
        let zoom = Binding<Double>(get: { log2(studio.face.photoScale) }, set: { value in
            studio.change { $0.zoomBackground(to: exp2(value)) }
        })
        let limits = Face.backgroundZoomRange
        return VStack(spacing: 5) {
            HStack {
                Text("Zoom du fond").foregroundStyle(muted)
                Spacer()
                TextField("Zoom du fond en pourcentage", value: percent,
                          format: .number.precision(.fractionLength(0...1)))
                    .textFieldStyle(.roundedBorder).monospacedDigit()
                    .multilineTextAlignment(.trailing).frame(width: 78)
                Text("%")
            }
            Slider(value: zoom, in: log2(limits.lowerBound)...log2(limits.upperBound)) { active in
                if active { studio.begin() } else { studio.end() }
            }
            .controlSize(.small)
            .accessibilityLabel("Zoom du fond")
            .accessibilityValue("\(Int(percent.wrappedValue.rounded())) %")
        }
    }

    private func backgroundDimension(_ title: String, base: Double, vertical: Bool) -> some View {
        let pixels = Binding<Int>(get: {
            let scale = vertical ? studio.face.photoVerticalScale : studio.face.photoScale
            return Int((scale * base).rounded())
        }, set: { value in
            studio.change { $0.resizeBackground(to: Double(value) / base, vertical: vertical) }
        })
        return VStack(alignment: .leading, spacing: 5) {
            Text(title).foregroundStyle(muted)
            HStack(spacing: 4) {
                TextField("\(title) du fond en pixels", value: pixels, format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder).monospacedDigit()
                    .multilineTextAlignment(.trailing)
                Text("px")
            }
        }
    }

    private func swatches(_ label: String, _ value: Binding<Int>, _ options: [Int]) -> some View {
        let custom = Binding<Color>(get: { Color(cgColor: value.wrappedValue.rgb()) }, set: { picked in
            guard let c = NSColor(picked).usingColorSpace(.sRGB) else { return }
            func byte(_ component: CGFloat) -> Int { min(255, max(0, Int((component * 255).rounded()))) }
            value.wrappedValue = byte(c.redComponent) << 16 | byte(c.greenComponent) << 8 | byte(c.blueComponent)
        })
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(label).foregroundStyle(muted)
                Spacer()
                Text(String(format: "#%06X", value.wrappedValue & 0xFFFFFF))
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(muted)
            }
            HStack(spacing: 0) {
                ForEach(options, id: \.self) { rgb in
                    Button { value.wrappedValue = rgb } label: {
                        Circle().fill(Color(cgColor: rgb.rgb()))
                            .overlay(Circle().strokeBorder(.white.opacity(0.16), lineWidth: 1))
                            .frame(width: 20, height: 20)
                            .overlay(Circle().stroke(value.wrappedValue == rgb ? .white : .clear, lineWidth: 1.5)
                                .frame(width: 25, height: 25))
                            .frame(width: 25, height: 26).contentShape(Rectangle())
                    }
                    .accessibilityLabel(label + String(format: " #%06X", rgb))
                    .accessibilityAddTraits(value.wrappedValue == rgb ? .isSelected : [])
                    Spacer(minLength: 0)
                }
                ColorPicker(label, selection: custom, supportsOpacity: false)
                    .labelsHidden().frame(width: 25, height: 26).clipped().contentShape(Rectangle()).opacity(0.03)
                    .overlay {
                        Circle().fill(AngularGradient(colors: [.red,.yellow,.green,.cyan,.blue,.purple,.red], center: .center))
                            .frame(width: 21, height: 21)
                            .overlay(Circle().fill(options.contains(value.wrappedValue) ? well : custom.wrappedValue)
                                .frame(width: 14, height: 14))
                            .allowsHitTesting(false)
                    }
                    .help("Choisir une couleur personnalisée")
            }
        }
    }
}

private extension Element {
    var hasFont: Bool {
        asset == nil && kind != .gauge && kind != .weatherIcon && kind != .hands && kind != .charging && kind != .bluetooth && source?.frames != 2
    }
}

private enum PointFormatter {
    static let offset: NumberFormatter = {
        let format = NumberFormatter()
        format.allowsFloats = false
        format.minimum = NSNumber(value: -BackgroundPlacement.offsetLimit)
        format.maximum = NSNumber(value: BackgroundPlacement.offsetLimit)
        return format
    }()
    static let shared: NumberFormatter = {
        let format = NumberFormatter()
        format.allowsFloats = false
        format.minimum = 0
        format.maximum = 514
        return format
    }()
}
