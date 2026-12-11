import Cocoa

/// Barre d'état : position, nombre de caractères, zoom, fins de ligne et encodage.
final class StatusBarView: NSView {
    static let height: CGFloat = 24

    var onLineEndingChange: ((LineEnding) -> Void)?
    var onEncodingChange: ((TextEncoding) -> Void)?

    private let position = StatusBarView.label()
    private let count = StatusBarView.label()
    private let zoom = StatusBarView.label()
    private let lineEndingButton = StatusBarView.popup(LineEnding.allCases.map(\.label))
    private let encodingButton = StatusBarView.popup(TextEncoding.allCases.map(\.label))

    override init(frame: NSRect) {
        super.init(frame: frame)
        lineEndingButton.target = self
        lineEndingButton.action = #selector(lineEndingChosen)
        encodingButton.target = self
        encodingButton.action = #selector(encodingChosen)
        lineEndingButton.setAccessibilityLabel("Fins de ligne")
        encodingButton.setAccessibilityLabel("Encodage")
        lineEndingButton.toolTip = "Fins de ligne utilisées à l’enregistrement"
        encodingButton.toolTip = "Encodage utilisé à l’enregistrement"

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        let stack = NSStackView(views: [position, count, spacer, zoom, lineEndingButton, encodingButton])
        stack.orientation = .horizontal
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("non utilisé") }

    func update(line: Int, column: Int, selected: Int, characters: Int, zoom zoomValue: Int,
                lineEnding: LineEnding, encoding: TextEncoding) {
        position.stringValue = selected > 0
            ? "Ln \(line), Col \(column) (\(selected) sélectionnés)"
            : "Ln \(line), Col \(column)"
        count.stringValue = characters > 1 ? "\(characters) caractères" : "\(characters) caractère"
        zoom.stringValue = "\(zoomValue) %"
        lineEndingButton.selectItem(withTitle: lineEnding.label)
        encodingButton.selectItem(withTitle: encoding.label)
    }

    @objc private func lineEndingChosen() {
        onLineEndingChange?(LineEnding.allCases[lineEndingButton.indexOfSelectedItem])
    }

    @objc private func encodingChosen() {
        onEncodingChange?(TextEncoding.allCases[encodingButton.indexOfSelectedItem])
    }

    override func draw(_ dirtyRect: NSRect) {
        TabBarView.barColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
    }

    private static func label() -> NSTextField {
        let field = NSTextField(labelWithString: "")
        field.font = .systemFont(ofSize: 11)
        field.textColor = .secondaryLabelColor
        field.lineBreakMode = .byTruncatingTail
        return field
    }

    private static func popup(_ titles: [String]) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.addItems(withTitles: titles)
        button.isBordered = false
        button.controlSize = .small
        button.font = .systemFont(ofSize: 11)
        return button
    }
}
