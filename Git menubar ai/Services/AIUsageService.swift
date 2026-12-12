import Foundation
import Security
import SQLite3
import CryptoKit
import CommonCrypto

nonisolated enum AIUsageProvider: String, CaseIterable, Identifiable, Sendable {
    case claude, cursor, codex, kiro, antigravity

    var id: String { rawValue }

    var title: String {
        switch self {
        case .claude: return "Claude Code"
        case .cursor: return "Cursor"
        case .codex: return "Codex"
        case .kiro: return "Kiro CLI"
        case .antigravity: return "Antigravity"
        }
    }

    var logoName: String {
        switch self {
        case .claude: return "ClaudeLogo"
        case .cursor: return "CursorLogo"
        case .codex: return "CodexLogo"
        case .kiro: return "KiroLogo"
        case .antigravity: return "AntigravityLogo"
        }
    }

    var connectionHint: String {
        switch self {
        case .claude:
            return "Sign in to Claude Code with your subscription. Usage access requires the user:profile scope."
        case .cursor:
            return "Sign in to the Cursor desktop app to read your subscription usage."
        case .codex:
            return "Sign in to Codex with ChatGPT. API keys do not provide subscription limits."
        case .kiro:
            return "Sign in with kiro-cli login. API keys do not provide plan credits."
        case .antigravity:
            return "Sign in to Antigravity or the agy CLI with your Google account."
        }
    }

    /// Detects local installations without launching a process or reading any
    /// credentials. Credential access still happens only when usage refreshes.
    var isInstalled: Bool {
        let files = FileManager.default
        let home = files.homeDirectoryForCurrentUser
        let candidates: [URL]
        let executable: String

        switch self {
        case .claude:
            executable = "claude"
            candidates = [
                home.appendingPathComponent(".claude", isDirectory: true),
                home.appendingPathComponent(".local/bin/claude"),
                home.appendingPathComponent("Applications/Claude.app", isDirectory: true),
                URL(fileURLWithPath: "/Applications/Claude.app", isDirectory: true)
            ]
        case .cursor:
            executable = "cursor"
            candidates = [
                home.appendingPathComponent("Library/Application Support/Cursor", isDirectory: true),
                home.appendingPathComponent("Applications/Cursor.app", isDirectory: true),
                URL(fileURLWithPath: "/Applications/Cursor.app", isDirectory: true)
            ]
        case .codex:
            executable = "codex"
            candidates = [
                home.appendingPathComponent(".codex", isDirectory: true),
                home.appendingPathComponent(".local/bin/codex"),
                home.appendingPathComponent("Applications/Codex.app", isDirectory: true),
                URL(fileURLWithPath: "/Applications/Codex.app", isDirectory: true)
            ]
        case .kiro:
            // ~/.kiro is shared with the Kiro IDE, so it does not imply the CLI.
            executable = "kiro-cli"
            candidates = [
                home.appendingPathComponent("Library/Application Support/kiro-cli", isDirectory: true),
                home.appendingPathComponent(".local/bin/kiro-cli"),
                URL(fileURLWithPath: "/Applications/Kiro CLI.app", isDirectory: true)
            ]
        case .antigravity:
            executable = "agy"
            candidates = [
                home.appendingPathComponent(".gemini/antigravity-cli", isDirectory: true),
                home.appendingPathComponent(".local/bin/agy"),
                home.appendingPathComponent("Applications/Antigravity.app", isDirectory: true),
                URL(fileURLWithPath: "/Applications/Antigravity.app", isDirectory: true)
            ]
        }

        if candidates.contains(where: { files.fileExists(atPath: $0.path) }) {
            return true
        }

        return ProcessInfo.processInfo.environment["PATH"]?
            .split(separator: ":")
            .map(String.init)
            .map { URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent(executable) }
            .contains(where: { files.isExecutableFile(atPath: $0.path) }) == true
    }
}

nonisolated struct AIUsageWindow: Identifiable, Sendable {
    let id: String
    let title: String
    let usedPercent: Double?
    let resetsAt: Date?
    let detail: String?
    /// Length of the limit window, used to show how much of it has elapsed.
    var duration: TimeInterval? = nil
    /// Shown as a full card even when the ID is not a standard limit.
    var isProminent = false
}

nonisolated struct AIUsageSnapshot: Sendable {
    let plan: String?
    let windows: [AIUsageWindow]
    let fetchedAt: Date
    /// One-time limit resets saved to the account, waiting to be used.
    var resets: [AIUsageResetCredit] = []
}

/// A saved limit reset, such as a Claude launch reset or a Codex banked
/// reset. Using one restores the limits it covers right away.
nonisolated struct AIUsageResetCredit: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    /// What the reset restores.
    let detail: String
    /// The provider's own description of the offer.
    let label: String?
    let expiresAt: Date?
    /// Resets left in this offer.
    let count: Int
    /// Why the reset cannot be used right now. Nil when it can.
    let unavailableReason: String?
    /// Consequences to confirm before using it.
    let warning: String

    var isUsable: Bool { unavailableReason == nil }
}

nonisolated struct AIUsageResetResult: Equatable, Sendable {
    /// True when the limits were restored, or the reset had already been used
    /// by this same request.
    let restored: Bool
    let message: String
}

nonisolated enum AIUsageError: Error, LocalizedError, Sendable {
    case signInRequired(AIUsageProvider)
    case credentialAccessDenied(AIUsageProvider)
    case expiredCredentials(AIUsageProvider)
    /// The sign-in is encrypted with a Keychain key the user has not yet let
    /// this app read. Only the user's click may open the macOS prompt.
    case keychainApprovalRequired(AIUsageProvider)
    case missingScope
    case invalidResponse
    case networkUnavailable
    case timedOut
    case redirectRejected
    case serviceUnavailable
    case cancelled
    case rateLimited(Date)

    var retryAt: Date? {
        if case .rateLimited(let date) = self { return date }
        return nil
    }

    var errorDescription: String? {
        switch self {
        case .signInRequired(let provider):
            return "Subscription credentials are unavailable or were rejected. \(provider.connectionHint)"
        case .credentialAccessDenied(let provider):
            return "Could not read \(provider.title) credentials. Check local file permissions or allow this app access in Keychain Access, then retry. No credential prompt was opened."
        case .expiredCredentials(let provider):
            return "Your \(provider.title) session has expired. Sign in again in \(provider.title), then retry."
        case .keychainApprovalRequired(let provider):
            return "\(provider.title) encrypts its saved sign-in. Allow Keychain access so CodeBarAI can read it."
        case .missingScope:
            return "Claude Code credentials need the user:profile scope. Sign in again in Claude Code, then retry."
        case .invalidResponse:
            return "The provider returned an unsupported usage response."
        case .networkUnavailable:
            return "Could not reach the usage service. Check your connection and retry."
        case .timedOut:
            return "The usage request timed out. Please retry."
        case .redirectRejected:
            return "The usage service requested a redirect. It was blocked to protect your credentials."
        case .serviceUnavailable:
            return "The usage service is temporarily unavailable. Please retry later."
        case .cancelled:
            return "The usage request was cancelled."
        case .rateLimited:
            return "The usage service is rate limiting requests. Wait until the retry time before trying again."
        }
    }
}

nonisolated protocol AIUsageLoading: Sendable {
    func load(_ provider: AIUsageProvider, claudeProfile: ClaudeAccountProfile?) async throws -> AIUsageSnapshot
    /// Loads one Kiro account. Defaults to the single-account load, which
    /// reads Kiro CLI's default sign-in.
    func load(
        _ provider: AIUsageProvider,
        claudeProfile: ClaudeAccountProfile?,
        kiroProfile: KiroAccountProfile?
    ) async throws -> AIUsageSnapshot
    /// Loads one Codex or Kiro account. Defaults to the Kiro-aware load,
    /// which reads Codex's default sign-in.
    func load(
        _ provider: AIUsageProvider,
        claudeProfile: ClaudeAccountProfile?,
        kiroProfile: KiroAccountProfile?,
        codexProfile: CodexAccountProfile?
    ) async throws -> AIUsageSnapshot
    /// Uses one saved reset. `requestID` makes a retry of the same attempt
    /// safe: the provider redeems at most one reset per ID.
    func redeemReset(
        _ credit: AIUsageResetCredit,
        provider: AIUsageProvider,
        claudeProfile: ClaudeAccountProfile?,
        requestID: String
    ) async throws -> AIUsageResetResult
    /// Uses one saved reset of a specific Codex account. Defaults to the
    /// reset of Codex's default sign-in.
    func redeemReset(
        _ credit: AIUsageResetCredit,
        provider: AIUsageProvider,
        claudeProfile: ClaudeAccountProfile?,
        codexProfile: CodexAccountProfile?,
        requestID: String
    ) async throws -> AIUsageResetResult
    /// Reads the Keychain key a provider's saved sign-in is encrypted with.
    /// macOS may ask the user first, so call this only from a user action.
    func allowKeychainAccess(for provider: AIUsageProvider) async throws
}

extension AIUsageLoading {
    func load(
        _ provider: AIUsageProvider,
        claudeProfile: ClaudeAccountProfile?,
        kiroProfile: KiroAccountProfile?
    ) async throws -> AIUsageSnapshot {
        try await load(provider, claudeProfile: claudeProfile)
    }

    func load(
        _ provider: AIUsageProvider,
        claudeProfile: ClaudeAccountProfile?,
        kiroProfile: KiroAccountProfile?,
        codexProfile: CodexAccountProfile?
    ) async throws -> AIUsageSnapshot {
        try await load(provider, claudeProfile: claudeProfile, kiroProfile: kiroProfile)
    }

    func redeemReset(
        _ credit: AIUsageResetCredit,
        provider: AIUsageProvider,
        claudeProfile: ClaudeAccountProfile?,
        codexProfile: CodexAccountProfile?,
        requestID: String
    ) async throws -> AIUsageResetResult {
        try await redeemReset(credit, provider: provider, claudeProfile: claudeProfile, requestID: requestID)
    }

    func allowKeychainAccess(for provider: AIUsageProvider) async throws {
        throw AIUsageError.serviceUnavailable
    }

    func redeemReset(
        _ credit: AIUsageResetCredit,
        provider: AIUsageProvider,
        claudeProfile: ClaudeAccountProfile?,
        requestID: String
    ) async throws -> AIUsageResetResult {
        throw AIUsageError.serviceUnavailable
    }
}

actor AIUsageService: AIUsageLoading {
    /// Each account owns a separate cache entry. A rejection must never evict
    /// another account's token or make a refresh fall back to that account.
    private var claudeCache: [String: (token: String, expiresAt: Date?)] = [:]
    /// Organization IDs by account, needed to claim a Claude reset.
    private var claudeOrganizations: [String: String] = [:]
    /// Last time `kiro-cli` was asked to renew each account's expired
    /// sign-in, so a broken login does not launch the CLI on every refresh.
    private var kiroRenewalAttemptedAt: [String: Date] = [:]
    /// AES key derived from Cursor's "Cursor Safe Storage" Keychain password.
    /// Held in memory only, so the Keychain is read at most once per launch.
    private var cursorStorageKey: Data?
    /// Antigravity access token renewed by this app, held in memory only.
    private var antigravityCache: (token: String, expiresAt: Date)?
    /// Antigravity's OAuth client secret, read from its installed binary.
    private var antigravityClientSecret: String?

    func load(_ provider: AIUsageProvider, claudeProfile: ClaudeAccountProfile? = nil) async throws -> AIUsageSnapshot {
        try await load(provider, claudeProfile: claudeProfile, kiroProfile: nil)
    }

    func load(
        _ provider: AIUsageProvider,
        claudeProfile: ClaudeAccountProfile?,
        kiroProfile: KiroAccountProfile?
    ) async throws -> AIUsageSnapshot {
        try await load(provider, claudeProfile: claudeProfile, kiroProfile: kiroProfile, codexProfile: nil)
    }

    func load(
        _ provider: AIUsageProvider,
        claudeProfile: ClaudeAccountProfile?,
        kiroProfile: KiroAccountProfile?,
        codexProfile: CodexAccountProfile?
    ) async throws -> AIUsageSnapshot {
        let profile = claudeProfile ?? .current()
        let kiroProfile = kiroProfile ?? .current()
        let codexProfile = codexProfile ?? .current()
        let request = try await mapErrors {
            try await self.makeRequest(
                for: provider,
                claudeProfile: profile,
                kiroProfile: kiroProfile,
                codexProfile: codexProfile
            )
        }
        let data = try await send(request, provider: provider, claudeProfile: profile)
        var snapshot = try Self.parse(data, for: provider)
        // Codex lists reset details separately. Ask only when the usage
        // response says one exists, and never fail the usage read over it.
        if provider == .codex, Self.codexResetCount(data) > 0,
           let request = try? codexRequest(
               "https://chatgpt.com/backend-api/wham/rate-limit-reset-credits",
               profile: codexProfile
           ),
           let details = try? await send(request, provider: .codex, claudeProfile: profile) {
            snapshot.resets = Self.parseCodexResets(details)
        }
        // The plan name comes from a second call. Usage still shows without it.
        if provider == .antigravity,
           let request = try? await antigravityRequest("loadCodeAssist", body: [
               "metadata": ["ideType": "ANTIGRAVITY", "platform": "PLATFORM_UNSPECIFIED", "pluginType": "GEMINI"]
           ]),
           let data = try? await send(request, provider: .antigravity, claudeProfile: profile),
           let plan = Self.parseAntigravityPlan(data) {
            snapshot = AIUsageSnapshot(plan: plan, windows: snapshot.windows, fetchedAt: snapshot.fetchedAt, resets: snapshot.resets)
        }
        return snapshot
    }

    func redeemReset(
        _ credit: AIUsageResetCredit,
        provider: AIUsageProvider,
        claudeProfile: ClaudeAccountProfile?,
        requestID: String
    ) async throws -> AIUsageResetResult {
        try await redeemReset(credit, provider: provider, claudeProfile: claudeProfile, codexProfile: nil, requestID: requestID)
    }

    func redeemReset(
        _ credit: AIUsageResetCredit,
        provider: AIUsageProvider,
        claudeProfile: ClaudeAccountProfile?,
        codexProfile: CodexAccountProfile?,
        requestID: String
    ) async throws -> AIUsageResetResult {
        guard Self.safeRequestID(requestID) else { throw AIUsageError.invalidResponse }
        let profile = claudeProfile ?? .current()
        let codexProfile = codexProfile ?? .current()
        switch provider {
        case .claude:
            // Claude Code accepts only these grant IDs; anything else did not
            // come from the usage response.
            guard Self.matches(credit.id, maxLength: 40, extra: "_-", lowercaseOnly: true) else {
                throw AIUsageError.invalidResponse
            }
            let organization = try await claudeOrganization(for: profile)
            var request = try await claudeRequest(
                "https://api.anthropic.com/api/organizations/\(organization)/reset_rate_limits",
                profile: profile
            )
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "program": "cedar_ember", "grant_id": credit.id, "request_id": requestID
            ])
            let data = try await send(request, provider: .claude, claudeProfile: profile)
            return try Self.parseClaudeResetResult(data)
        case .codex:
            guard Self.safeIdentifier(credit.id) else { throw AIUsageError.invalidResponse }
            var request = try await mapErrors {
                try self.codexRequest(
                    "https://chatgpt.com/backend-api/wham/rate-limit-reset-credits/consume",
                    profile: codexProfile
                )
            }
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "redeem_request_id": requestID, "credit_id": credit.id
            ])
            let data = try await send(request, provider: .codex, claudeProfile: profile)
            return try Self.parseCodexResetResult(data)
        case .cursor, .kiro, .antigravity:
            throw AIUsageError.serviceUnavailable
        }
    }

    /// Runs credential and request setup with the same error mapping as the
    /// network call.
    private func mapErrors<T: Sendable>(_ body: () async throws -> T) async throws -> T {
        do {
            try Task.checkCancellation()
            return try await body()
        } catch let error as AIUsageError {
            throw error
        } catch is CancellationError {
            throw AIUsageError.cancelled
        } catch {
            throw AIUsageError.networkUnavailable
        }
    }

    private func send(_ request: URLRequest, provider: AIUsageProvider, claudeProfile profile: ClaudeAccountProfile) async throws -> Data {
        let (data, response) = try await perform(request)
        switch response.statusCode {
        case 200..<300:
            return data
        case 300..<400:
            throw AIUsageError.redirectRejected
        case 401, 403:
            if provider == .claude {
                claudeCache.removeValue(forKey: cacheKey(for: profile))
                claudeOrganizations.removeValue(forKey: cacheKey(for: profile))
            }
            if provider == .antigravity { antigravityCache = nil }
            throw AIUsageError.signInRequired(provider)
        case 429:
            throw AIUsageError.rateLimited(Self.retryDate(response, now: Date()))
        default:
            throw AIUsageError.serviceUnavailable
        }
    }

    /// Sends a request on an ephemeral session that refuses redirects, and
    /// maps transport failures. Callers interpret the status code.
    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            try Task.checkCancellation()
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.httpCookieAcceptPolicy = .never
            configuration.urlCredentialStorage = nil
            configuration.urlCache = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.timeoutIntervalForRequest = 20
            configuration.timeoutIntervalForResource = 20
            let session = URLSession(
                configuration: configuration,
                delegate: AIUsageRedirectDelegate(),
                delegateQueue: nil
            )
            defer { session.invalidateAndCancel() }
            let (data, response) = try await session.data(for: request)
            try Task.checkCancellation()
            guard let response = response as? HTTPURLResponse else {
                throw AIUsageError.invalidResponse
            }
            return (data, response)
        } catch let error as AIUsageError {
            throw error
        } catch is CancellationError {
            throw AIUsageError.cancelled
        } catch let error as URLError {
            switch error.code {
            case .timedOut: throw AIUsageError.timedOut
            case .cancelled: throw AIUsageError.cancelled
            default: throw AIUsageError.networkUnavailable
            }
        } catch {
            throw AIUsageError.networkUnavailable
        }
    }

    nonisolated static func parse(
        _ data: Data,
        for provider: AIUsageProvider,
        now: Date = Date()
    ) throws -> AIUsageSnapshot {
        guard let root = jsonObject(data) else { throw AIUsageError.invalidResponse }
        switch provider {
        case .claude:
            let week: TimeInterval = 7 * 86_400
            let definitions: [(String, String, TimeInterval)] = [
                ("five_hour", "5 hours", 5 * 3_600),
                ("seven_day", "7 days", week),
                ("seven_day_sonnet", "Sonnet · 7 days", week),
                ("seven_day_opus", "Opus · 7 days", week)
            ]
            let windows = definitions.compactMap { key, title, duration -> AIUsageWindow? in
                guard let window = root[key] as? [String: Any] else { return nil }
                return AIUsageWindow(
                    id: key,
                    title: title,
                    usedPercent: nonnegative(window["utilization"]),
                    resetsAt: isoDate(window["resets_at"]),
                    detail: nil,
                    duration: duration
                )
            }
            return AIUsageSnapshot(plan: nil, windows: windows, fetchedAt: now, resets: parseClaudeResets(root["cedar_ember"], now: now))
        case .codex:
            let limits = root["rate_limit"] as? [String: Any] ?? [:]
            let definitions = [("primary_window", "Primary window"), ("secondary_window", "Secondary window")]
            let windows = definitions.compactMap { key, fallback -> AIUsageWindow? in
                guard let window = limits[key] as? [String: Any] else { return nil }
                return AIUsageWindow(
                    id: key,
                    title: durationTitle(window["limit_window_seconds"]) ?? fallback,
                    usedPercent: nonnegative(window["used_percent"]),
                    resetsAt: epochDate(window["reset_at"]),
                    detail: nil,
                    duration: number(window["limit_window_seconds"]).flatMap { $0 > 0 ? $0 : nil }
                )
            }
            return AIUsageSnapshot(plan: displayText(root["plan_type"]), windows: windows, fetchedAt: now)
        case .cursor:
            return parseCursor(root, now: now)
        case .kiro:
            return parseKiro(root, now: now)
        case .antigravity:
            return parseAntigravity(root, now: now)
        }
    }

    private func makeRequest(
        for provider: AIUsageProvider,
        claudeProfile: ClaudeAccountProfile,
        kiroProfile: KiroAccountProfile,
        codexProfile: CodexAccountProfile
    ) async throws -> URLRequest {
        switch provider {
        case .claude:
            // `cedar_ember=1` adds the account's saved limit resets.
            return try await claudeRequest("https://api.anthropic.com/api/oauth/usage?cedar_ember=1", profile: claudeProfile)
        case .codex:
            return try codexRequest("https://chatgpt.com/backend-api/wham/usage", profile: codexProfile)
        case .cursor:
            var request = try Self.usageRequest("https://cursor.com/api/usage-summary")
            request.setValue(try await cursorCookie(), forHTTPHeaderField: "Cookie")
            return request
        case .kiro:
            let credentials = try await kiroCredentials(for: kiroProfile)
            var components = URLComponents()
            components.scheme = "https"
            components.host = "q.\(credentials.region).amazonaws.com"
            components.path = "/getUsageLimits"
            components.queryItems = [
                URLQueryItem(name: "origin", value: "AI_EDITOR"),
                URLQueryItem(name: "resourceType", value: "AGENTIC_REQUEST")
            ] + (credentials.profileArn.map { [URLQueryItem(name: "profileArn", value: $0)] } ?? [])
            guard let endpoint = components.string else { throw AIUsageError.invalidResponse }
            var request = try Self.usageRequest(endpoint)
            request.setValue("Bearer \(credentials.token)", forHTTPHeaderField: "Authorization")
            return request
        case .antigravity:
            return try await antigravityRequest("fetchAvailableModels", body: [:])
        }
    }

    nonisolated private static func usageRequest(_ endpoint: String) throws -> URLRequest {
        guard let url = URL(string: endpoint) else { throw AIUsageError.invalidResponse }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private func claudeRequest(_ endpoint: String, profile: ClaudeAccountProfile) async throws -> URLRequest {
        var request = try Self.usageRequest(endpoint)
        request.setValue("Bearer \(try await claudeToken(for: profile))", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        // The service offers saved resets only to Claude Code, which it
        // recognizes by this user agent and a current version.
        request.setValue("claude-cli/\(Self.claudeCodeVersion) (external, cli)", forHTTPHeaderField: "User-Agent")
        return request
    }

    private func codexRequest(_ endpoint: String, profile: CodexAccountProfile) throws -> URLRequest {
        var request = try Self.usageRequest(endpoint)
        let credentials = try Self.codexCredentials(for: profile)
        request.setValue("Bearer \(credentials.token)", forHTTPHeaderField: "Authorization")
        if let account = credentials.account {
            request.setValue(account, forHTTPHeaderField: "ChatGPT-Account-Id")
        }
        return request
    }

    /// The newest Claude Code installed by its native installer, or a recent
    /// release when none is found.
    nonisolated static let claudeCodeVersion: String = {
        let versions = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/share/claude/versions", isDirectory: true)
        let installed = ((try? FileManager.default.contentsOfDirectory(atPath: versions.path)) ?? [])
            .compactMap { name -> [Int]? in
                let parts = name.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
                guard parts.count == 3, parts.allSatisfy({ $0 != nil && $0! >= 0 }) else { return nil }
                return parts.compactMap { $0 }
            }
            .max { $0.lexicographicallyPrecedes($1) }
        return installed.map { $0.map(String.init).joined(separator: ".") } ?? "2.1.319"
    }()

    /// Resets are claimed per organization. Its ID comes from the account's
    /// own profile, so each Claude account claims only its own reset.
    private func claudeOrganization(for profile: ClaudeAccountProfile) async throws -> String {
        let key = cacheKey(for: profile)
        if let cached = claudeOrganizations[key] { return cached }
        let request = try await claudeRequest("https://api.anthropic.com/api/oauth/profile", profile: profile)
        let data = try await send(request, provider: .claude, claudeProfile: profile)
        guard let root = Self.jsonObject(data),
              let organization = root["organization"] as? [String: Any],
              let id = organization["uuid"] as? String,
              Self.matches(id, maxLength: 64, extra: "-", lowercaseOnly: false) else {
            throw AIUsageError.invalidResponse
        }
        claudeOrganizations[key] = id
        return id
    }

    private func cacheKey(for profile: ClaudeAccountProfile) -> String {
        "\(profile.id)|\(profile.keychainService)"
    }

    private func claudeToken(for profile: ClaudeAccountProfile) async throws -> String {
        let key = cacheKey(for: profile)
        if let cached = claudeCache[key], cached.expiresAt.map({ $0 > Date().addingTimeInterval(60) }) ?? true {
            return cached.token
        }
        let credentials = try await Self.readClaudeCredentials(for: profile)
        claudeCache[key] = credentials
        return credentials.token
    }

    nonisolated static func readClaudeCredentials(
        for profile: ClaudeAccountProfile,
        keychainReader: @Sendable (String) async throws -> Data? = { try await claudeKeychainItem(service: $0) }
    ) async throws -> (token: String, expiresAt: Date?) {
        var fileError: AIUsageError = .signInRequired(.claude)
        do {
            let data = try credentialFile(profile.configDirectory.appendingPathComponent(".credentials.json"), provider: .claude)
            return try Self.validateClaude(data)
        } catch let error as AIUsageError {
            fileError = error
        } catch {
            fileError = .credentialAccessDenied(.claude)
        }
        if let data = try await keychainReader(profile.keychainService) {
            return try Self.validateClaude(data)
        }
        throw fileError
    }

    /// Claude Code writes its keychain item with `/usr/bin/security`, and every
    /// rewrite (on each token refresh) resets the item's access list to trust
    /// only that tool. Reading through it therefore never shows a keychain
    /// prompt, whereas `SecItemCopyMatching` from this app would prompt again
    /// after every refresh or rebuild.
    nonisolated private static func claudeKeychainItem(service: String) async throws -> Data? {
        try await securityPassword(service: service, account: nil, provider: .claude)
    }

    /// Reads a Keychain password through `/usr/bin/security`. Never prompts
    /// when the item trusts that tool, as items written by it do.
    nonisolated private static func securityPassword(
        service: String,
        account: String?,
        provider: AIUsageProvider
    ) async throws -> Data? {
        let output: ProcessOutput
        do {
            output = try await ProcessRunner.run(
                executableURL: URL(fileURLWithPath: "/usr/bin/security"),
                arguments: ["find-generic-password", "-s", service] + (account.map { ["-a", $0] } ?? []) + ["-w"],
                timeout: 10
            )
        } catch {
            throw AIUsageError.credentialAccessDenied(provider)
        }
        // 44 is errSecItemNotFound's exit status.
        if output.exitCode == 44 { return nil }
        guard output.isSuccess else { throw AIUsageError.credentialAccessDenied(provider) }
        return Data(output.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
    }

    /// Reads one account's sign-in: `auth.json` in its Codex home, or the
    /// Keychain item Codex names after that home's path. Never falls back to
    /// another account's sign-in.
    nonisolated static func codexCredentials(for profile: CodexAccountProfile) throws -> (token: String, account: String?) {
        let home = profile.homeDirectory
        var fileError: AIUsageError = .signInRequired(.codex)
        do {
            let data = try Self.credentialFile(home.appendingPathComponent("auth.json"), provider: .codex)
            return try Self.validateCodex(data)
        } catch let error as AIUsageError {
            fileError = error
        } catch {
            fileError = .credentialAccessDenied(.codex)
        }
        let hash = SHA256.hash(data: Data(home.path.utf8))
            .map { String(format: "%02x", $0) }.joined()
        if let data = try codexKeychainItem(account: "cli|\(hash.prefix(16))") {
            return try Self.validateCodex(data)
        }
        throw fileError
    }

    nonisolated private static func credentialFile(_ url: URL, provider: AIUsageProvider) throws -> Data {
        do {
            return try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            throw AIUsageError.signInRequired(provider)
        } catch {
            throw AIUsageError.credentialAccessDenied(provider)
        }
    }

    /// Codex's Keychain sign-in, used when `auth.json` is missing.
    nonisolated private static func codexKeychainItem(account: String) throws -> Data? {
        try keychain(service: "Codex Auth", account: account, provider: .codex)
    }

    nonisolated private static func keychain(service: String, account: String?, provider: AIUsageProvider) throws -> Data? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail
        ]
        if let account { query[kSecAttrAccount as String] = account }
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw AIUsageError.credentialAccessDenied(provider)
        }
        return data
    }

    private func cursorCookie() async throws -> String {
        let stored = try Self.cursorStoredAccessToken()
        var token = stored
        if stored.hasPrefix(Self.cursorEncryptedPrefix) {
            let key = try await cursorSafeStorageKey(prompting: false)
            guard let decrypted = Self.decryptCursorToken(stored, key: key) else {
                // The key no longer opens the token, as after Cursor resets its storage.
                cursorStorageKey = nil
                throw AIUsageError.signInRequired(.cursor)
            }
            token = decrypted
        }
        guard let payload = Self.jwtPayload(token),
              let subject = payload["sub"] as? String,
              let user = subject.split(separator: "|", omittingEmptySubsequences: false).last.map(String.init),
              Self.safeIdentifier(user),
              let expiry = Self.epochDate(payload["exp"]) else {
            throw AIUsageError.signInRequired(.cursor)
        }
        guard expiry > Date() else { throw AIUsageError.expiredCredentials(.cursor) }
        return "WorkosCursorSessionToken=\(user)%3A%3A\(token)"
    }

    /// Cursor's saved access token: a JWT, or since Cursor 3 the same JWT
    /// encrypted at rest (`cursor-safe-storage:v1:…`).
    nonisolated private static func cursorStoredAccessToken() throws -> String {
        let path = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/state.vscdb").path
        var database: OpaquePointer?
        let result = sqlite3_open_v2(path, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil)
        defer { if let database { sqlite3_close(database) } }
        guard result == SQLITE_OK, let database else {
            throw AIUsageError.credentialAccessDenied(.cursor)
        }
        sqlite3_busy_timeout(database, 1000)
        var statement: OpaquePointer?
        defer { if let statement { sqlite3_finalize(statement) } }
        guard sqlite3_prepare_v2(
            database,
            "SELECT value FROM ItemTable WHERE key = 'cursorAuth/accessToken' LIMIT 1",
            -1,
            &statement,
            nil
        ) == SQLITE_OK, let statement else {
            throw AIUsageError.credentialAccessDenied(.cursor)
        }
        let step = sqlite3_step(statement)
        if step == SQLITE_DONE { throw AIUsageError.signInRequired(.cursor) }
        guard step == SQLITE_ROW else { throw AIUsageError.credentialAccessDenied(.cursor) }
        let type = sqlite3_column_type(statement, 0)
        guard type == SQLITE_TEXT || type == SQLITE_BLOB,
              let bytes = sqlite3_column_blob(statement, 0) else {
            throw AIUsageError.signInRequired(.cursor)
        }
        let count = Int(sqlite3_column_bytes(statement, 0))
        guard count > 0, count <= 1_048_576 else { throw AIUsageError.signInRequired(.cursor) }
        let data = Data(bytes: bytes, count: count)
        let candidates = [String(data: data, encoding: .utf8), String(data: data, encoding: .utf16LittleEndian)]
        guard let token = candidates.compactMap({ $0 }).map({ value in
            value.trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}\0"))
        }).first(where: { Self.jwtPayload($0) != nil || $0.hasPrefix(cursorEncryptedPrefix) }) else {
            throw AIUsageError.signInRequired(.cursor)
        }
        return token
    }

    // MARK: Cursor safe storage

    nonisolated static let cursorEncryptedPrefix = "cursor-safe-storage:v1:"
    nonisolated private static let cursorKeychainApprovedKey = "usage.cursor.keychainApproved"

    /// Reads Cursor's "Cursor Safe Storage" password through `/usr/bin/security`,
    /// like the Claude Keychain item. "Always Allow" then trusts that Apple
    /// tool, so the approval survives updates of this app.
    ///
    /// The first read shows a macOS prompt, so it happens only with
    /// `prompting`, from the user's click. Background refreshes read it only
    /// after the user approved once, and stop if access is later refused.
    private func cursorSafeStorageKey(prompting: Bool) async throws -> Data {
        if let cursorStorageKey { return cursorStorageKey }
        let defaults = UserDefaults.standard
        guard prompting || defaults.bool(forKey: Self.cursorKeychainApprovedKey) else {
            throw AIUsageError.keychainApprovalRequired(.cursor)
        }
        let output: ProcessOutput
        do {
            output = try await ProcessRunner.run(
                executableURL: URL(fileURLWithPath: "/usr/bin/security"),
                arguments: ["find-generic-password", "-s", "Cursor Safe Storage", "-a", "Cursor Key", "-w"],
                // Leave time to answer the prompt.
                timeout: prompting ? 120 : 10
            )
        } catch {
            defaults.set(false, forKey: Self.cursorKeychainApprovedKey)
            throw AIUsageError.keychainApprovalRequired(.cursor)
        }
        // 44 is errSecItemNotFound: Cursor has never saved an encrypted sign-in.
        if output.exitCode == 44 { throw AIUsageError.signInRequired(.cursor) }
        let password = output.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard output.isSuccess, !password.isEmpty, let key = Self.cursorKey(password: Data(password.utf8)) else {
            defaults.set(false, forKey: Self.cursorKeychainApprovedKey)
            throw AIUsageError.keychainApprovalRequired(.cursor)
        }
        cursorStorageKey = key
        defaults.set(true, forKey: Self.cursorKeychainApprovedKey)
        return key
    }

    func allowKeychainAccess(for provider: AIUsageProvider) async throws {
        guard provider == .cursor else { throw AIUsageError.serviceUnavailable }
        cursorStorageKey = nil
        _ = try await cursorSafeStorageKey(prompting: true)
    }

    /// Electron's safeStorage key on macOS: PBKDF2-HMAC-SHA1 of the Keychain
    /// password, salt "saltysalt", 1,003 rounds, 16 bytes.
    nonisolated static func cursorKey(password: Data) -> Data? {
        var key = Data(count: kCCKeySizeAES128)
        let salt = Array("saltysalt".utf8)
        let status = key.withUnsafeMutableBytes { keyBytes in
            password.withUnsafeBytes { passwordBytes in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    passwordBytes.baseAddress?.assumingMemoryBound(to: CChar.self), password.count,
                    salt, salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003,
                    keyBytes.baseAddress?.assumingMemoryBound(to: UInt8.self), kCCKeySizeAES128
                )
            }
        }
        return status == kCCSuccess ? key : nil
    }

    /// Opens `cursor-safe-storage:v1:<base64>`, where the base64 holds
    /// Electron's `v10` prefix and AES-128-CBC ciphertext with an IV of 16
    /// spaces. Returns the JWT inside, or `nil` if it does not open.
    nonisolated static func decryptCursorToken(_ value: String, key: Data) -> String? {
        guard value.hasPrefix(cursorEncryptedPrefix), key.count == kCCKeySizeAES128 else { return nil }
        var encoded = String(value.dropFirst(cursorEncryptedPrefix.count))
        encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
        guard let blob = Data(base64Encoded: encoded), blob.starts(with: Array("v10".utf8)) else { return nil }
        let cipher = Data(blob.dropFirst(3))
        guard !cipher.isEmpty, cipher.count % kCCBlockSizeAES128 == 0 else { return nil }

        let iv = [UInt8](repeating: 0x20, count: kCCBlockSizeAES128)
        var plain = Data(count: cipher.count)
        var length = 0
        let status = plain.withUnsafeMutableBytes { plainBytes in
            cipher.withUnsafeBytes { cipherBytes in
                key.withUnsafeBytes { keyBytes in
                    CCCrypt(
                        CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                        keyBytes.baseAddress, key.count, iv,
                        cipherBytes.baseAddress, cipher.count,
                        plainBytes.baseAddress, cipher.count, &length
                    )
                }
            }
        }
        guard status == kCCSuccess,
              let text = String(data: plain.prefix(length), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"\0")))
        else { return nil }
        if jwtPayload(text) != nil { return text }
        // Tolerate a wrapper around the token, such as JSON.
        guard let range = text.range(of: #"eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+"#, options: .regularExpression)
        else { return nil }
        let token = String(text[range])
        return jwtPayload(token) != nil ? token : nil
    }

    nonisolated struct KiroCredentials: Sendable {
        let token: String
        let expiresAt: Date?
        let region: String
        let profileArn: String?
    }

    /// The access token lasts about an hour and Kiro CLI renews it only while
    /// it runs. Renewal is left to the CLI: refreshing here would rotate the
    /// refresh token behind its back and sign it out. `kiro-cli whoami` loads
    /// the saved login, which renews and saves an expired token.
    /// A second account is renewed by pointing the CLI at its own database,
    /// never at the default one.
    private func kiroCredentials(for profile: KiroAccountProfile) async throws -> KiroCredentials {
        let database = profile.database
        let credentials = try Self.readKiroCredentials(database: database)
        if credentials.expiresAt.map({ $0 > Date().addingTimeInterval(60) }) ?? true {
            return credentials
        }
        guard kiroRenewalAttemptedAt[profile.id].map({ Date().timeIntervalSince($0) > 600 }) ?? true,
              let executable = Self.kiroExecutable() else {
            throw AIUsageError.expiredCredentials(.kiro)
        }
        kiroRenewalAttemptedAt[profile.id] = Date()
        _ = try? await ProcessRunner.run(
            executableURL: executable,
            arguments: ["whoami", "--format", "json"],
            environment: profile.environment.isEmpty
                ? nil
                : ProcessInfo.processInfo.environment.merging(profile.environment) { $1 },
            timeout: 20
        )
        let renewed = try Self.readKiroCredentials(database: database)
        guard renewed.expiresAt.map({ $0 > Date() }) ?? true else {
            throw AIUsageError.expiredCredentials(.kiro)
        }
        return renewed
    }

    nonisolated private static func kiroExecutable() -> URL? {
        let files = FileManager.default
        let candidates = [
            files.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/kiro-cli"),
            URL(fileURLWithPath: "/Applications/Kiro CLI.app/Contents/MacOS/kiro-cli"),
            URL(fileURLWithPath: "/opt/homebrew/bin/kiro-cli"),
            URL(fileURLWithPath: "/usr/local/bin/kiro-cli")
        ] + (ProcessInfo.processInfo.environment["PATH"]?
            .split(separator: ":")
            .map { URL(fileURLWithPath: String($0), isDirectory: true).appendingPathComponent("kiro-cli") } ?? [])
        return candidates.first { files.isExecutableFile(atPath: $0.path) }
    }

    nonisolated static func readKiroCredentials(database url: URL) throws -> KiroCredentials {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw AIUsageError.signInRequired(.kiro)
        }
        var database: OpaquePointer?
        let result = sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil)
        defer { if let database { sqlite3_close(database) } }
        guard result == SQLITE_OK, let database else {
            throw AIUsageError.credentialAccessDenied(.kiro)
        }
        sqlite3_busy_timeout(database, 1000)

        // Each login method (IAM Identity Center, social, external IdP) saves
        // its token under its own key. Use the one that lasts longest.
        let tokens = try ["kirocli:odic:token", "kirocli:social:token", "kirocli:external-idp:token"]
            .compactMap { try kiroValue(database, table: "auth_kv", key: $0) }
            .compactMap { jsonObject($0) }
            .compactMap { root -> ([String: Any], String, Date?)? in
                guard let token = (root["access_token"] ?? root["accessToken"]) as? String,
                      safeKiroToken(token) else { return nil }
                let expiry = root["expires_at"] ?? root["expiresAt"]
                return (root, token, flexibleDate(expiry))
            }
        guard let best = tokens.max(by: {
            ($0.2 ?? .distantPast) < ($1.2 ?? .distantPast)
        }) else {
            throw AIUsageError.signInRequired(.kiro)
        }
        let (root, token, expiresAt) = best

        let profile = try kiroValue(database, table: "state", key: "api.codewhisperer.profile")
            .flatMap { jsonObject($0) }
        let profileArn = [root["profile_arn"], root["profileArn"], profile?["arn"]]
            .compactMap { $0 as? String }
            .first(where: safeArn)
        let arnRegion = profileArn.map { $0.split(separator: ":", omittingEmptySubsequences: false) }
            .flatMap { $0.count > 3 ? String($0[3]) : nil }
        let region = [arnRegion, root["region"] as? String].compactMap { $0 }.first(where: safeRegion) ?? "us-east-1"
        return KiroCredentials(token: token, expiresAt: expiresAt, region: region, profileArn: profileArn)
    }

    nonisolated private static func kiroValue(_ database: OpaquePointer, table: String, key: String) throws -> Data? {
        var statement: OpaquePointer?
        defer { if let statement { sqlite3_finalize(statement) } }
        // The table name is one of two constants; the key is bound.
        guard sqlite3_prepare_v2(database, "SELECT value FROM \(table) WHERE key = ?1 LIMIT 1", -1, &statement, nil) == SQLITE_OK,
              let statement else {
            // A database from an older CLI may lack the table.
            return nil
        }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard sqlite3_bind_text(statement, 1, key, -1, transient) == SQLITE_OK else {
            throw AIUsageError.credentialAccessDenied(.kiro)
        }
        let step = sqlite3_step(statement)
        if step == SQLITE_DONE { return nil }
        guard step == SQLITE_ROW else { throw AIUsageError.credentialAccessDenied(.kiro) }
        let count = Int(sqlite3_column_bytes(statement, 0))
        guard count > 0, count <= 1_048_576, let bytes = sqlite3_column_blob(statement, 0) else { return nil }
        return Data(bytes: bytes, count: count)
    }

    /// AWS SSO access tokens are base64 segments joined by colons.
    nonisolated private static func safeKiroToken(_ text: String) -> Bool {
        let segments = text.split(separator: ":", omittingEmptySubsequences: false)
        return segments.count <= 8 && segments.allSatisfy { safeToken(String($0)) }
    }

    nonisolated private static func safeArn(_ text: String) -> Bool {
        text.hasPrefix("arn:aws") && text.utf8.count <= 256 && text.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || ":/-_.".utf8.contains($0)
        }
    }

    /// The region becomes part of the request host, so only plain region
    /// names such as `us-east-1` are accepted.
    nonisolated private static func safeRegion(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.count <= 32 && text.utf8.allSatisfy {
            (97...122).contains($0) || (48...57).contains($0) || $0 == 45
        } && text.first?.isLetter == true
    }

    /// Kiro CLI writes ISO 8601 dates with microseconds, which
    /// `ISO8601DateFormatter` does not always accept.
    nonisolated private static func flexibleDate(_ value: Any?) -> Date? {
        if let date = epochDate(value) { return date }
        guard let text = value as? String else { return nil }
        if let date = isoDate(text) { return date }
        let trimmed = text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return isoDate(trimmed)
    }

    // MARK: Antigravity

    nonisolated struct AntigravityCredentials: Sendable {
        let accessToken: String?
        let expiresAt: Date?
        let refreshToken: String?
        /// The OAuth client the sign-in belongs to, from its ID token.
        let clientID: String?
    }

    /// Antigravity's desktop OAuth client, used when the saved sign-in has
    /// no ID token to name it. A client ID is public by design.
    nonisolated static let antigravityDefaultClientID =
        "1071006060591-tmhssin2h21lcre235vtolojh4g403ep.apps.googleusercontent.com"

    nonisolated private static let antigravityHost = "https://cloudcode-pa.googleapis.com/v1internal:"

    private func antigravityRequest(_ method: String, body: [String: Any]) async throws -> URLRequest {
        var request = try Self.usageRequest(Self.antigravityHost + method)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // The service returns quotas only to a client it recognizes.
        request.setValue(Self.antigravityUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("Bearer \(try await antigravityToken())", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    nonisolated static let antigravityUserAgent: String = {
        let plist = URL(fileURLWithPath: "/Applications/Antigravity.app/Contents/Info.plist")
        let version = (NSDictionary(contentsOf: plist)?["CFBundleShortVersionString"] as? String)
            .flatMap { $0.utf8.allSatisfy { (48...57).contains($0) || $0 == 46 } && !$0.isEmpty ? $0 : nil }
            ?? "2.19.1"
        #if arch(arm64)
        return "antigravity/\(version) darwin/arm64"
        #else
        return "antigravity/\(version) darwin/amd64"
        #endif
    }()

    /// Antigravity and its `agy` CLI keep one Google sign-in in the Keychain,
    /// written through `/usr/bin/security`, so reading it never prompts.
    /// Neither saves the access token it renews, so the saved one is usually
    /// stale. It is renewed here in memory with the saved refresh token, which
    /// Google does not rotate: the app's own sign-in keeps working. Nothing is
    /// written back.
    private func antigravityToken() async throws -> String {
        if let cached = antigravityCache, cached.expiresAt > Date().addingTimeInterval(60) {
            return cached.token
        }
        guard let data = try await Self.securityPassword(service: "gemini", account: "antigravity", provider: .antigravity) else {
            throw AIUsageError.signInRequired(.antigravity)
        }
        let credentials = try Self.parseAntigravityCredentials(data)
        if let token = credentials.accessToken {
            if let expiry = credentials.expiresAt, expiry > Date().addingTimeInterval(60) {
                antigravityCache = (token, expiry)
                return token
            }
            // No expiry and nothing to renew with: try the token as it is.
            if credentials.expiresAt == nil, credentials.refreshToken == nil { return token }
        }
        guard let refreshToken = credentials.refreshToken else {
            throw AIUsageError.expiredCredentials(.antigravity)
        }
        let renewed = try await renewAntigravityToken(
            refreshToken: refreshToken,
            clientID: credentials.clientID ?? Self.antigravityDefaultClientID
        )
        antigravityCache = renewed
        return renewed.token
    }

    private func renewAntigravityToken(refreshToken: String, clientID: String) async throws -> (token: String, expiresAt: Date) {
        let secrets = antigravityClientSecret.map { [$0] } ?? Self.antigravityClientSecrets()
        guard !secrets.isEmpty else { throw AIUsageError.expiredCredentials(.antigravity) }
        for secret in secrets {
            var request = try Self.usageRequest("https://oauth2.googleapis.com/token")
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(Self.formEncoded([
                ("client_id", clientID),
                ("client_secret", secret),
                ("refresh_token", refreshToken),
                ("grant_type", "refresh_token")
            ]).utf8)
            let (data, response) = try await perform(request)
            let error = Self.jsonObject(data)?["error"] as? String
            // This secret belongs to another client in the same binary.
            if error == "invalid_client" || error == "unauthorized_client" { continue }
            switch response.statusCode {
            case 200..<300:
                guard let root = Self.jsonObject(data),
                      let token = root["access_token"] as? String, Self.safeToken(token) else {
                    throw AIUsageError.invalidResponse
                }
                let lifetime = Self.nonnegative(root["expires_in"]).map { min($0, 86_400) } ?? 3_000
                antigravityClientSecret = secret
                return (token, Date().addingTimeInterval(lifetime))
            case 400 where error == "invalid_grant":
                throw AIUsageError.expiredCredentials(.antigravity)
            case 429:
                throw AIUsageError.rateLimited(Self.retryDate(response, now: Date()))
            default:
                throw AIUsageError.serviceUnavailable
            }
        }
        // An update may have changed the client. Look the secret up again next time.
        antigravityClientSecret = nil
        throw AIUsageError.expiredCredentials(.antigravity)
    }

    /// Antigravity ships its OAuth client secret inside its own binaries, as
    /// desktop apps must. Reading it from the installed copy keeps it current
    /// and out of this app's source. Returns every candidate found, at most 8.
    nonisolated static func antigravityClientSecrets(
        binaries: [URL] = {
            let home = FileManager.default.homeDirectoryForCurrentUser
            return [
                URL(fileURLWithPath: "/Applications/Antigravity.app/Contents/Resources/bin/language_server"),
                home.appendingPathComponent("Applications/Antigravity.app/Contents/Resources/bin/language_server"),
                home.appendingPathComponent(".local/bin/agy")
            ]
        }()
    ) -> [String] {
        let prefix = Array("GOCSPX-".utf8)
        let length = 28
        for url in binaries {
            guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { continue }
            var found: [String] = []
            data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
                guard let base = buffer.baseAddress else { return }
                var offset = 0
                while offset < buffer.count, found.count < 8,
                      let hit = memmem(base + offset, buffer.count - offset, prefix, prefix.count) {
                    let start = base.distance(to: hit)
                    let end = start + prefix.count + length
                    offset = start + prefix.count
                    guard end <= buffer.count else { break }
                    let body = buffer[(start + prefix.count)..<end]
                    let isSecret = body.allSatisfy {
                        (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
                    }
                    // Go packs strings back to back, so the next byte may
                    // start another string. A wrong candidate is refused by
                    // Google as invalid_client and the next one is tried.
                    if isSecret {
                        let secret = String(decoding: buffer[start..<end], as: UTF8.self)
                        if !found.contains(secret) { found.append(secret) }
                    }
                }
            }
            if !found.isEmpty { return found }
        }
        return []
    }

    /// Reads the saved sign-in: JSON, stored as is or behind go-keyring's
    /// `go-keyring-base64:` or `go-keyring-encoded:` (hex) prefix.
    nonisolated static func parseAntigravityCredentials(_ data: Data) throws -> AntigravityCredentials {
        guard data.count <= 65_536 else { throw AIUsageError.signInRequired(.antigravity) }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let json: Data?
        if text.hasPrefix("go-keyring-base64:") {
            json = Data(base64Encoded: String(text.dropFirst("go-keyring-base64:".count)))
        } else if text.hasPrefix("go-keyring-encoded:") {
            json = hexData(String(text.dropFirst("go-keyring-encoded:".count)))
        } else {
            json = Data(text.utf8)
        }
        guard let json, let root = jsonObject(json) else { throw AIUsageError.signInRequired(.antigravity) }
        let token = root["token"] as? [String: Any] ?? root
        let access = (token["access_token"] as? String).flatMap { safeToken($0) ? $0 : nil }
        let refresh = (token["refresh_token"] as? String).flatMap { safeToken($0) ? $0 : nil }
        guard access != nil || refresh != nil else { throw AIUsageError.signInRequired(.antigravity) }
        // Go writes a zero time, year 1, for a token with no expiry.
        let expiry = flexibleDate(token["expiry"]).flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil }
        let audience = (root["id_token"] as? String).flatMap(jwtPayload).flatMap { payload -> String? in
            (payload["aud"] as? String) ?? (payload["aud"] as? [Any])?.first as? String
        }
        let clientID = audience.flatMap {
            safeIdentifier($0) && $0.hasSuffix(".apps.googleusercontent.com") ? $0 : nil
        }
        return AntigravityCredentials(accessToken: access, expiresAt: expiry, refreshToken: refresh, clientID: clientID)
    }

    nonisolated private static func hexData(_ text: String) -> Data? {
        let bytes = Array(text.utf8)
        guard bytes.count % 2 == 0 else { return nil }
        var data = Data(capacity: bytes.count / 2)
        for index in stride(from: 0, to: bytes.count, by: 2) {
            guard let byte = UInt8(String(decoding: bytes[index...index + 1], as: UTF8.self), radix: 16) else { return nil }
            data.append(byte)
        }
        return data
    }

    nonisolated private static func formEncoded(_ fields: [(String, String)]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return fields.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
        }.joined(separator: "&")
    }

    nonisolated static func parseAntigravityPlan(_ data: Data) -> String? {
        guard let root = jsonObject(data) else { return nil }
        let paid = root["paidTier"] as? [String: Any]
        let current = root["currentTier"] as? [String: Any]
        return displayText(paid?["name"]) ?? displayText(current?["name"])
    }

    /// Antigravity limits each model family separately: the thinking levels
    /// of one model, such as Claude Opus Low and High, draw on one quota.
    /// Each family becomes one window, in the order the model picker shows.
    nonisolated static func parseAntigravity(_ root: [String: Any], now: Date) -> AIUsageSnapshot {
        let models = root["models"] as? [String: Any] ?? [:]
        let families = root["groupedModels"] as? [String: Any] ?? [:]
        let picker = ((root["agentModelSorts"] as? [Any])?.first as? [String: Any])?["groups"] as? [Any] ?? []
        var order = picker.compactMap { $0 as? [String: Any] }
            .flatMap { ($0["modelIds"] as? [Any] ?? []).compactMap { $0 as? String } }
        if order.isEmpty {
            order = models.keys.sorted {
                let lhs = (models[$0] as? [String: Any])?["displayName"] as? String ?? $0
                let rhs = (models[$1] as? [String: Any])?["displayName"] as? String ?? $1
                return lhs.localizedStandardCompare(rhs) == .orderedAscending
            }
        }
        let levels = #"-(minimal|low|medium|high|xhigh|max)$"#
        let levelNames = #" \((Minimal|Low|Medium|High|Extra High|Max)\)$"#

        var windows: [AIUsageWindow] = []
        var indexByFamily: [String: Int] = [:]
        for id in order.prefix(100) {
            guard let model = models[id] as? [String: Any],
                  boolean(model["isInternal"]) != true,
                  let name = displayText(model["displayName"]),
                  let quota = model["quotaInfo"] as? [String: Any] else { continue }
            let resetsAt = isoDate(quota["resetTime"])
            // An exhausted quota omits its zero fraction but keeps its reset.
            guard let remaining = nonnegative(quota["remainingFraction"]) ?? (resetsAt == nil ? nil : 0) else { continue }
            let used = (1 - min(remaining, 1)) * 100

            let family = families.keys.filter { id == $0 || id.hasPrefix($0 + "-") }.max { $0.count < $1.count }
                ?? id.replacingOccurrences(of: levels, with: "", options: .regularExpression)
            let title = displayText((families[family] as? [String: Any])?["displayName"])
                ?? name.replacingOccurrences(of: levelNames, with: "", options: .regularExpression)

            if let index = indexByFamily[family] {
                // Show the variant closest to its limit.
                if used > windows[index].usedPercent ?? 0 {
                    windows[index] = AIUsageWindow(id: windows[index].id, title: windows[index].title, usedPercent: used,
                                                   resetsAt: resetsAt, detail: nil, isProminent: windows[index].isProminent)
                }
                continue
            }
            guard windows.count < 12 else { continue }
            let key = String(family.unicodeScalars.map {
                CharacterSet.alphanumerics.contains($0) && $0.isASCII ? Character($0) : "_"
            })
            indexByFamily[family] = windows.count
            windows.append(AIUsageWindow(
                id: "model_\(key)",
                title: title,
                usedPercent: used,
                resetsAt: resetsAt,
                detail: nil,
                isProminent: windows.count < 2
            ))
        }
        return AIUsageSnapshot(plan: nil, windows: windows, fetchedAt: now)
    }

    nonisolated private static func validateClaude(_ data: Data) throws -> (token: String, expiresAt: Date?) {
        guard let root = jsonObject(data),
              let oauth = root["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String, safeToken(token) else {
            throw AIUsageError.signInRequired(.claude)
        }
        var expiresAt: Date?
        if let value = oauth["expiresAt"], !(value is NSNull) {
            guard let milliseconds = number(value),
                  let expiry = epochDate(milliseconds / 1000) else {
                throw AIUsageError.signInRequired(.claude)
            }
            guard expiry > Date() else { throw AIUsageError.expiredCredentials(.claude) }
            expiresAt = expiry
        }
        if let value = oauth["scopes"], !(value is NSNull) {
            let scopes: [String]
            if let list = value as? [String] {
                scopes = list
            } else if let text = value as? String {
                scopes = text.split(whereSeparator: \.isWhitespace).map(String.init)
            } else {
                throw AIUsageError.missingScope
            }
            guard scopes.contains("user:profile") else { throw AIUsageError.missingScope }
        }
        return (token, expiresAt)
    }

    nonisolated private static func validateCodex(_ data: Data) throws -> (token: String, account: String?) {
        guard let root = jsonObject(data),
              let tokens = root["tokens"] as? [String: Any],
              let token = tokens["access_token"] as? String, safeToken(token) else {
            throw AIUsageError.signInRequired(.codex)
        }
        if let payload = jwtPayload(token), let expiry = epochDate(payload["exp"]), expiry <= Date() {
            throw AIUsageError.expiredCredentials(.codex)
        }
        var account: String?
        if let value = tokens["account_id"], !(value is NSNull) {
            guard let text = value as? String, safeIdentifier(text) else {
                throw AIUsageError.signInRequired(.codex)
            }
            account = text
        }
        return (token, account)
    }

    nonisolated private static func safeIdentifier(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.count <= 512 && text.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 || $0 == 46
        }
    }

    nonisolated private static func safeToken(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.count <= 65_536 && text.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0)
                || "-._~+/=".utf8.contains($0)
        }
    }

    nonisolated private static func jwtPayload(_ token: String) -> [String: Any]? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard token.utf8.count <= 65_536, parts.count == 3,
              parts.allSatisfy({ part in
                  !part.isEmpty && part.utf8.allSatisfy {
                      (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
                  }
              }) else { return nil }
        var payload = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload) else { return nil }
        return jsonObject(data)
    }

    // MARK: - Limit resets

    /// Parses the `cedar_ember` block of Claude's usage response: offers
    /// ("grants") that each hold one or more resets.
    nonisolated static func parseClaudeResets(_ value: Any?, now: Date) -> [AIUsageResetCredit] {
        guard let status = value as? [String: Any], boolean(status["eligible"]) == true else { return [] }
        let nextGrant = status["next_grant_id"] as? String
        let grants = (status["grants"] as? [Any] ?? []).prefix(20).compactMap { $0 as? [String: Any] }
        return grants.compactMap { grant -> AIUsageResetCredit? in
            guard let id = grant["id"] as? String,
                  matches(id, maxLength: 40, extra: "_-", lowercaseOnly: true),
                  let left = nonnegative(grant["resets_left"]), left >= 1 else { return nil }
            let expiresAt = isoDate(grant["ends_at"])
            if let expiresAt, expiresAt <= now { return nil }

            let type = grant["type"] as? String
            let clears = (grant["clears"] as? [Any] ?? []).compactMap { $0 as? String }
            let session = type == "session" || type == "full" || (type == nil && clears.contains("five_hour"))
            let weekly = type == "weekly" || type == "full" || (type == nil && clears.contains { $0.hasPrefix("seven_day") })
            let scope = resetScope(session: session, weekly: weekly)

            var reason: String?
            if let start = isoDate(grant["starts_at"]), start > now {
                reason = "Not available yet"
            } else if boolean(grant["paused"]) == true {
                reason = "Paused"
            } else if let nextGrant, nextGrant != id {
                reason = "Use your other reset first"
            } else if boolean(grant["usable_now"]) == false {
                switch grant["unavailable_reason"] as? String {
                case "cooldown": reason = "Cooling down after a recent reset"
                case "needs_limit": reason = "Usable once you reach a limit"
                case "cannot_clear": reason = "Nothing for it to restore right now"
                case let blocked? where blocked.hasPrefix("blocked_"):
                    reason = "A limit this reset doesn't cover is blocking you"
                default: reason = "Not available right now"
                }
            }

            return AIUsageResetCredit(
                id: id,
                title: scope.title,
                detail: scope.detail,
                label: displayText(grant["label"]),
                expiresAt: expiresAt,
                count: Int(min(left, 99)),
                unavailableReason: reason,
                warning: "Your weekly limit still resets on its usual day. A used reset can't be given back."
            )
        }
    }

    nonisolated static func codexResetCount(_ data: Data) -> Int {
        guard let root = jsonObject(data),
              let summary = root["rate_limit_reset_credits"] as? [String: Any],
              let count = nonnegative(summary["available_count"]) else { return 0 }
        return Int(min(count, 99))
    }

    /// Parses Codex's banked resets from `wham/rate-limit-reset-credits`.
    nonisolated static func parseCodexResets(_ data: Data, now: Date = Date()) -> [AIUsageResetCredit] {
        guard let root = jsonObject(data) else { return [] }
        let credits = (root["credits"] as? [Any] ?? []).prefix(20).compactMap { $0 as? [String: Any] }
        return credits.compactMap { credit -> AIUsageResetCredit? in
            guard let id = credit["id"] as? String, safeIdentifier(id),
                  (credit["status"] as? String) == "available" else { return nil }
            if let type = credit["reset_type"] as? String, type != "codex_rate_limits" { return nil }
            let expiresAt = isoDate(credit["expires_at"])
            if let expiresAt, expiresAt <= now { return nil }
            return AIUsageResetCredit(
                id: id,
                title: displayText(credit["title"]) ?? "Full reset",
                detail: resetScope(session: true, weekly: true).detail,
                label: displayText(credit["description"]),
                expiresAt: expiresAt,
                count: 1,
                unavailableReason: boolean(credit["is_supported_by_plan"]) == false ? "Not supported by your current plan" : nil,
                warning: "Your weekly window restarts now, so the weekly reset you're waiting for won't also happen. A used reset can't be given back."
            )
        }
    }

    nonisolated private static func resetScope(session: Bool, weekly: Bool) -> (title: String, detail: String) {
        switch (session, weekly) {
        case (true, true): return ("Full reset", "Restores your 5-hour and weekly limits")
        case (true, false): return ("Session reset", "Restores your 5-hour session limit")
        case (false, true): return ("Weekly reset", "Restores your weekly limit")
        case (false, false): return ("Limit reset", "Restores the limits it covers")
        }
    }

    nonisolated static func parseClaudeResetResult(_ data: Data) throws -> AIUsageResetResult {
        guard let root = jsonObject(data), let result = root["result"] as? String else {
            throw AIUsageError.invalidResponse
        }
        switch result {
        case "reset":
            return AIUsageResetResult(restored: true, message: "Your Claude limits are back to full.")
        case "already_used":
            return AIUsageResetResult(restored: false, message: "This reset was already used.")
        case "not_limited":
            return AIUsageResetResult(restored: false, message: "There was nothing to restore, so the reset was not used.")
        case "cooldown":
            return AIUsageResetResult(restored: false, message: "Resets are cooling down. The reset was not used. Try again later.")
        default:
            return AIUsageResetResult(restored: false, message: "This reset isn't available for this account right now. It was not used.")
        }
    }

    nonisolated static func parseCodexResetResult(_ data: Data) throws -> AIUsageResetResult {
        guard let root = jsonObject(data), let code = root["code"] as? String else {
            throw AIUsageError.invalidResponse
        }
        switch code {
        case "reset", "already_redeemed":
            return AIUsageResetResult(restored: true, message: "Your Codex limits are back to full.")
        case "nothing_to_reset":
            return AIUsageResetResult(restored: false, message: "Your usage doesn't need a reset right now, so it was not used.")
        case "no_credit":
            return AIUsageResetResult(restored: false, message: "That reset is no longer available.")
        default:
            throw AIUsageError.invalidResponse
        }
    }

    nonisolated private static func safeRequestID(_ text: String) -> Bool {
        matches(text, maxLength: 64, extra: "_-", lowercaseOnly: false)
    }

    /// ASCII letters and digits plus `extra`, at most `maxLength` bytes.
    nonisolated private static func matches(_ text: String, maxLength: Int, extra: String, lowercaseOnly: Bool) -> Bool {
        !text.isEmpty && text.utf8.count <= maxLength && text.utf8.allSatisfy {
            (97...122).contains($0) || (48...57).contains($0)
                || (!lowercaseOnly && (65...90).contains($0)) || extra.utf8.contains($0)
        }
    }

    nonisolated private static func parseCursor(_ root: [String: Any], now: Date) -> AIUsageSnapshot {
        let individual = root["individualUsage"] as? [String: Any] ?? [:]
        var windows: [AIUsageWindow] = []
        if let plan = individual["plan"] as? [String: Any] {
            let used = nonnegative(plan["used"])
            let limit = nonnegative(plan["limit"])
            let remaining = nonnegative(plan["remaining"])
            let total = nonnegative(plan["totalPercentUsed"])
            let derived = used.flatMap { used in
                limit.flatMap { limit -> Double? in
                    guard limit > 0 else { return nil }
                    let percent = used / limit * 100
                    return percent.isFinite ? percent : nil
                }
            }
            let reset = isoDate(root["billingCycleEnd"])
            let cycle = isoDate(root["billingCycleStart"]).flatMap { start in
                reset.flatMap { $0 > start ? $0.timeIntervalSince(start) : nil }
            }
            var details: [String] = []
            if boolean(plan["enabled"]) == false { details.append("Plan usage is disabled") }
            if let used { details.append("\(money(used)) used") }
            if let limit { details.append("\(money(limit)) limit") }
            if let remaining { details.append("\(money(remaining)) remaining") }
            if (boolean(plan["isUnlimited"]) ?? boolean(root["isUnlimited"])) == true && limit == nil {
                details.append("Unlimited plan usage")
            }
            windows.append(AIUsageWindow(
                id: "plan",
                title: "Billing cycle",
                usedPercent: total ?? derived,
                resetsAt: reset,
                detail: details.isEmpty ? nil : details.joined(separator: " · "),
                duration: cycle
            ))
            for (key, title) in [("autoPercentUsed", "Auto"), ("apiPercentUsed", "API")] {
                if let percent = nonnegative(plan[key]) {
                    windows.append(AIUsageWindow(id: key, title: title, usedPercent: percent, resetsAt: reset, detail: nil, duration: cycle))
                }
            }
        }
        return AIUsageSnapshot(plan: displayText(root["membershipType"]), windows: windows, fetchedAt: now)
    }

    /// Kiro bills in credits per monthly cycle. A free trial and bonus credits
    /// are separate pools with their own expiry dates.
    nonisolated private static func parseKiro(_ root: [String: Any], now: Date) -> AIUsageSnapshot {
        let fallbackReset = epochDate(root["nextDateReset"])
        let overage = root["overageConfiguration"] as? [String: Any]
        let breakdowns = (root["usageBreakdownList"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
        var windows: [AIUsageWindow] = []
        for (index, item) in breakdowns.enumerated() {
            let suffix = index == 0 ? "" : "_\(index)"
            let plural = displayText(item["displayNamePlural"])
                ?? displayText(item["displayName"]).map { "\($0)s" }
                ?? "Credits"
            let reset = epochDate(item["nextDateReset"]) ?? fallbackReset
            var extra: [String] = []
            if let over = kiroAmount(item, "currentOverages"), over > 0 {
                extra.append("\(kiroNumber(over)) over the limit")
            }
            if let charges = nonnegative(item["overageCharges"]), charges > 0 {
                extra.append("\(money(charges * 100)) overage charges")
            }
            if index == 0, displayText(overage?["overageStatus"]) == "ENABLED" {
                extra.append("Overages enabled")
            }
            if let window = kiroWindow(
                item,
                id: "credits\(suffix)",
                title: plural,
                unit: plural.lowercased(),
                resetsAt: reset,
                duration: reset.flatMap(monthBefore),
                extra: extra
            ) {
                windows.append(window)
            }

            if let trial = item["freeTrialInfo"] as? [String: Any],
               displayText(trial["freeTrialStatus"]).map({ $0 == "ACTIVE" }) ?? true,
               let window = kiroWindow(
                   trial,
                   id: "free_trial\(suffix)",
                   title: "Free trial",
                   unit: plural.lowercased(),
                   resetsAt: epochDate(trial["freeTrialExpiry"]) ?? epochDate(trial["expiresAt"]),
                   duration: nil,
                   extra: []
               ) {
                windows.append(window)
            }

            let bonuses = (item["bonuses"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
            for (bonusIndex, bonus) in bonuses.enumerated() {
                if let status = displayText(bonus["status"]), status != "ACTIVE" { continue }
                if let window = kiroWindow(
                    bonus,
                    id: "bonus\(suffix)_\(bonusIndex)",
                    title: displayText(bonus["displayName"]) ?? "Bonus",
                    unit: plural.lowercased(),
                    resetsAt: epochDate(bonus["expiresAt"]) ?? epochDate(bonus["expiryDate"]),
                    duration: nil,
                    extra: []
                ) {
                    windows.append(window)
                }
            }
        }
        let subscription = root["subscriptionInfo"] as? [String: Any]
        let plan = displayText(subscription?["subscriptionTitle"]).map { title in
            // The API sends titles such as "KIRO POWER".
            title == title.uppercased() ? title.capitalized : title
        }
        return AIUsageSnapshot(plan: plan, windows: windows, fetchedAt: now)
    }

    nonisolated private static func kiroWindow(
        _ item: [String: Any],
        id: String,
        title: String,
        unit: String,
        resetsAt: Date?,
        duration: TimeInterval?,
        extra: [String]
    ) -> AIUsageWindow? {
        guard let limit = kiroAmount(item, "usageLimit"), limit > 0 else { return nil }
        let used = kiroAmount(item, "currentUsage") ?? 0
        let percent = used / limit * 100
        return AIUsageWindow(
            id: id,
            title: title,
            usedPercent: percent.isFinite ? percent : nil,
            resetsAt: resetsAt,
            detail: (["\(kiroNumber(used)) of \(kiroNumber(limit)) \(unit) used"] + extra).joined(separator: " · "),
            duration: duration
        )
    }

    /// Prefers the fractional value: credits are spent in fractions.
    nonisolated private static func kiroAmount(_ item: [String: Any], _ key: String) -> Double? {
        nonnegative(item["\(key)WithPrecision"]) ?? nonnegative(item[key])
    }

    nonisolated private static func kiroNumber(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)))
    }

    /// Kiro reports only the reset date. The cycle is the calendar month
    /// before it, in UTC.
    nonisolated private static func monthBefore(_ reset: Date) -> TimeInterval? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        guard let start = calendar.date(byAdding: .month, value: -1, to: reset) else { return nil }
        return reset.timeIntervalSince(start)
    }

    nonisolated private static func jsonObject(_ data: Data) -> [String: Any]? {
        guard data.count <= 4_194_304 else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    nonisolated private static func number(_ value: Any?) -> Double? {
        guard let value = value as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() else { return nil }
        let result = value.doubleValue
        return result.isFinite ? result : nil
    }

    nonisolated private static func nonnegative(_ value: Any?) -> Double? {
        number(value).flatMap { $0 >= 0 ? $0 : nil }
    }

    nonisolated private static func boolean(_ value: Any?) -> Bool? {
        guard let value = value as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
        return value.boolValue
    }

    nonisolated private static func displayText(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 120,
              !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return trimmed
    }

    nonisolated private static func epochDate(_ value: Any?) -> Date? {
        guard let seconds = nonnegative(value), seconds <= 253_402_300_799 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    nonisolated private static func isoDate(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }

    nonisolated private static func durationTitle(_ value: Any?) -> String? {
        guard let seconds = number(value), seconds > 0 else { return nil }
        for (unit, name) in [(86_400.0, "day"), (3_600.0, "hour"), (60.0, "minute"), (1.0, "second")] {
            if seconds.truncatingRemainder(dividingBy: unit) == 0 {
                let count = seconds / unit
                return "\(String(format: "%.0f", count)) \(name)\(count == 1 ? "" : "s")"
            }
        }
        return "\(seconds) seconds"
    }

    nonisolated private static func money(_ cents: Double) -> String {
        String(format: "$%.2f", locale: Locale(identifier: "en_US_POSIX"), cents / 100)
    }

    nonisolated private static func retryDate(_ response: HTTPURLResponse, now: Date) -> Date {
        if let raw = response.value(forHTTPHeaderField: "Retry-After") {
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if let seconds = Double(value), seconds.isFinite, seconds >= 0,
               seconds <= 253_402_300_799 - now.timeIntervalSince1970 {
                return now.addingTimeInterval(seconds)
            }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.isLenient = false
            for format in ["EEE, dd MMM yyyy HH:mm:ss zzz", "EEEE, dd-MMM-yy HH:mm:ss zzz", "EEE MMM d HH:mm:ss yyyy"] {
                formatter.dateFormat = format
                if let date = formatter.date(from: value) { return max(now, date) }
            }
        }
        return now.addingTimeInterval(300)
    }
}

private nonisolated final class AIUsageRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
