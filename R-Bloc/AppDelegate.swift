import Cocoa

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation {
    private(set) static var shared: AppDelegate!

    private(set) var controllers: [EditorWindowController] = []
    private let session: SessionStore
    private let recentMenu = NSMenu(title: "Ouvrir un fichier récent")

    init(sessionDirectory: URL = SessionStore.defaultDirectory) {
        session = SessionStore(directory: sessionDirectory)
        super.init()
        AppDelegate.shared = self
    }

    // MARK: Cycle de vie

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        NSApp.mainMenu = buildMenu()
        // Restauré ici car `application(_:open:)` arrive avant la fin du lancement.
        restoreSession()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        session.save(controllers)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        frontController.open(urls)
        frontController.window?.makeKeyAndOrderFront(nil)
    }

    private func restoreSession() {
        for state in session.load() {
            let controller = makeController(frame: state.frame)
            controller.addRestoredTabs(state.documents, selected: state.selected)
            controller.showWindow(nil)
        }
        if controllers.isEmpty {
            newWindow(nil)
        }
    }

    // MARK: Fenêtres

    func makeController(frame: NSRect? = nil) -> EditorWindowController {
        let controller = EditorWindowController(frame: frame)
        controllers.append(controller)
        return controller
    }

    func controllerDidClose(_ controller: EditorWindowController) {
        controllers.removeAll { $0 === controller }
        scheduleSessionSave()
    }

    private var frontController: EditorWindowController {
        if let controller = NSApp.keyWindow?.windowController as? EditorWindowController { return controller }
        for window in NSApp.orderedWindows {
            if let controller = window.windowController as? EditorWindowController { return controller }
        }
        return controllers.first ?? createBlankWindow()
    }

    @discardableResult
    private func createBlankWindow() -> EditorWindowController {
        let origin = NSApp.keyWindow?.frame
        let controller = makeController(frame: origin?.offsetBy(dx: 30, dy: -30))
        controller.addTab(TextDocument())
        controller.showWindow(nil)
        return controller
    }

    func findOpenDocument(_ url: URL) -> (EditorWindowController, TextDocument)? {
        let wanted = url.standardizedFileURL.resolvingSymlinksInPath().path
        for controller in controllers {
            for doc in controller.tabs where doc.fileURL?.standardizedFileURL.resolvingSymlinksInPath().path == wanted {
                return (controller, doc)
            }
        }
        return nil
    }

    func scheduleSessionSave() {
        session.scheduleSave { [weak self] in self?.controllers ?? [] }
    }

    // MARK: Actions de l'application

    @objc func newWindow(_ sender: Any?) {
        createBlankWindow()
    }

    @objc func toggleWordWrap(_ sender: Any?) {
        Preferences.shared.wordWrap.toggle()
    }

    @objc func toggleStatusBar(_ sender: Any?) {
        Preferences.shared.showStatusBar.toggle()
    }

    @objc func textZoomIn(_ sender: Any?) { Preferences.shared.zoom += 10 }
    @objc func textZoomOut(_ sender: Any?) { Preferences.shared.zoom -= 10 }
    @objc func textZoomReset(_ sender: Any?) { Preferences.shared.zoom = 100 }

    @objc private func openRecent(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        application(NSApp, open: [url])
    }

    @objc private func clearRecents(_ sender: Any?) {
        Preferences.shared.clearRecents()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(toggleWordWrap(_:)):
            menuItem.state = Preferences.shared.wordWrap ? .on : .off
        case #selector(toggleStatusBar(_:)):
            menuItem.state = Preferences.shared.showStatusBar ? .on : .off
        default:
            break
        }
        return true
    }

    /// La liste des fichiers récents est reconstruite à chaque ouverture du sous-menu.
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === recentMenu else { return }
        menu.removeAllItems()
        let recents = Preferences.shared.recentFiles
        for url in recents {
            let item = NSMenuItem(title: url.lastPathComponent, action: #selector(openRecent(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = url
            item.toolTip = url.path
            menu.addItem(item)
        }
        if !recents.isEmpty { menu.addItem(.separator()) }
        let clear = NSMenuItem(title: "Effacer le menu", action: recents.isEmpty ? nil : #selector(clearRecents(_:)), keyEquivalent: "")
        clear.target = self
        menu.addItem(clear)
    }

    // MARK: Menus

    private func item(_ title: String, _ action: String, _ key: String = "",
                      _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: Selector((action)), keyEquivalent: key)
        if !key.isEmpty { i.keyEquivalentModifierMask = mods }
        return i
    }

    private func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let menu = NSMenu(title: title)
        items.forEach { menu.addItem($0) }
        let holder = NSMenuItem()
        holder.submenu = menu
        return holder
    }

    private func buildMenu() -> NSMenu {
        let name = "R-Bloc"
        let main = NSMenu()

        main.addItem(submenu(name, [
            item("À propos de \(name)", "orderFrontStandardAboutPanel:"),
            .separator(),
            item("Masquer \(name)", "hide:", "h"),
            item("Masquer les autres", "hideOtherApplications:", "h", [.command, .option]),
            item("Tout afficher", "unhideAllApplications:"),
            .separator(),
            item("Quitter \(name)", "terminate:", "q"),
        ]))

        recentMenu.delegate = self
        let recents = NSMenuItem(title: recentMenu.title, action: nil, keyEquivalent: "")
        recents.submenu = recentMenu

        main.addItem(submenu("Fichier", [
            item("Nouvel onglet", "newTab:", "n"),
            hiddenShortcut("newTab:", "t"),
            item("Nouvelle fenêtre", "newWindow:", "n", [.command, .shift]),
            item("Ouvrir…", "openDocument:", "o"),
            recents,
            .separator(),
            item("Fermer l’onglet", "closeTab:", "w"),
            item("Fermer la fenêtre", "performClose:", "w", [.command, .shift]),
            item("Enregistrer", "saveDocument:", "s"),
            item("Enregistrer sous…", "saveDocumentAs:", "s", [.command, .shift]),
            item("Rétablir la version enregistrée", "revertDocumentToSaved:"),
            .separator(),
            item("Imprimer…", "printDocument:", "p"),
        ]))

        let find = item("Rechercher…", "performTextFinderAction:", "f")
        find.tag = NSTextFinder.Action.showFindInterface.rawValue
        let replace = item("Remplacer…", "performTextFinderAction:", "f", [.command, .option])
        replace.tag = NSTextFinder.Action.showReplaceInterface.rawValue
        let findNext = item("Rechercher le suivant", "performTextFinderAction:", "g")
        findNext.tag = NSTextFinder.Action.nextMatch.rawValue
        let findPrev = item("Rechercher le précédent", "performTextFinderAction:", "g", [.command, .shift])
        findPrev.tag = NSTextFinder.Action.previousMatch.rawValue

        main.addItem(submenu("Édition", [
            item("Annuler", "undo:", "z"),
            item("Rétablir", "redo:", "z", [.command, .shift]),
            .separator(),
            item("Couper", "cut:", "x"),
            item("Copier", "copy:", "c"),
            item("Coller", "paste:", "v"),
            item("Tout sélectionner", "selectAll:", "a"),
            .separator(),
            find, replace, findNext, findPrev,
            item("Atteindre la ligne…", "goToLine:", "l"),
        ]))

        main.addItem(submenu("Affichage", [
            item("Zoom avant", "textZoomIn:", "+"),
            hiddenShortcut("textZoomIn:", "="),
            item("Zoom arrière", "textZoomOut:", "-"),
            item("Taille réelle", "textZoomReset:", "0"),
            .separator(),
            item("Retour à la ligne automatique", "toggleWordWrap:"),
            item("Barre d’état", "toggleStatusBar:"),
            .separator(),
            item("Plein écran", "toggleFullScreen:", "f", [.command, .control]),
        ]))

        let tabNumbers: [NSMenuItem] = (1...9).map { number in
            let title = number == 9 ? "Dernier onglet" : "Onglet \(number)"
            let entry = item(title, "selectTabByNumber:", String(number))
            entry.tag = number
            return entry
        }
        let windowMenu = submenu("Fenêtre", [
            item("Placer dans le Dock", "performMiniaturize:", "m"),
            item("Agrandir", "performZoom:"),
            .separator(),
            item("Onglet suivant", "nextDocumentTab:", "\t", .control),
            item("Onglet précédent", "previousDocumentTab:", "\t", [.control, .shift]),
            .separator(),
        ] + tabNumbers + [.separator()])
        main.addItem(windowMenu)
        NSApp.windowsMenu = windowMenu.submenu

        return main
    }

    /// Raccourci supplémentaire qui n'encombre pas le menu.
    private func hiddenShortcut(_ action: String, _ key: String) -> NSMenuItem {
        let shortcut = item("", action, key)
        shortcut.isHidden = true
        shortcut.allowsKeyEquivalentWhenHidden = true
        return shortcut
    }
}
