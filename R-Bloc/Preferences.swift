import Cocoa

extension Notification.Name {
    static let preferencesDidChange = Notification.Name("RBlocPreferencesDidChange")
}

/// Réglages communs à tous les onglets (comme le Bloc-notes : le zoom et le
/// retour à la ligne ne dépendent pas du document ouvert).
final class Preferences {
    static let shared = Preferences()
    static let zoomRange = 50...300
    private static let baseFontSize: CGFloat = 14
    private static let maxRecents = 15

    private let defaults = UserDefaults.standard

    var wordWrap: Bool {
        get { defaults.object(forKey: "wordWrap") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "wordWrap"); changed() }
    }

    var showStatusBar: Bool {
        get { defaults.object(forKey: "showStatusBar") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "showStatusBar"); changed() }
    }

    /// Zoom en pourcentage.
    var zoom: Int {
        get { defaults.object(forKey: "zoom") as? Int ?? 100 }
        set {
            let range = Preferences.zoomRange
            defaults.set(min(max(newValue, range.lowerBound), range.upperBound), forKey: "zoom")
            changed()
        }
    }

    var editorFont: NSFont {
        NSFont.monospacedSystemFont(ofSize: Preferences.baseFontSize * CGFloat(zoom) / 100, weight: .regular)
    }

    // MARK: Fichiers récents

    var recentFiles: [URL] {
        (defaults.stringArray(forKey: "recentFiles") ?? [])
            .filter { FileManager.default.fileExists(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }

    func addRecent(_ url: URL) {
        var paths = defaults.stringArray(forKey: "recentFiles") ?? []
        paths.removeAll { $0 == url.path }
        paths.insert(url.path, at: 0)
        defaults.set(Array(paths.prefix(Preferences.maxRecents)), forKey: "recentFiles")
    }

    func clearRecents() {
        defaults.removeObject(forKey: "recentFiles")
    }

    private func changed() {
        NotificationCenter.default.post(name: .preferencesDidChange, object: nil)
    }
}
