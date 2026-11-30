// Direct download builds only. The App Store build never touches another app's login.
#if DIRECT_BUILD
import Foundation

struct ClaudeCredentials: Equatable {
    let accessToken: String
    let expiresAt: Date?
    let scopes: [String]
    let subscriptionType: String?

    func isExpired(now: Date = Date()) -> Bool {
        guard let expiresAt else { return false }
        return expiresAt <= now
    }
}

enum CredentialError: Error, Equatable {
    case notFound
    case malformed
}

/// Reads the login Claude Code already keeps on this Mac. It never writes or refreshes it:
/// refresh tokens are single use, and spending one here would log Claude Code out.
enum CredentialStore {
    static let keychainService = "Claude Code-credentials"

    static func parse(_ data: Data) throws -> ClaudeCredentials {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let oauth = root["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String, !token.isEmpty else {
            throw CredentialError.malformed
        }
        return ClaudeCredentials(
            accessToken: token,
            expiresAt: DateParser.parse(oauth["expiresAt"]),
            scopes: (oauth["scopes"] as? [String]) ?? [],
            subscriptionType: oauth["subscriptionType"] as? String
        )
    }

    static func load() throws -> ClaudeCredentials {
        if let data = readKeychain(), let creds = try? parse(data) { return creds }
        let home = FileManager.default.homeDirectoryForCurrentUser
        for path in [".claude/.credentials.json", ".config/claude/.credentials.json"] {
            if let data = try? Data(contentsOf: home.appendingPathComponent(path)) {
                return try parse(data)
            }
        }
        throw CredentialError.notFound
    }

    /// Goes through /usr/bin/security, the same tool Claude Code uses, so macOS doesn't
    /// throw a new Keychain prompt at you after every rebuild of this app.
    private static func readKeychain() -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", keychainService, "-w"]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        do { try process.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : Data(text.utf8)
    }
}
#endif
