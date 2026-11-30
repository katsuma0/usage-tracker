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

    /// Claude Code can keep several logins side by side: the plain service name, plus one
    /// per config folder with a short hash on the end. Read them all and use the best one.
    static func load(now: Date = Date()) throws -> ClaudeCredentials {
        var found: [ClaudeCredentials] = []
        var sawSomething = false
        for name in serviceNames(fromDump: runSecurity(["dump-keychain"]) ?? "") {
            guard let text = runSecurity(["find-generic-password", "-s", name, "-w"]) else { continue }
            sawSomething = true
            if let creds = try? parse(Data(text.utf8)) { found.append(creds) }
        }
        let home = HomeDirectory.real
        for path in [".claude/.credentials.json", ".config/claude/.credentials.json"] {
            if let data = try? Data(contentsOf: home.appendingPathComponent(path)) {
                sawSomething = true
                if let creds = try? parse(data) { found.append(creds) }
            }
        }
        if let best = best(found, now: now) { return best }
        throw sawSomething ? CredentialError.malformed : CredentialError.notFound
    }

    /// Pulls Claude Code's credential service names out of `security dump-keychain`, which
    /// lists names only, never secrets. The plain name always goes first.
    static func serviceNames(fromDump dump: String) -> [String] {
        var names = [keychainService]
        let pattern = "\"svce\"<blob>=\"(" + NSRegularExpression.escapedPattern(for: keychainService) + "-[0-9A-Za-z]+)\""
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let range = NSRange(dump.startIndex..., in: dump)
            for match in regex.matches(in: dump, range: range) {
                if let r = Range(match.range(at: 1), in: dump) {
                    let name = String(dump[r])
                    if !names.contains(name) { names.append(name) }
                }
            }
        }
        return names
    }

    /// Prefers a login that can read usage and hasn't expired, then the one that lasts longest.
    static func best(_ candidates: [ClaudeCredentials], now: Date) -> ClaudeCredentials? {
        func score(_ c: ClaudeCredentials) -> (Int, Int, Double) {
            let canReadUsage = c.scopes.isEmpty || c.scopes.contains("user:profile")
            return (canReadUsage ? 1 : 0, c.isExpired(now: now) ? 0 : 1, c.expiresAt?.timeIntervalSince1970 ?? 0)
        }
        return candidates.max { score($0) < score($1) }
    }

    /// Goes through /usr/bin/security, the same tool Claude Code uses, so macOS doesn't
    /// throw a new Keychain prompt at you after every rebuild of this app.
    private static func runSecurity(_ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = arguments
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        do { try process.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}
#endif
