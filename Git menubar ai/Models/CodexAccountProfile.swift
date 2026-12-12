import CryptoKit
import Foundation

/// A Codex sign-in. Codex keeps everything, its ChatGPT login included, in
/// one home folder (`~/.codex`, or `CODEX_HOME`), so a second account is a
/// second home folder that `codex` is pointed at with `CODEX_HOME`:
///
///     CODEX_HOME="$HOME/.codex-work" codex login
///
/// Only the folder location and its label are persisted. Codex continues to
/// own every account's tokens and sign-in lifecycle.
nonisolated struct CodexAccountProfile: Codable, Identifiable, Equatable, Sendable {
    let id: String
    var name: String
    let homeDirectory: URL

    var isDefault: Bool { id == "codex" }

    /// The environment that makes `codex` use this account. Empty for the
    /// default account, so it keeps the CLI's own lookup.
    var environment: [String: String] {
        isDefault ? [:] : ["CODEX_HOME": homeDirectory.path]
    }

    /// The default account: `CODEX_HOME` when it is set, otherwise `~/.codex`.
    /// It keeps the plain `codex` ID, so saved preferences carry over.
    static func current(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Self {
        let custom = environment["CODEX_HOME"].flatMap { $0.isEmpty ? nil : $0 }
        let directory = custom.map {
            URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true)
        } ?? home.appendingPathComponent(".codex", isDirectory: true)
        return Self(id: "codex", name: "Default", homeDirectory: normalized(directory))
    }

    init(directory: URL, name: String? = nil) {
        let directory = Self.normalized(directory)
        id = "codex:\(Self.digest(directory.path))"
        self.name = name ?? Self.suggestedName(for: directory)
        homeDirectory = directory
    }

    private init(id: String, name: String, homeDirectory: URL) {
        self.id = id
        self.name = name
        self.homeDirectory = homeDirectory
    }

    /// Extra accounts are `~/.codex-*` folders holding their own sign-in.
    /// Backups and other similarly named folders without one are skipped.
    static func discover(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [Self] {
        let files = FileManager.default
        let candidates = (try? files.contentsOfDirectory(
            at: home,
            includingPropertiesForKeys: [.isDirectoryKey]
        )) ?? []
        return candidates.filter { url in
            url.lastPathComponent.hasPrefix(".codex-")
                && (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                && ["auth.json", "config.toml"].contains {
                    files.fileExists(atPath: url.appendingPathComponent($0).path)
                }
        }
        .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        .map { Self(directory: $0) }
    }

    /// Codex resolves symlinks in its home path before hashing it for the
    /// Keychain, so equivalent paths must collapse to one account.
    static func normalized(_ directory: URL) -> URL {
        URL(fileURLWithPath: directory.standardizedFileURL.resolvingSymlinksInPath().path, isDirectory: true)
            .standardizedFileURL
    }

    private static func suggestedName(for directory: URL) -> String {
        let name = directory.lastPathComponent
        let suffix = name.hasPrefix(".codex-") ? String(name.dropFirst(".codex-".count)) : name
        return suffix.replacingOccurrences(of: "-", with: " ").capitalized
    }

    private static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.precomposedStringWithCanonicalMapping.utf8))
            .map { String(format: "%02x", $0) }.joined()
    }
}
