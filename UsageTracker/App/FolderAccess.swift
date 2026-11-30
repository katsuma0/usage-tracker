import AppKit
import Foundation

/// Gets at each tool's data folder. In the sandboxed App Store build that takes your say-so:
/// you pick the folder once, and a security-scoped bookmark remembers the grant. The
/// unsandboxed build can read the default location straight away.
@MainActor
final class FolderAccess {
    private var active: [ProviderID: URL] = [:]
    private let defaults = UserDefaults.standard

    private func key(_ provider: ProviderID) -> String {
        "bookmark." + provider.rawValue
    }

    func url(for provider: ProviderID) -> URL? {
        if let url = active[provider] {
            if canRead(url) { return url }
            active[provider] = nil
        }
        if let url = resolveBookmark(for: provider) {
            active[provider] = url
            return url
        }
        let fallback = provider.defaultFolder
        return canRead(fallback) ? fallback : nil
    }

    /// Shows the folder picker. Returns true when access was granted.
    func request(_ provider: ProviderID) -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.canCreateDirectories = false
        panel.title = "Connect \(provider.name)"
        panel.message = "Choose your \(provider.folderName) folder. Usage Tracker only reads the usage logs inside it."
        panel.prompt = "Grant Access"
        let suggested = provider.defaultFolder
        panel.directoryURL = FileManager.default.fileExists(atPath: suggested.path) ? suggested : HomeDirectory.real

        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        guard let bookmark = try? url.bookmarkData(options: [.withSecurityScope],
                                                   includingResourceValuesForKeys: nil, relativeTo: nil) else {
            return false
        }
        release(provider)
        defaults.set(bookmark, forKey: key(provider))
        return self.url(for: provider) != nil
    }

    func disconnect(_ provider: ProviderID) {
        release(provider)
        defaults.removeObject(forKey: key(provider))
    }

    /// True when you picked a folder yourself, as opposed to the default being readable.
    func hasGrant(for provider: ProviderID) -> Bool {
        defaults.data(forKey: key(provider)) != nil
    }

    private func release(_ provider: ProviderID) {
        if let url = active[provider] {
            url.stopAccessingSecurityScopedResource()
            active[provider] = nil
        }
    }

    private func resolveBookmark(for provider: ProviderID) -> URL? {
        guard let data = defaults.data(forKey: key(provider)) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope],
                                 relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        let started = url.startAccessingSecurityScopedResource()
        guard canRead(url) else {
            if started { url.stopAccessingSecurityScopedResource() }
            return nil
        }
        if stale, let fresh = try? url.bookmarkData(options: [.withSecurityScope],
                                                    includingResourceValuesForKeys: nil, relativeTo: nil) {
            defaults.set(fresh, forKey: key(provider))
        }
        return url
    }

    private func canRead(_ url: URL) -> Bool {
        (try? FileManager.default.contentsOfDirectory(atPath: url.path)) != nil
    }
}
