import SwiftUI
import UniformTypeIdentifiers

struct StoreGallery: View {
    let openCopy: (Data, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var choices: [XiaomiFace] = []
    @State private var selectedID: String?
    @State private var query = ""
    @State private var message: String?
    @State private var operation = Operation.browse
    @State private var request = UUID()
    @State private var busy = true
    @State private var previews = [String: NSImage]()

    private enum Operation {
        case browse, find(String), similar(XiaomiFace), edit(XiaomiFace), save(XiaomiFace)
    }

    private var filtered: [XiaomiFace] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? choices : choices.filter { $0.name.localizedCaseInsensitiveContains(term) || $0.id.contains(term) }
    }
    private var selection: XiaomiFace? { filtered.first { $0.id == selectedID } ?? filtered.first }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Store Xiaomi").font(.title2.bold())
                    Text("Redmi Watch 6  ·  Sélection accessible sans compte")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("Fermer") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(20)
            Divider()
            HStack(spacing: 0) {
                VStack(spacing: 12) {
                    HStack {
                        TextField("Filtrer par nom ou saisir un identifiant Xiaomi", text: $query)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { search() }
                        Button("Rechercher") { search() }.disabled(busy || query.isEmpty)
                        Button { perform(.browse) } label: { Image(systemName: "arrow.clockwise") }
                            .disabled(busy).help("Actualiser la sélection")
                    }
                    if filtered.isEmpty {
                        Spacer()
                        if !busy {
                            Text(choices.isEmpty ? "Aucun cadran chargé" : "Aucun résultat dans cette sélection")
                                .font(.headline)
                            Button(choices.isEmpty ? "Réessayer" : "Voir toute la sélection") {
                                query = ""
                                if choices.isEmpty { perform(.browse) }
                            }
                        }
                        Spacer()
                    } else {
                        ScrollView {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 14) {
                                ForEach(filtered) { item in
                                    Button { selectedID = item.id } label: {
                                        VStack(spacing: 8) {
                                            preview(item, width: 111)
                                            Text(item.name).lineLimit(1).font(.system(size: 12, weight: .medium))
                                        }
                                        .padding(.vertical, 10).frame(maxWidth: .infinity)
                                        .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 13))
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 13)
                                                .stroke(selection?.id == item.id ? Color.orange : .clear, lineWidth: 2)
                                        }
                                        .padding(2).contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                }
                            }.padding(.trailing, 6)
                        }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(16)
                Divider()
                VStack(spacing: 12) {
                    if let item = selection {
                        preview(item, width: 174)
                        Text(item.name).font(.headline).multilineTextAlignment(.center).lineLimit(2)
                        Text(item.id).font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled).foregroundStyle(.secondary)
                        Button { perform(.edit(item)) } label: {
                            Label("Modifier une copie", systemImage: "square.and.pencil").frame(maxWidth: .infinity)
                        }.controlSize(.large).buttonStyle(.borderedProminent).tint(.orange)
                        Button("Cadrans similaires") { perform(.similar(item)) }
                        Button("Enregistrer l’original…") { perform(.save(item)) }
                        Text("Les calques compatibles restent modifiables. Certains effets ou raccourcis peuvent être absents.")
                            .foregroundStyle(.secondary).font(.caption).fixedSize(horizontal: false, vertical: true)
                    }
                }.disabled(busy).frame(width: 212).padding(.horizontal, 18)
            }
            Divider()
            HStack {
                Text(message ?? "Pour retrouver un autre cadran, saisis son identifiant numérique.")
                    .foregroundStyle(message == nil ? Color.secondary : Color.orange).lineLimit(2)
                Spacer()
                Text("\(filtered.count) / \(choices.count)").monospacedDigit().foregroundStyle(.secondary)
            }.font(.callout).padding(.horizontal, 18).frame(height: 44)
        }
        .frame(width: 780, height: 600)
        .background(Color(cgColor: 0x1D1D20.rgb()))
        .task(id: request) { await execute() }
        .onChange(of: query) { _, _ in message = nil }
    }

    private func preview(_ item: XiaomiFace, width: CGFloat) -> some View {
        ZStack {
            Color.black
            if let image = previews[item.id] {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "applewatch").font(.largeTitle).foregroundStyle(.secondary)
            }
        }
        .frame(width: width, height: width * 514 / 432)
        .clipShape(RoundedRectangle(cornerRadius: width * 0.23))
        .task(id: item.icon) {
            guard previews[item.id] == nil,
                  let data = try? await XiaomiStore.preview(item),
                  !Task.isCancelled, let image = NSImage(data: data) else { return }
            previews[item.id] = image
        }
    }

    private func search() {
        guard !busy else { return }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !term.isEmpty && term.allSatisfy(\.isNumber) { perform(.find(term)) }
        else { selectedID = filtered.first?.id }
    }

    private func perform(_ action: Operation) {
        busy = true
        operation = action
        request = UUID()
    }

    @MainActor private func execute() async {
        let token = request
        message = nil
        defer { if token == request { busy = false } }
        do {
            switch operation {
            case .browse, .find, .similar:
                let id: String?
                switch operation {
                case .find(let number): id = number
                case .similar(let item): id = item.id
                default: id = nil
                }
                let results = try await XiaomiStore.browse(id: id)
                try Task.checkCancellation()
                let ids = Set(results.map(\.id))
                choices = results + choices.filter { !ids.contains($0.id) }
                selectedID = results.first?.id
                query = ""
            case .edit(let item), .save(let item):
                let bytes = try await XiaomiStore.download(item)
                try Task.checkCancellation()
                if case .edit = operation {
                    openCopy(bytes, item.name)
                } else {
                    let panel = NSSavePanel()
                    panel.nameFieldStringValue = item.name.replacingOccurrences(of: "/", with: "-") + ".face"
                    panel.allowedContentTypes = [UTType(filenameExtension: "face") ?? .data]
                    if panel.runModal() == .OK, let url = panel.url {
                        try bytes.write(to: url, options: .atomic)
                        message = "L’original a été enregistré."
                    }
                }
            }
        } catch {
            if !Task.isCancelled { message = error.localizedDescription }
        }
    }
}
