import Cocoa

protocol TabBarDelegate: AnyObject {
    func tabBar(_ bar: TabBarView, select doc: TextDocument)
    func tabBar(_ bar: TabBarView, close doc: TextDocument)
    func tabBar(_ bar: TabBarView, move doc: TextDocument, to index: Int)
    func tabBar(_ bar: TabBarView, dropped doc: TextDocument, outsideAt screenPoint: NSPoint)
    func tabBar(_ bar: TabBarView, contextMenuFor doc: TextDocument) -> NSMenu
    func tabBarNewTab(_ bar: TabBarView)
    func tabBar(_ bar: TabBarView, openFiles urls: [URL])
}

/// Bouton discret avec un fond arrondi au survol (croix des onglets, bouton +).
final class HoverButton: NSButton {
    private var hovered = false { didSet { needsDisplay = true } }

    convenience init(symbol: String, pointSize: CGFloat, label: String, target: AnyObject, action: Selector) {
        self.init(frame: .zero)
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(config)
        imagePosition = .imageOnly
        isBordered = false
        contentTintColor = .secondaryLabelColor
        toolTip = label
        setAccessibilityLabel(label)
        self.target = target
        self.action = action
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func draw(_ dirtyRect: NSRect) {
        if hovered {
            NSColor.labelColor.withAlphaComponent(0.12).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill()
        }
        super.draw(dirtyRect)
    }
}

final class TabItemView: NSView {
    private static let flare: CGFloat = 6
    private static let radius: CGFloat = 8
    private static let closeSize: CGFloat = 18

    let document: TextDocument
    weak var bar: TabBarView?
    var isSelected = false { didSet { if oldValue != isSelected { refresh() } } }
    private var isDirty = false
    private var shownName: String?
    private var shownPath: String?
    private var hovered = false { didSet { if oldValue != hovered { refresh() } } }
    private let title = NSTextField(labelWithString: "")
    private var closeButton: HoverButton!

    init(document: TextDocument, bar: TabBarView) {
        self.document = document
        self.bar = bar
        super.init(frame: .zero)
        title.font = .systemFont(ofSize: 12)
        title.lineBreakMode = .byTruncatingTail
        title.cell?.usesSingleLineMode = true
        addSubview(title)
        closeButton = HoverButton(symbol: "xmark", pointSize: 9, label: "Fermer l’onglet",
                                  target: self, action: #selector(closeClicked))
        addSubview(closeButton)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
    }

    required init?(coder: NSCoder) { fatalError("non utilisé") }

    func update() {
        // Appelé à chaque frappe : on ne redessine que si le titre ou le point change.
        let name = document.displayName
        let path = document.fileURL?.path
        guard name != shownName || path != shownPath || document.isDirty != isDirty else { return }
        shownName = name
        shownPath = path
        isDirty = document.isDirty
        title.stringValue = name
        toolTip = path ?? name
        setAccessibilityLabel(isDirty ? "\(name), modifié" : name)
        refresh()
    }

    private func refresh() {
        title.textColor = isSelected ? .labelColor : .secondaryLabelColor
        // Point de modification à la place de la croix, sauf au survol.
        closeButton.isHidden = hovered ? false : (isDirty || !isSelected)
        setAccessibilityValue(isSelected ? 1 : 0)
        needsDisplay = true
    }

    private var closeFrame: NSRect {
        let size = TabItemView.closeSize
        return NSRect(x: bounds.maxX - TabItemView.flare - size - 6, y: (bounds.height - size) / 2, width: size, height: size)
    }

    override func layout() {
        super.layout()
        closeButton.frame = closeFrame
        let height = title.intrinsicContentSize.height
        let x = TabItemView.flare + 8
        title.frame = NSRect(x: x, y: (bounds.height - height) / 2, width: max(0, closeFrame.minX - 4 - x), height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let f = TabItemView.flare, r = TabItemView.radius
        let w = bounds.width, h = bounds.height
        if isSelected {
            // Onglet actif : même couleur que le texte, il se prolonge dans la zone d'édition.
            let path = NSBezierPath()
            path.move(to: NSPoint(x: 0, y: 0))
            path.curve(to: NSPoint(x: f, y: f), controlPoint1: NSPoint(x: f * 0.6, y: 0), controlPoint2: NSPoint(x: f, y: f * 0.4))
            path.line(to: NSPoint(x: f, y: h - r))
            path.curve(to: NSPoint(x: f + r, y: h), controlPoint1: NSPoint(x: f, y: h - r * 0.45), controlPoint2: NSPoint(x: f + r * 0.45, y: h))
            path.line(to: NSPoint(x: w - f - r, y: h))
            path.curve(to: NSPoint(x: w - f, y: h - r), controlPoint1: NSPoint(x: w - f - r * 0.45, y: h), controlPoint2: NSPoint(x: w - f, y: h - r * 0.45))
            path.line(to: NSPoint(x: w - f, y: f))
            path.curve(to: NSPoint(x: w, y: 0), controlPoint1: NSPoint(x: w - f, y: f * 0.4), controlPoint2: NSPoint(x: w - f * 0.6, y: 0))
            let border = path.copy() as! NSBezierPath
            path.close()
            NSColor.textBackgroundColor.setFill()
            path.fill()
            NSColor.separatorColor.setStroke()
            border.lineWidth = 1
            border.stroke()
        } else {
            if hovered {
                NSColor.labelColor.withAlphaComponent(0.07).setFill()
                NSBezierPath(roundedRect: NSRect(x: f, y: 4, width: w - 2 * f, height: h - 6), xRadius: 6, yRadius: 6).fill()
            } else {
                NSColor.separatorColor.setFill()
                NSRect(x: w - 1, y: 9, width: 1, height: max(0, h - 16)).fill()
            }
        }
        if isDirty && closeButton.isHidden {
            let c = closeFrame
            NSColor.controlAccentColor.setFill()
            NSBezierPath(ovalIn: NSRect(x: c.midX - 3.5, y: c.midY - 3.5, width: 7, height: 7)).fill()
        }
    }

    // MARK: Souris

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit === closeButton || hit.isDescendant(of: closeButton) ? hit : self
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func mouseDown(with event: NSEvent) {
        guard let bar = bar else { return }
        bar.delegate?.tabBar(bar, select: document)
        bar.trackDrag(of: self, from: event)
    }

    /// Clic du milieu : ferme l'onglet.
    override func otherMouseUp(with event: NSEvent) {
        guard event.buttonNumber == 2, let bar = bar else { return }
        bar.delegate?.tabBar(bar, close: document)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let bar = bar else { return nil }
        return bar.delegate?.tabBar(bar, contextMenuFor: document)
    }

    override func accessibilityPerformPress() -> Bool {
        guard let bar = bar else { return false }
        bar.delegate?.tabBar(bar, select: document)
        return true
    }

    @objc private func closeClicked() {
        guard let bar = bar else { return }
        bar.delegate?.tabBar(bar, close: document)
    }
}

/// Barre d'onglets placée dans la barre de titre, à la manière du Bloc-notes de Windows 11.
final class TabBarView: NSView {
    static let height: CGFloat = 38
    static let barColor = NSColor(name: nil) { appearance in
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return NSColor(white: dark ? 0.11 : 0.90, alpha: 1)
    }

    private static let minTabWidth: CGFloat = 110
    private static let maxTabWidth: CGFloat = 230
    private static let plusSize: CGFloat = 26
    private static let tabTopMargin: CGFloat = 5

    weak var delegate: TabBarDelegate?
    private let clip = NSView()
    private var items: [TabItemView] = []
    private var plusButton: HoverButton!
    private var scrollOffset: CGFloat = 0
    private var draggedItem: TabItemView?

    override init(frame: NSRect) {
        super.init(frame: frame)
        clip.wantsLayer = true
        clip.layer?.masksToBounds = true
        addSubview(clip)
        plusButton = HoverButton(symbol: "plus", pointSize: 12, label: "Nouvel onglet",
                                 target: self, action: #selector(plusClicked))
        addSubview(plusButton)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError("non utilisé") }

    /// Synchronise la barre avec la liste d'onglets de la fenêtre.
    func reload(tabs: [TextDocument], selected: TextDocument?) {
        let existing = Dictionary(uniqueKeysWithValues: items.map { ($0.document.id, $0) })
        let next = tabs.map { existing[$0.id] ?? TabItemView(document: $0, bar: self) }
        for item in items where !next.contains(where: { $0 === item }) { item.removeFromSuperview() }
        for item in next where item.superview == nil { clip.addSubview(item) }
        items = next
        for item in items {
            item.isSelected = item.document === selected
            item.update()
        }
        if let index = tabs.firstIndex(where: { $0 === selected }) {
            ensureVisible(index)
        }
        layoutItems()
    }

    /// Met à jour le titre et l'indicateur d'un seul onglet (appelé à chaque frappe).
    func refresh(_ doc: TextDocument) {
        items.first { $0.document === doc }?.update()
    }

    // MARK: Disposition

    private var leadingInset: CGFloat {
        guard let window = window else { return 80 }
        if window.styleMask.contains(.fullScreen) { return 8 }
        guard let zoom = window.standardWindowButton(.zoomButton) else { return 80 }
        return convert(zoom.bounds, from: zoom).maxX + 10
    }

    private var availableWidth: CGFloat {
        max(0, bounds.width - leadingInset - TabBarView.plusSize - 14)
    }

    private var tabWidth: CGFloat {
        guard !items.isEmpty else { return TabBarView.maxTabWidth }
        let fit = availableWidth / CGFloat(items.count)
        return min(TabBarView.maxTabWidth, max(TabBarView.minTabWidth, fit))
    }

    private var maxScrollOffset: CGFloat {
        max(0, tabWidth * CGFloat(items.count) - availableWidth)
    }

    override func layout() {
        super.layout()
        layoutItems()
    }

    private func layoutItems(animated: Bool = false) {
        scrollOffset = min(max(0, scrollOffset), maxScrollOffset)
        let inset = leadingInset, width = tabWidth, available = availableWidth
        clip.frame = NSRect(x: inset, y: 0, width: available, height: bounds.height)
        let itemHeight = bounds.height - TabBarView.tabTopMargin
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated ? 0.14 : 0
            context.allowsImplicitAnimation = animated
            for (index, item) in items.enumerated() where item !== draggedItem {
                let frame = NSRect(x: CGFloat(index) * width - scrollOffset, y: 0, width: width, height: itemHeight)
                if animated { item.animator().frame = frame } else { item.frame = frame }
            }
        }
        let contentEnd = inset + min(width * CGFloat(items.count), available)
        let size = TabBarView.plusSize
        plusButton.frame = NSRect(x: contentEnd + 4, y: (itemHeight - size) / 2 + 1, width: size, height: size)
        needsDisplay = true
    }

    private func ensureVisible(_ index: Int) {
        let width = tabWidth, start = CGFloat(index) * width
        if start < scrollOffset {
            scrollOffset = start
        } else if start + width > scrollOffset + availableWidth {
            scrollOffset = start + width - availableWidth
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        TabBarView.barColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }

    // MARK: Interactions de la barre

    @objc private func plusClicked() { delegate?.tabBarNewTab(self) }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Hors des onglets, la barre se comporte comme une barre de titre classique.
    override func mouseDown(with event: NSEvent) {
        guard let window = window else { return }
        if event.clickCount == 2 {
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
            case "Minimize": window.performMiniaturize(nil)
            case "None": break
            default: window.performZoom(nil)
            }
        } else {
            window.performDrag(with: event)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard maxScrollOffset > 0 else { return super.scrollWheel(with: event) }
        let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
        scrollOffset -= delta * (event.hasPreciseScrollingDeltas ? 1 : 8)
        layoutItems()
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedFileURLs(sender).isEmpty ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = droppedFileURLs(sender)
        guard !urls.isEmpty else { return false }
        delegate?.tabBar(self, openFiles: urls)
        return true
    }

    // MARK: Glisser-déposer des onglets

    /// Position d'insertion correspondant à un point de l'écran, pour une dépose venue d'une autre fenêtre.
    func insertionIndex(atScreenPoint point: NSPoint) -> Int {
        guard let window = window else { return items.count }
        let local = convert(window.convertPoint(fromScreen: point), from: nil)
        return min(max(0, Int(((local.x - leadingInset + scrollOffset) / tabWidth).rounded())), items.count)
    }

    func trackDrag(of item: TabItemView, from downEvent: NSEvent) {
        guard let window = window else { return }
        let start = convert(downEvent.locationInWindow, from: nil)
        let grabOffset = start.x - clip.frame.minX - item.frame.minX
        var dragging = false
        var ghost: NSWindow?
        var outside = false

        tracking: while let event = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let point = convert(event.locationInWindow, from: nil)
            if event.type == .leftMouseUp { break tracking }
            if !dragging {
                guard hypot(point.x - start.x, point.y - start.y) >= 4 else { continue }
                dragging = true
                draggedItem = item
                clip.addSubview(item, positioned: .above, relativeTo: nil)
            }
            outside = abs(point.y - bounds.midY) > bounds.height
            item.isHidden = outside
            if outside {
                if ghost == nil { ghost = makeGhost(of: item) }
                let mouse = NSEvent.mouseLocation
                ghost?.setFrameOrigin(NSPoint(x: mouse.x - grabOffset, y: mouse.y - item.bounds.height / 2))
                ghost?.orderFront(nil)
            } else {
                ghost?.orderOut(nil)
                let width = tabWidth
                let x = min(max(0, point.x - clip.frame.minX - grabOffset), clip.bounds.width - width)
                item.frame.origin.x = x
                let target = min(max(0, Int(((x + scrollOffset) / width).rounded())), items.count - 1)
                if let current = items.firstIndex(where: { $0 === item }), current != target {
                    items.remove(at: current)
                    items.insert(item, at: target)
                    delegate?.tabBar(self, move: item.document, to: target)
                    layoutItems(animated: true)
                }
            }
        }

        ghost?.orderOut(nil)
        draggedItem = nil
        item.isHidden = false
        layoutItems(animated: dragging && !outside)
        if dragging && outside {
            delegate?.tabBar(self, dropped: item.document, outsideAt: NSEvent.mouseLocation)
        }
    }

    private func makeGhost(of item: TabItemView) -> NSWindow? {
        guard let rep = item.bitmapImageRepForCachingDisplay(in: item.bounds) else { return nil }
        item.isHidden = false
        item.cacheDisplay(in: item.bounds, to: rep)
        let image = NSImage(size: item.bounds.size)
        image.addRepresentation(rep)
        let ghost = NSWindow(contentRect: item.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        ghost.isOpaque = false
        ghost.backgroundColor = .clear
        ghost.alphaValue = 0.85
        ghost.level = .floating
        ghost.ignoresMouseEvents = true
        ghost.hasShadow = true
        ghost.isReleasedWhenClosed = false
        ghost.contentView = NSImageView(image: image)
        return ghost
    }
}
