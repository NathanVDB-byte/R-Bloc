import Cocoa

/// Zone de texte : déposer un fichier du Finder l'ouvre dans un onglet au lieu
/// d'insérer son chemin dans le texte.
final class EditorTextView: NSTextView {
    weak var document: TextDocument?

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        super.acceptableDragTypes + [.fileURL]
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedFileURLs(sender).isEmpty ? super.draggingEntered(sender) : .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedFileURLs(sender).isEmpty ? super.draggingUpdated(sender) : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = droppedFileURLs(sender)
        guard !urls.isEmpty else { return super.performDragOperation(sender) }
        document?.owner?.open(urls)
        return true
    }
}

func droppedFileURLs(_ info: NSDraggingInfo) -> [URL] {
    let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
    return info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
}

/// Un onglet : son texte, son historique d'annulation et son fichier éventuel.
/// Chaque onglet garde sa propre zone de texte, donc aussi sa sélection, sa position
/// de défilement et sa barre de recherche.
///
/// Un onglet restauré ne lit rien et ne crée aucune vue tant qu'on ne l'affiche pas :
/// le lancement et la mémoire ne dépendent donc pas du nombre de notes conservées.
final class TextDocument: NSObject, NSTextViewDelegate {
    let id: UUID
    let undo = UndoManager()
    weak var owner: EditorWindowController?

    private(set) var fileURL: URL?
    private(set) var encoding: TextEncoding
    private(set) var lineEnding: LineEnding
    private(set) var isDirty = false

    private var savedText: NSString
    private var savedEncoding: TextEncoding
    private var savedLineEnding: LineEnding
    private var fileDate: Date?

    private var loadedTextView: EditorTextView?
    private var loadedScrollView: NSScrollView?
    private var pendingRestore: (buffer: URL?, selection: NSRange)?

    /// Vrai si le texte a changé depuis sa dernière copie dans la session.
    var bufferNeedsPersist = true
    /// Vrai tant que la position restaurée n'a pas été ramenée à l'écran.
    var needsScrollToSelection = false

    var isLoaded: Bool { loadedTextView != nil }

    var textView: EditorTextView {
        if let view = loadedTextView { return view }
        try? loadIfNeeded()
        return loadedTextView ?? makeViews(text: "")
    }

    var scrollView: NSScrollView {
        _ = textView
        return loadedScrollView!
    }

    var text: String { textView.string }
    var displayName: String { fileURL?.lastPathComponent ?? "Sans titre" }
    /// Onglet vide jamais modifié : rien à conserver, et un fichier ouvert peut le remplacer.
    var isPristine: Bool { fileURL == nil && !isDirty }

    var selection: NSRange { loadedTextView?.selectedRange() ?? pendingRestore?.selection ?? NSRange() }

    /// Copie figée du texte, utilisable sans risque depuis un autre fil d'exécution.
    var textSnapshot: NSString { textView.textStorage!.mutableString.copy() as! NSString }

    /// Nouvel onglet vide ou, avec `text`, onglet sans titre déjà rempli.
    convenience init(text: String = "") {
        self.init(id: UUID(), savedText: "", fileURL: nil, fileDate: nil,
                  encoding: .utf8, lineEnding: .lf, savedEncoding: .utf8, savedLineEnding: .lf)
        makeViews(text: text)
    }

    convenience init(contentsOf url: URL, id: UUID = UUID()) throws {
        let data = try Data(contentsOf: url)
        let decoded = TextCodec.decode(data)
        self.init(id: id, savedText: decoded.text, fileURL: url,
                  fileDate: TextDocument.modificationDate(of: url),
                  encoding: decoded.encoding, lineEnding: decoded.lineEnding,
                  savedEncoding: decoded.encoding, savedLineEnding: decoded.lineEnding)
        makeViews(text: decoded.text)
    }

    /// Onglet de la session précédente, chargé seulement à son premier affichage.
    /// `buffer` désigne le texte non enregistré, s'il y en a.
    static func restored(id: UUID, buffer: URL?, url: URL?, encoding: TextEncoding,
                         lineEnding: LineEnding, selection: NSRange) -> TextDocument {
        let doc = TextDocument(id: id, savedText: "", fileURL: url, fileDate: nil,
                               encoding: encoding, lineEnding: lineEnding,
                               savedEncoding: encoding, savedLineEnding: lineEnding)
        doc.pendingRestore = (buffer, selection)
        doc.isDirty = buffer != nil
        doc.bufferNeedsPersist = false
        return doc
    }

    private init(id: UUID, savedText: String, fileURL: URL?, fileDate: Date?,
                 encoding: TextEncoding, lineEnding: LineEnding,
                 savedEncoding: TextEncoding, savedLineEnding: LineEnding) {
        self.id = id
        self.fileURL = fileURL
        self.fileDate = fileDate
        self.encoding = encoding
        self.lineEnding = lineEnding
        self.savedText = savedText as NSString
        self.savedEncoding = savedEncoding
        self.savedLineEnding = savedLineEnding
        super.init()
        // NSTextView ne signale pas toujours les annulations par textDidChange.
        for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(undoStateChanged),
                                                   name: name, object: undo)
        }
    }

    /// Charge un onglet restauré. Sans effet si c'est déjà fait.
    func loadIfNeeded() throws {
        guard let pending = pendingRestore else { return }
        let content: String
        if let buffer = pending.buffer {
            content = String(decoding: try Data(contentsOf: buffer), as: UTF8.self)
            // La version sur disque, si elle existe encore, sert de référence
            // pour savoir s'il reste des modifications.
            if let url = fileURL, let data = try? Data(contentsOf: url) {
                let baseline = TextCodec.decode(data)
                savedText = baseline.text as NSString
                savedEncoding = baseline.encoding
                savedLineEnding = baseline.lineEnding
            }
        } else {
            guard let url = fileURL else { return }
            let decoded = TextCodec.decode(try Data(contentsOf: url))
            content = decoded.text
            savedText = decoded.text as NSString
            encoding = decoded.encoding
            lineEnding = decoded.lineEnding
            savedEncoding = decoded.encoding
            savedLineEnding = decoded.lineEnding
        }
        fileDate = fileURL.flatMap(TextDocument.modificationDate)
        let view = makeViews(text: content)
        let length = view.textStorage!.length
        let location = min(pending.selection.location, length)
        view.setSelectedRange(NSRange(location: location, length: min(pending.selection.length, length - location)))
        needsScrollToSelection = true
    }

    @objc private func undoStateChanged() {
        contentDidChange()
    }

    private func contentDidChange() {
        bufferNeedsPersist = true
        refreshDirty()
        owner?.documentDidChange(self)
    }

    @discardableResult
    private func makeViews(text: String) -> EditorTextView {
        pendingRestore = nil
        let tv = EditorTextView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        let scroll = NSScrollView()
        loadedTextView = tv
        loadedScrollView = scroll
        tv.document = self
        tv.delegate = self
        tv.isRichText = false
        tv.importsGraphics = false
        tv.usesFontPanel = false
        tv.allowsUndo = true
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.isAutomaticDataDetectionEnabled = false
        tv.smartInsertDeleteEnabled = false
        tv.textContainerInset = NSSize(width: 8, height: 8)
        tv.backgroundColor = .textBackgroundColor
        tv.textColor = .textColor
        tv.insertionPointColor = .textColor
        tv.isVerticallyResizable = true
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        tv.autoresizingMask = [.width]

        scroll.documentView = tv
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = .textBackgroundColor
        scroll.autoresizingMask = [.width, .height]

        tv.string = text
        applyPreferences()
        refreshDirty()
        return tv
    }

    func applyPreferences() {
        guard let textView = loadedTextView, let scrollView = loadedScrollView else { return }
        let prefs = Preferences.shared
        textView.font = prefs.editorFont
        textView.typingAttributes[.font] = prefs.editorFont
        guard let container = textView.textContainer else { return }
        let huge = CGFloat.greatestFiniteMagnitude
        if prefs.wordWrap {
            scrollView.hasHorizontalScroller = false
            textView.isHorizontallyResizable = false
            container.widthTracksTextView = true
            container.containerSize = NSSize(width: scrollView.contentSize.width, height: huge)
            textView.setFrameSize(NSSize(width: scrollView.contentSize.width, height: textView.frame.height))
        } else {
            scrollView.hasHorizontalScroller = true
            textView.isHorizontallyResizable = true
            container.widthTracksTextView = false
            container.containerSize = NSSize(width: huge, height: huge)
        }
    }

    // MARK: Enregistrement

    func write(to url: URL) throws {
        let data = try TextCodec.encode(text, encoding: encoding, lineEnding: lineEnding)
        // Une écriture atomique remplace le fichier : on suit les liens symboliques et
        // on remet les droits d'origine (un script exécutable doit le rester).
        let target = url.resolvingSymlinksInPath()
        let fm = FileManager.default
        let permissions = (try? fm.attributesOfItem(atPath: target.path))?[.posixPermissions]
        try data.write(to: target, options: .atomic)
        if let permissions = permissions {
            try? fm.setAttributes([.posixPermissions: permissions], ofItemAtPath: target.path)
        }
        fileURL = url
        fileDate = TextDocument.modificationDate(of: target)
        savedText = text as NSString
        savedEncoding = encoding
        savedLineEnding = lineEnding
        bufferNeedsPersist = true
        refreshDirty()
    }

    /// Relit le fichier et abandonne les modifications.
    func reload() throws {
        guard let url = fileURL else { return }
        let decoded = TextCodec.decode(try Data(contentsOf: url))
        let selection = textView.selectedRange()
        textView.string = decoded.text
        let length = (decoded.text as NSString).length
        textView.setSelectedRange(NSRange(location: min(selection.location, length), length: 0))
        applyPreferences()
        undo.removeAllActions()
        encoding = decoded.encoding
        lineEnding = decoded.lineEnding
        savedText = decoded.text as NSString
        savedEncoding = decoded.encoding
        savedLineEnding = decoded.lineEnding
        fileDate = TextDocument.modificationDate(of: url)
        bufferNeedsPersist = true
        refreshDirty()
    }

    /// Vrai si une autre application a modifié le fichier depuis la dernière lecture.
    var changedOnDisk: Bool {
        guard let url = fileURL, let known = fileDate,
              let current = TextDocument.modificationDate(of: url) else { return false }
        return current != known
    }

    /// Évite de reposer la question pour une même modification externe.
    func acknowledgeDiskChange() {
        fileDate = fileURL.flatMap(TextDocument.modificationDate)
    }

    func setEncoding(_ value: TextEncoding) {
        encoding = value
        bufferNeedsPersist = true
        refreshDirty()
    }

    func setLineEnding(_ value: LineEnding) {
        lineEnding = value
        bufferNeedsPersist = true
        refreshDirty()
    }

    private static func modificationDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    private func refreshDirty() {
        guard let storage = loadedTextView?.textStorage else { return }
        // Accès direct au texte, sans copie : ceci s'exécute à chaque frappe.
        // Annuler jusqu'à la version enregistrée fait disparaître l'indicateur de modification.
        let current = storage.mutableString
        var dirty = current.length != savedText.length || !current.isEqual(savedText)
        if fileURL != nil, encoding != savedEncoding || lineEnding != savedLineEnding { dirty = true }
        isDirty = dirty
    }

    // MARK: NSTextViewDelegate

    func textDidChange(_ notification: Notification) {
        contentDidChange()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        owner?.setNeedsStatusUpdate()
    }

    func undoManager(for view: NSTextView) -> UndoManager? { undo }
}
