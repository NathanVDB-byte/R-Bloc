import Cocoa

/// Une fenêtre et ses onglets.
final class EditorWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation, TabBarDelegate {
    private(set) var tabs: [TextDocument] = []
    private(set) var current: TextDocument?

    private let tabBar = TabBarView()
    private let editorArea = NSView()
    private let statusBar = StatusBarView()
    private var statusHeight: NSLayoutConstraint!
    private var statusUpdatePending = false

    private var app: AppDelegate { AppDelegate.shared }

    init(frame: NSRect? = nil) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.tabbingMode = .disallowed
        window.isRestorable = false // La session est gérée par SessionStore.
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 420, height: 240)
        // Une barre d'outils vide centre les boutons de fenêtre dans la hauteur des onglets.
        window.toolbar = NSToolbar(identifier: "RBloc")
        window.toolbarStyle = .unifiedCompact
        window.titlebarSeparatorStyle = .none
        super.init(window: window)
        window.delegate = self
        buildContent(in: window)
        NotificationCenter.default.addObserver(self, selector: #selector(preferencesChanged),
                                               name: .preferencesDidChange, object: nil)
        if let frame = frame {
            window.setFrame(frame, display: false)
        } else {
            window.center()
        }
        applyStatusBarVisibility()
    }

    required init?(coder: NSCoder) { fatalError("non utilisé") }

    private func buildContent(in window: NSWindow) {
        let root = NSView()
        window.contentView = root
        tabBar.delegate = self
        for view in [tabBar, editorArea, statusBar] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        statusHeight = statusBar.heightAnchor.constraint(equalToConstant: StatusBarView.height)
        NSLayoutConstraint.activate([
            tabBar.topAnchor.constraint(equalTo: root.topAnchor),
            tabBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            tabBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            tabBar.heightAnchor.constraint(equalToConstant: TabBarView.height),
            editorArea.topAnchor.constraint(equalTo: tabBar.bottomAnchor),
            editorArea.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            editorArea.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            editorArea.bottomAnchor.constraint(equalTo: statusBar.topAnchor),
            statusBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            statusHeight,
        ])
        statusBar.onEncodingChange = { [weak self] value in
            guard let self = self, let doc = self.current else { return }
            doc.setEncoding(value)
            self.documentDidChange(doc)
        }
        statusBar.onLineEndingChange = { [weak self] value in
            guard let self = self, let doc = self.current else { return }
            doc.setLineEnding(value)
            self.documentDidChange(doc)
        }
    }

    // MARK: Gestion des onglets

    func addTab(_ doc: TextDocument, at index: Int? = nil, select shouldSelect: Bool = true) {
        doc.owner = self
        doc.applyPreferences()
        tabs.insert(doc, at: min(index ?? tabs.count, tabs.count))
        if shouldSelect || current == nil {
            select(doc)
        } else {
            refreshTabs()
        }
        app.scheduleSessionSave()
    }

    /// Installe les onglets de la session précédente ; seul l'onglet affiché est chargé.
    func addRestoredTabs(_ docs: [TextDocument], selected: TextDocument?) {
        docs.forEach { $0.owner = self }
        tabs = docs
        if let doc = selected ?? docs.first { select(doc) }
    }

    func select(_ doc: TextDocument) {
        if current !== doc {
            do {
                try doc.loadIfNeeded()
            } catch {
                return discardUnreadable(doc, error)
            }
            current?.scrollView.removeFromSuperview()
            current = doc
            doc.scrollView.frame = editorArea.bounds
            editorArea.addSubview(doc.scrollView)
            doc.applyPreferences()
            window?.makeFirstResponder(doc.textView)
            if doc.needsScrollToSelection {
                doc.needsScrollToSelection = false
                doc.textView.scrollRangeToVisible(doc.textView.selectedRange())
            }
            checkExternalChange(of: doc)
        }
        refreshTabs()
    }

    /// Onglet restauré dont le contenu n'est plus lisible (disque débranché, droits modifiés…).
    private func discardUnreadable(_ doc: TextDocument, _ error: Error) {
        showError("Impossible de rouvrir « \(doc.displayName) ».", error)
        if tabs.count == 1 { addTab(TextDocument()) }
        remove(doc)
        if current == nil, let first = tabs.first { select(first) }
    }

    /// Retire l'onglet sans confirmation. Sans onglet restant, la fenêtre se ferme.
    private func remove(_ doc: TextDocument) {
        guard let index = tabs.firstIndex(where: { $0 === doc }) else { return }
        tabs.remove(at: index)
        if doc.owner === self { doc.owner = nil }
        if current === doc {
            doc.scrollView.removeFromSuperview()
            current = nil
            if !tabs.isEmpty {
                select(tabs[min(index, tabs.count - 1)])
            }
        }
        if tabs.isEmpty {
            closeEmptyWindow()
        } else {
            refreshTabs()
        }
        app.scheduleSessionSave()
    }

    private func closeEmptyWindow() {
        if app.controllers.count > 1 {
            window?.close()
        } else {
            // Dernier onglet de la dernière fenêtre : l'application se ferme, comme le Bloc-notes.
            NSApp.terminate(nil)
        }
    }

    private func refreshTabs() {
        tabBar.reload(tabs: tabs, selected: current)
        refreshWindowState()
        setNeedsStatusUpdate()
    }

    private func refreshWindowState() {
        // Appelé à chaque frappe : on ne touche la fenêtre que si quelque chose a changé.
        guard let window = window else { return }
        let title = current?.displayName ?? "R-Bloc"
        if window.title != title { window.title = title }
        if window.representedURL != current?.fileURL { window.representedURL = current?.fileURL }
        let edited = current?.isDirty ?? false
        if window.isDocumentEdited != edited { window.isDocumentEdited = edited }
    }

    func documentDidChange(_ doc: TextDocument) {
        tabBar.refresh(doc)
        if doc === current {
            refreshWindowState()
            setNeedsStatusUpdate()
        }
        app.scheduleSessionSave()
    }

    // MARK: Barre d'état

    func setNeedsStatusUpdate() {
        guard !statusUpdatePending else { return }
        statusUpdatePending = true
        // Regroupe les mises à jour d'une saisie rapide.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.statusUpdatePending = false
            self?.updateStatus()
        }
    }

    private func updateStatus() {
        guard let doc = current, Preferences.shared.showStatusBar else { return }
        guard let text = doc.textView.textStorage?.mutableString else { return }
        let selection = doc.textView.selectedRange()
        let (line, column) = EditorWindowController.lineAndColumn(in: text, at: selection.location)
        // Le décompte exact des caractères visibles est trop coûteux à chaque frappe sur un gros fichier.
        let characters = text.length < 20_000 ? (text as String).count : text.length
        statusBar.update(line: line, column: column, selected: selection.length, characters: characters,
                         zoom: Preferences.shared.zoom, lineEnding: doc.lineEnding, encoding: doc.encoding)
    }

    static func lineAndColumn(in text: NSString, at location: Int) -> (line: Int, column: Int) {
        guard location > 0 else { return (1, 1) }
        let units = [unichar](unsafeUninitializedCapacity: location) { buffer, count in
            text.getCharacters(buffer.baseAddress!, range: NSRange(location: 0, length: location))
            count = location
        }
        var line = 1, lineStart = 0
        for (index, unit) in units.enumerated() where unit == 0x0A {
            line += 1
            lineStart = index + 1
        }
        return (line, location - lineStart + 1)
    }

    private func applyStatusBarVisibility() {
        let visible = Preferences.shared.showStatusBar
        statusBar.isHidden = !visible
        statusHeight.constant = visible ? StatusBarView.height : 0
    }

    @objc private func preferencesChanged() {
        tabs.forEach { $0.applyPreferences() }
        applyStatusBarVisibility()
        setNeedsStatusUpdate()
    }

    // MARK: Fichier

    /// Ouvre des fichiers ; un fichier déjà ouvert est simplement mis au premier plan.
    func open(_ urls: [URL]) {
        for url in urls {
            if let (controller, doc) = app.findOpenDocument(url) {
                controller.window?.makeKeyAndOrderFront(nil)
                controller.select(doc)
                continue
            }
            do {
                let doc = try TextDocument(contentsOf: url)
                let blank = current?.isPristine == true ? current : nil
                addTab(doc)
                if let blank = blank { remove(blank) }
                Preferences.shared.addRecent(url)
            } catch {
                showError("Impossible d’ouvrir « \(url.lastPathComponent) ».", error)
            }
        }
    }

    @objc func newTab(_ sender: Any?) {
        addTab(TextDocument())
    }

    @objc func openDocument(_ sender: Any?) {
        guard let window = window else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK { self?.open(panel.urls) }
        }
    }

    @objc func saveDocument(_ sender: Any?) {
        guard let doc = current else { return }
        save(doc) { _ in }
    }

    @objc func saveDocumentAs(_ sender: Any?) {
        guard let doc = current else { return }
        saveAs(doc) { _ in }
    }

    private func save(_ doc: TextDocument, completion: @escaping (Bool) -> Void) {
        guard let url = doc.fileURL else { return saveAs(doc, completion: completion) }
        write(doc, to: url, completion: completion)
    }

    private func saveAs(_ doc: TextDocument, completion: @escaping (Bool) -> Void) {
        guard let window = window else { return completion(false) }
        select(doc)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = doc.fileURL?.lastPathComponent ?? "Sans titre.txt"
        panel.directoryURL = doc.fileURL?.deletingLastPathComponent()
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self = self else { return completion(false) }
            // La feuille d'enregistrement doit être fermée avant qu'une éventuelle alerte s'affiche.
            DispatchQueue.main.async { self.write(doc, to: url, completion: completion) }
        }
    }

    private func write(_ doc: TextDocument, to url: URL, completion: @escaping (Bool) -> Void) {
        do {
            try doc.write(to: url)
            Preferences.shared.addRecent(url)
            documentDidChange(doc)
            completion(true)
        } catch TextCodecError.unrepresentable(let encoding) {
            offerUTF8Conversion(doc, to: url, from: encoding, completion: completion)
        } catch {
            showError("Impossible d’enregistrer « \(url.lastPathComponent) ».", error)
            completion(false)
        }
    }

    /// Le texte contient des caractères absents de l'encodage du fichier : on ne les perd
    /// jamais en silence, l'utilisateur choisit.
    private func offerUTF8Conversion(_ doc: TextDocument, to url: URL, from encoding: TextEncoding,
                                     completion: @escaping (Bool) -> Void) {
        guard let window = window else { return completion(false) }
        let alert = NSAlert()
        alert.messageText = "Ce texte ne peut pas être enregistré en \(encoding.label)."
        alert.informativeText = "Certains caractères n’existent pas dans cet encodage. Voulez-vous enregistrer le fichier en UTF-8 ?"
        alert.addButton(withTitle: "Enregistrer en UTF-8")
        alert.addButton(withTitle: "Annuler")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return completion(false) }
            doc.setEncoding(.utf8)
            DispatchQueue.main.async { self?.write(doc, to: url, completion: completion) }
        }
    }

    @objc func revertDocumentToSaved(_ sender: Any?) {
        guard let doc = current, let window = window else { return }
        let alert = NSAlert()
        alert.messageText = "Rétablir la version enregistrée de « \(doc.displayName) » ?"
        alert.informativeText = "Les modifications en cours seront perdues."
        alert.addButton(withTitle: "Rétablir")
        alert.addButton(withTitle: "Annuler")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.reload(doc)
        }
    }

    private func reload(_ doc: TextDocument) {
        do {
            try doc.reload()
            documentDidChange(doc)
        } catch {
            showError("Impossible de relire « \(doc.displayName) ».", error)
        }
    }

    /// Fichier modifié par une autre application : rechargé tout seul s'il n'y a rien à perdre.
    private func checkExternalChange(of doc: TextDocument) {
        guard doc.changedOnDisk else { return }
        guard doc.isDirty else { return reload(doc) }
        guard let window = window, window.attachedSheet == nil else { return }
        doc.acknowledgeDiskChange()
        let alert = NSAlert()
        alert.messageText = "« \(doc.displayName) » a été modifié par une autre application."
        alert.informativeText = "Voulez-vous recharger le fichier et perdre vos modifications, ou les conserver ?"
        alert.addButton(withTitle: "Conserver mes modifications")
        alert.addButton(withTitle: "Recharger")
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertSecondButtonReturn { self?.reload(doc) }
        }
    }

    @objc func printDocument(_ sender: Any?) {
        guard let doc = current, let window = window else { return }
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo.shared
        info.horizontalPagination = .fit
        info.isVerticallyCentered = false
        NSPrintOperation(view: doc.textView, printInfo: info)
            .runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    private func showError(_ message: String, _ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = error.localizedDescription
        if let window = window, window.attachedSheet == nil {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    // MARK: Fermeture

    /// Demande quoi faire pour chaque onglet modifié, l'un après l'autre.
    /// Annuler à n'importe quelle étape interrompt toute la fermeture.
    private func confirmClosing(_ docs: [TextDocument], completion: @escaping (Bool) -> Void) {
        guard let doc = docs.first(where: { $0.isDirty }) else { return completion(true) }
        let remaining = Array(docs.drop { $0 !== doc }.dropFirst())
        guard let window = window else { return completion(false) }
        select(doc)
        let alert = NSAlert()
        alert.messageText = "Voulez-vous enregistrer les modifications apportées à « \(doc.displayName) » ?"
        alert.addButton(withTitle: "Enregistrer")
        alert.addButton(withTitle: "Ne pas enregistrer")
        alert.addButton(withTitle: "Annuler")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self = self else { return completion(false) }
            DispatchQueue.main.async {
                switch response {
                case .alertFirstButtonReturn:
                    self.save(doc) { saved in
                        if saved {
                            DispatchQueue.main.async { self.confirmClosing(remaining, completion: completion) }
                        } else {
                            completion(false)
                        }
                    }
                case .alertSecondButtonReturn:
                    self.confirmClosing(remaining, completion: completion)
                default:
                    completion(false)
                }
            }
        }
    }

    private func close(_ docs: [TextDocument]) {
        confirmClosing(docs) { [weak self] confirmed in
            guard confirmed, let self = self else { return }
            docs.forEach { self.remove($0) }
        }
    }

    @objc func closeTab(_ sender: Any?) {
        if let doc = current { close([doc]) }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // Dernière fenêtre : on quitte, et la session conserve tout, y compris le non-enregistré.
        if app.controllers.count == 1 {
            NSApp.terminate(nil)
            return false
        }
        // Les autres fenêtres continuent : les notes non enregistrées y sont transférées,
        // pour que fermer une fenêtre ne fasse jamais rien perdre.
        if let other = app.controllers.first(where: { $0 !== self }) {
            for doc in tabs where doc.isDirty {
                if doc === current { doc.scrollView.removeFromSuperview() }
                other.addTab(doc, select: false)
            }
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        NotificationCenter.default.removeObserver(self)
        app.controllerDidClose(self)
    }

    // MARK: Navigation

    @objc func nextDocumentTab(_ sender: Any?) { selectRelative(1) }
    @objc func previousDocumentTab(_ sender: Any?) { selectRelative(-1) }

    private func selectRelative(_ delta: Int) {
        guard let doc = current, let index = tabs.firstIndex(where: { $0 === doc }) else { return }
        select(tabs[(index + delta + tabs.count) % tabs.count])
    }

    /// ⌘1 à ⌘8 : onglet correspondant. ⌘9 : dernier onglet.
    @objc func selectTabByNumber(_ sender: NSMenuItem) {
        guard let last = tabs.last else { return }
        let index = sender.tag - 1
        select(sender.tag == 9 || index >= tabs.count ? last : tabs[index])
    }

    @objc func goToLine(_ sender: Any?) {
        guard let window = window, let doc = current else { return }
        let alert = NSAlert()
        alert.messageText = "Atteindre la ligne"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        let line = EditorWindowController.lineAndColumn(in: doc.textView.string as NSString,
                                                        at: doc.textView.selectedRange().location).line
        field.stringValue = String(line)
        alert.accessoryView = field
        alert.addButton(withTitle: "Atteindre")
        alert.addButton(withTitle: "Annuler")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let number = Int(field.stringValue) else { return }
            self?.moveCursor(of: doc, toLine: number)
        }
    }

    func moveCursor(of doc: TextDocument, toLine number: Int) {
        let text = doc.textView.string as NSString
        var location = 0, line = 1
        while line < number {
            let found = text.range(of: "\n", options: .literal, range: NSRange(location: location, length: text.length - location))
            if found.location == NSNotFound { break }
            location = found.location + 1
            line += 1
        }
        let range = NSRange(location: location, length: 0)
        doc.textView.setSelectedRange(range)
        doc.textView.scrollRangeToVisible(range)
        window?.makeFirstResponder(doc.textView)
    }

    // MARK: Menu contextuel des onglets

    func tabBar(_ bar: TabBarView, contextMenuFor doc: TextDocument) -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = doc
            menu.addItem(item)
        }
        add("Fermer l’onglet", #selector(contextClose))
        add("Fermer les autres onglets", #selector(contextCloseOthers))
        add("Fermer les onglets à droite", #selector(contextCloseRight))
        menu.addItem(.separator())
        add("Dupliquer l’onglet", #selector(contextDuplicate))
        add("Déplacer vers une nouvelle fenêtre", #selector(contextMoveToNewWindow))
        if doc.fileURL != nil {
            menu.addItem(.separator())
            add("Afficher dans le Finder", #selector(contextReveal))
            add("Copier le chemin", #selector(contextCopyPath))
        }
        return menu
    }

    private func document(of sender: Any?) -> TextDocument? {
        (sender as? NSMenuItem)?.representedObject as? TextDocument
    }

    @objc private func contextClose(_ sender: Any?) {
        if let doc = document(of: sender) { close([doc]) }
    }

    @objc private func contextCloseOthers(_ sender: Any?) {
        guard let doc = document(of: sender) else { return }
        close(tabs.filter { $0 !== doc })
    }

    @objc private func contextCloseRight(_ sender: Any?) {
        guard let doc = document(of: sender), let index = tabs.firstIndex(where: { $0 === doc }) else { return }
        close(Array(tabs[(index + 1)...]))
    }

    @objc private func contextDuplicate(_ sender: Any?) {
        guard let doc = document(of: sender), let index = tabs.firstIndex(where: { $0 === doc }) else { return }
        addTab(TextDocument(text: doc.text), at: index + 1)
    }

    @objc private func contextMoveToNewWindow(_ sender: Any?) {
        guard let doc = document(of: sender) else { return }
        moveToNewWindow(doc, near: nil)
    }

    @objc private func contextReveal(_ sender: Any?) {
        guard let url = document(of: sender)?.fileURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func contextCopyPath(_ sender: Any?) {
        guard let url = document(of: sender)?.fileURL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }

    // MARK: Déplacement entre fenêtres

    func moveToNewWindow(_ doc: TextDocument, near point: NSPoint?) {
        guard tabs.count > 1, let window = window else { return }
        var frame = window.frame
        if let point = point {
            frame.origin = NSPoint(x: point.x - 120, y: point.y - frame.height + TabBarView.height / 2)
        } else {
            frame = frame.offsetBy(dx: 30, dy: -30)
        }
        remove(doc)
        let controller = app.makeController(frame: frame)
        controller.addTab(doc)
        controller.showWindow(nil)
    }

    private func transfer(_ doc: TextDocument, to target: EditorWindowController, at index: Int) {
        remove(doc) // Ferme cette fenêtre si c'était son dernier onglet.
        target.addTab(doc, at: index)
        target.window?.makeKeyAndOrderFront(nil)
    }

    // MARK: TabBarDelegate

    func tabBar(_ bar: TabBarView, select doc: TextDocument) { select(doc) }
    func tabBar(_ bar: TabBarView, close doc: TextDocument) { close([doc]) }
    func tabBarNewTab(_ bar: TabBarView) { newTab(nil) }
    func tabBar(_ bar: TabBarView, openFiles urls: [URL]) { open(urls) }

    func tabBar(_ bar: TabBarView, move doc: TextDocument, to index: Int) {
        guard let from = tabs.firstIndex(where: { $0 === doc }) else { return }
        tabs.remove(at: from)
        tabs.insert(doc, at: index)
        app.scheduleSessionSave()
    }

    func tabBar(_ bar: TabBarView, dropped doc: TextDocument, outsideAt screenPoint: NSPoint) {
        let target = NSApp.orderedWindows
            .first { $0 !== window && $0.isVisible && $0.frame.contains(screenPoint) }
            .flatMap { $0.windowController as? EditorWindowController }
        if let target = target {
            transfer(doc, to: target, at: target.tabBar.insertionIndex(atScreenPoint: screenPoint))
        } else if window?.frame.contains(screenPoint) != true {
            moveToNewWindow(doc, near: screenPoint)
        }
    }

    // MARK: NSWindowDelegate

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { current?.undo }

    func windowDidBecomeKey(_ notification: Notification) {
        if let doc = current { checkExternalChange(of: doc) }
    }

    func windowDidEnterFullScreen(_ notification: Notification) { tabBar.needsLayout = true }
    func windowDidExitFullScreen(_ notification: Notification) { tabBar.needsLayout = true }
    func windowDidMove(_ notification: Notification) { app.scheduleSessionSave() }
    func windowDidEndLiveResize(_ notification: Notification) { app.scheduleSessionSave() }

    // MARK: Validation des menus

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(revertDocumentToSaved(_:)):
            return current?.fileURL != nil && current?.isDirty == true
        case #selector(nextDocumentTab(_:)), #selector(previousDocumentTab(_:)):
            return tabs.count > 1
        default:
            return true
        }
    }
}
