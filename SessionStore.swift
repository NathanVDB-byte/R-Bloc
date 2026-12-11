import Cocoa

/// Mémorise les fenêtres et les onglets, y compris le texte non enregistré, pour tout
/// retrouver au lancement suivant — même après un plantage.
///
/// Pour rester léger : au plus une sauvegarde toutes les quelques secondes pendant la
/// saisie, aucune activité au repos, seuls les onglets modifiés sont réécrits, et
/// l'écriture se fait hors du fil principal pour ne jamais gêner la frappe.
final class SessionStore {
    struct TabState: Codable {
        var id: UUID
        var path: String?
        var hasBuffer: Bool
        var encoding: TextEncoding
        var lineEnding: LineEnding
        var selectionLocation: Int
        var selectionLength: Int
    }

    struct WindowState: Codable {
        var frame: String
        var selectedTab: UUID?
        var tabs: [TabState]
    }

    private struct Manifest: Codable {
        var windows: [WindowState]
    }

    struct RestoredWindow {
        var frame: NSRect
        var documents: [TextDocument]
        var selected: TextDocument?
    }

    static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("R-Bloc/Session", isDirectory: true)
    }

    /// Délai maximal avant qu'une modification soit à l'abri sur le disque.
    private static let saveDelay: TimeInterval = 2

    private let directory: URL
    private let queue = DispatchQueue(label: "com.nathan.rbloc.session", qos: .utility)
    private var saveScheduled = false
    private var manifestURL: URL { directory.appendingPathComponent("session.json") }

    init(directory: URL) {
        self.directory = directory
    }

    private func bufferURL(_ id: UUID) -> URL {
        directory.appendingPathComponent("\(id.uuidString).txt")
    }

    /// Le délai part de la première modification et n'est pas relancé par les suivantes :
    /// une longue saisie sans pause est donc sauvegardée elle aussi.
    func scheduleSave(_ controllers: @escaping () -> [EditorWindowController]) {
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + SessionStore.saveDelay) { [weak self] in
            self?.saveScheduled = false
            self?.save(controllers(), wait: false)
        }
    }

    /// Avec `wait`, ne rend la main qu'une fois tout écrit (nécessaire en quittant).
    func save(_ controllers: [EditorWindowController], wait: Bool = true) {
        let fm = FileManager.default
        var keep: Set<String> = [manifestURL.lastPathComponent]
        var writes: [(url: URL, text: NSString, doc: TextDocument)] = []
        var windows: [WindowState] = []
        for controller in controllers {
            var tabs: [TabState] = []
            for doc in controller.tabs where !doc.isPristine {
                if doc.isDirty {
                    let url = bufferURL(doc.id)
                    keep.insert(url.lastPathComponent)
                    if doc.bufferNeedsPersist || (doc.isLoaded && !fm.fileExists(atPath: url.path)) {
                        writes.append((url, doc.textSnapshot, doc))
                        doc.bufferNeedsPersist = false
                    }
                }
                let selection = doc.selection
                tabs.append(TabState(id: doc.id, path: doc.fileURL?.path, hasBuffer: doc.isDirty,
                                     encoding: doc.encoding, lineEnding: doc.lineEnding,
                                     selectionLocation: selection.location,
                                     selectionLength: selection.length))
            }
            if !tabs.isEmpty, let window = controller.window {
                windows.append(WindowState(frame: NSStringFromRect(window.frame),
                                           selectedTab: controller.current?.id, tabs: tabs))
            }
        }
        let manifest = Manifest(windows: windows)
        let job = { [directory, manifestURL] in
            do {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                                       attributes: [.posixPermissions: 0o700])
                // Les tampons sont écrits avant le manifeste : celui-ci ne désigne
                // jamais un fichier absent, même en cas de coupure entre les deux.
                for write in writes {
                    try Data((write.text as String).utf8).write(to: write.url, options: .atomic)
                }
                try JSONEncoder().encode(manifest).write(to: manifestURL, options: .atomic)
                for name in (try? fm.contentsOfDirectory(atPath: directory.path)) ?? [] where !keep.contains(name) {
                    try? fm.removeItem(at: directory.appendingPathComponent(name))
                }
            } catch {
                NSLog("R-Bloc : échec de la sauvegarde de session : %@", String(describing: error))
                // Nouvelle tentative à la prochaine sauvegarde.
                DispatchQueue.main.async { writes.forEach { $0.doc.bufferNeedsPersist = true } }
            }
        }
        if wait {
            queue.sync(execute: job)
        } else {
            queue.async(execute: job)
        }
    }

    func load() -> [RestoredWindow] {
        guard let data = try? Data(contentsOf: manifestURL) else { return [] }
        guard let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else {
            // Manifeste illisible : on met les tampons de côté plutôt que de les perdre
            // au prochain nettoyage.
            let aside = directory.deletingLastPathComponent()
                .appendingPathComponent("Session illisible \(Int(Date().timeIntervalSince1970))")
            try? FileManager.default.moveItem(at: directory, to: aside)
            return []
        }
        return manifest.windows.compactMap { state in
            let documents = state.tabs.compactMap(restore)
            guard !documents.isEmpty else { return nil }
            return RestoredWindow(frame: NSRectFromString(state.frame), documents: documents,
                                  selected: documents.first { $0.id == state.selectedTab })
        }
    }

    /// Ne lit aucun contenu : on vérifie seulement que le texte existe encore.
    private func restore(_ tab: TabState) -> TextDocument? {
        let fm = FileManager.default
        let url = tab.path.map { URL(fileURLWithPath: $0) }
        var buffer: URL?
        if tab.hasBuffer {
            let candidate = bufferURL(tab.id)
            if fm.fileExists(atPath: candidate.path) { buffer = candidate }
        }
        guard buffer != nil || url.map({ fm.fileExists(atPath: $0.path) }) == true else { return nil }
        return TextDocument.restored(id: tab.id, buffer: buffer, url: url,
                                     encoding: tab.encoding, lineEnding: tab.lineEnding,
                                     selection: NSRange(location: tab.selectionLocation, length: tab.selectionLength))
    }
}
