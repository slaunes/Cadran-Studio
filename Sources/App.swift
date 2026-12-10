import SwiftUI

@main @MainActor
final class CadranApp: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    let studio = Studio()
    private var window: StudioWindow!
    static func main() {
        let app = NSApplication.shared
        let delegate = CadranApp()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        buildMenu()
        let available = NSScreen.main?.visibleFrame.size ?? CGSize(width:1280,height:800)
        let size = CGSize(width:min(1270, available.width-32),height:min(832, available.height-24))
        window = StudioWindow(contentRect: CGRect(origin:.zero,size:size),
                          styleMask:[.titled,.resizable,.miniaturizable,.closable,.fullSizeContentView],
                          backing:.buffered,defer:false)
        window.studio = studio
        window.title = "Cadran Studio"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        // AppKit would otherwise move the window during canvas drags.
        window.isMovableByWindowBackground = false
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width:965,height:620)
        window.backgroundColor = NSColor(cgColor: 0x1D1D20.rgb())
        window.delegate = self
        let hosting = NSHostingView(rootView: Editor(studio:studio).ignoresSafeArea().preferredColorScheme(.dark))
        hosting.sizingOptions = []
        window.contentView = hosting
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
    }

    func application(_ sender: NSApplication, open urls: [URL]) {
        if let first = urls.first { studio.load(first) }
        window?.makeKeyAndOrderFront(nil)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil)
        return true
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        NSApp.terminate(nil)
        return false
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        studio.safeToClose() ? .terminateNow : .terminateCancel
    }
    private func buildMenu() {
        let bar = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            let menu = NSMenu(title:title)
            item.submenu = menu
            bar.addItem(item)
            return menu
        }
        let app = menu("Cadran Studio")
        app.addItem(withTitle:"À propos de Cadran Studio",action:#selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent:"")
        app.addItem(.separator())
        app.addItem(withTitle:"Masquer Cadran Studio",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        app.addItem(withTitle:"Quitter Cadran Studio",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let file = menu("Fichier")
        func command(_ menu: NSMenu, _ title: String, _ key: String, _ selector: Selector) {
            menu.addItem(withTitle:title,action:selector,keyEquivalent:key).target = self
        }
        command(file,"Nouveau cadran","n",#selector(newProject))
        command(file,"Ouvrir un projet ou un cadran…","o",#selector(openProject))
        command(file,"Cadrans du Store Xiaomi…","K",#selector(showStore))
        command(file,"Enregistrer","s",#selector(saveProject))
        command(file,"Enregistrer sous…","S",#selector(saveAs))
        file.addItem(.separator())
        command(file,"Exporter le cadran…","e",#selector(exportWatch))
        command(file,"Exporter pour EasyFace…","E",#selector(exportEasy))
        command(file,"Envoyer à la montre…","u",#selector(send))
        file.addItem(.separator())
        file.addItem(withTitle:"Fermer",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        let edit = menu("Édition")
        command(edit,"Annuler","z",#selector(undoEdit))
        command(edit,"Rétablir","Z",#selector(redoEdit))
        edit.addItem(.separator())
        for (title,action,key) in [("Couper","cut:","x"),("Copier","copy:","c"),("Coller","paste:","v"),("Tout sélectionner","selectAll:","a")] {
            edit.addItem(withTitle:title,action:NSSelectorFromString(action),keyEquivalent:key)
        }
        command(edit,"Dupliquer le calque","d",#selector(duplicate))
        command(edit,"Supprimer le calque","\u{8}",#selector(remove))
        let view = menu("Présentation")
        command(view,"Afficher ou masquer la grille","g",#selector(toggleGrid))
        command(view,"Adapter le zoom","0",#selector(fit))
        command(view,"Aperçu en temps réel","p",#selector(play))
        view.addItem(withTitle:"Réduire",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        NSApp.mainMenu = bar
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(undoEdit) { return studio.canUndo }
        if item.action == #selector(redoEdit) { return studio.canRedo }
        if item.action == #selector(duplicate) || item.action == #selector(remove) {
            return studio.selected != nil && !(window?.firstResponder is NSTextView)
        }
        return true
    }
    @objc func newProject() { studio.replace(.preset(.sprint),url:nil) }
    @objc func showStore() { studio.showStore = true }
    @objc func openProject() { studio.open() }
    @objc func saveProject() { studio.save() }
    @objc func saveAs() { studio.save(as:true) }
    @objc func undoEdit() { studio.undo() }
    @objc func redoEdit() { studio.redo() }
    @objc func exportWatch() { studio.exportFace() }
    @objc func exportEasy() { studio.exportEasy() }
    @objc func send() { studio.showBluetooth = true }
    @objc func remove() { studio.removeSelected() }
    @objc func duplicate() { studio.copySelected() }
    @objc func toggleGrid() { studio.grid.toggle() }
    @objc func fit() { studio.zoom = 1 }
    @objc func play() { studio.previewing.toggle() }
}
