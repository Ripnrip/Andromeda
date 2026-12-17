import AndromedaSecrets
import Foundation

// MARK: - Placement

/// How a server participates in the hub. Classification is a Phase-0
/// deliverable (spike S3); only `shared` servers cut over in wave 1.
public enum HubPlacement: String, Sendable, Codable, CaseIterable {
    /// One upstream for every agent session (filesystem, memory stores).
    case shared
    /// N upstreams handed out by lease (stateful but parallelizable).
    case pooled
    /// Shim spawns the legacy command itself; the hub only observes/names
    /// it (per-session UI state — browsermcp, playwright).
    case passthrough
}

// MARK: - Host-side secret bindings

/// Declares one brokered secret injected into a hosted upstream process's
/// environment at spawn time (ADR-0020 / ADR-0021).
///
/// Config carries only the curtain capability ID (`github_proxy`, `slack_proxy`)
/// and the destination environment variable name — never raw secret bytes or
/// Keychain service/account references. `write.too` is intentionally omitted.
public struct HubSecretBinding: Sendable, Equatable, Hashable, Codable {
    public let capability: SecretCapabilityID
    public let environmentKey: String

    public init(capability: SecretCapabilityID, environmentKey: String) {
        self.capability = capability
        self.environmentKey = environmentKey
    }
}

// MARK: - Server configuration

/// One hosted MCP server: resolved executable (no `npm exec` at runtime),
/// placement, and naming metadata.
public struct HubServerConfig: Sendable, Equatable, Codable, Identifiable {
    /// Short server key used in socket/shim names (`filesystem`, `memory`).
    public let id: String
    /// npm / uv package or logical identity (registry-consistent).
    public let packageName: String
    /// Resolved real executable (node entrypoint .js, uv binary, Swift bin).
    public let command: String
    /// Arguments for the resolved executable (never `exec`/`-e` blobs).
    public let arguments: [String]
    /// Extra non-secret environment for THIS server only. Credential-shaped
    /// keys remain rejected at validation; secrets route via `secretBindings`.
    public let environment: [String: String]
    /// Host-side secret bindings resolved via one-shot `SecretsBroker` leases
    /// immediately before upstream spawn. Never cached or echoed to clients.
    public let secretBindings: [HubSecretBinding]
    /// Placement mode — `shared` for the Phase-1 roster.
    public let placement: HubPlacement
    /// Dedupe key consistent with MCPServerEntity.duplicateGroup.
    public let duplicateGroup: String

    private enum CodingKeys: String, CodingKey {
        case id, packageName, command, arguments, environment, secretBindings, placement, duplicateGroup
    }

    public init(
        id: String,
        packageName: String,
        command: String,
        arguments: [String] = [],
        environment: [String: String] = [:],
        secretBindings: [HubSecretBinding] = [],
        placement: HubPlacement = .shared,
        duplicateGroup: String
    ) {
        self.id = id
        self.packageName = packageName
        self.command = command
        self.arguments = arguments
        self.environment = environment
        self.secretBindings = secretBindings
        self.placement = placement
        self.duplicateGroup = duplicateGroup
    }

    /// Backwards-compatible decoding: existing ADR-0019 `servers.json` files
    /// without `secretBindings` decode cleanly with an empty binding list.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        packageName = try container.decode(String.self, forKey: .packageName)
        command = try container.decode(String.self, forKey: .command)
        arguments = try container.decode([String].self, forKey: .arguments)
        environment = try container.decode([String: String].self, forKey: .environment)
        secretBindings = try container.decodeIfPresent([HubSecretBinding].self, forKey: .secretBindings) ?? []
        placement = try container.decode(HubPlacement.self, forKey: .placement)
        duplicateGroup = try container.decode(String.self, forKey: .duplicateGroup)
    }

    /// Omits `secretBindings` when empty so secret-free ADR-0019 documents stay byte-clean.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(packageName, forKey: .packageName)
        try container.encode(command, forKey: .command)
        try container.encode(arguments, forKey: .arguments)
        try container.encode(environment, forKey: .environment)
        if !secretBindings.isEmpty {
            try container.encode(secretBindings, forKey: .secretBindings)
        }
        try container.encode(placement, forKey: .placement)
        try container.encode(duplicateGroup, forKey: .duplicateGroup)
    }
}

// MARK: - Hub configuration (root document)

/// Root document of `~/.andromeda/mcp-hub/servers.json`.
public struct MCPHubConfiguration: Sendable, Equatable, Codable {
    public let socketDirectory: String
    public let logDirectory: String
    public let servers: [HubServerConfig]

    public init(
        socketDirectory: String = "~/.andromeda/mcp-hub/sockets",
        logDirectory: String = "~/.andromeda/logs",
        servers: [HubServerConfig]
    ) {
        self.socketDirectory = socketDirectory
        self.logDirectory = logDirectory
        self.servers = servers
    }

    // MARK: Paths (resolved, no ~ at runtime)

    /// Resolved socket path for a server: `<socketDirectory>/<id>.sock`.
    /// (The per-shim socket design in the plan doc was per-instance; the
    /// ADR simplified to one listening socket per server — the hub routes
    /// by connection, so one endpoint per server is sufficient and keeps
    /// the socket dir auditable.)
    public func socketPath(for serverID: String) -> String {
        resolved(socketDirectory) + "/\(serverID).sock"
    }

    /// Resolved telemetry log path.
    public var telemetryLogPath: String {
        resolved(logDirectory) + "/mcp-hub.jsonl"
    }

    private func resolved(_ path: String) -> String {
        (path as NSString).expandingTildeInPath
    }

    // MARK: Validation (ADR invariants)

    public enum ConfigurationError: Error, Equatable, Sendable {
        case duplicateServerID(String)
        case emptyServerID
        case invalidServerID(String)
        case emptyCommand(String)
        case placementNotSharedInWave1(String)
        case secretLookingEnvironmentKey(serverID: String, key: String)
        case invalidSecretBindingEnvironmentKey(serverID: String, key: String)
        case duplicateSecretBindingEnvironmentKey(serverID: String, key: String)
        case secretBindingCollidesWithEnvironment(serverID: String, key: String)
        case secretBindingTargetsReservedEnvironmentKey(serverID: String, key: String)
        /// A filesystem-class server (server-filesystem) declared no
        /// allowed-directory arguments — its sandbox would fall back to
        /// client-supplied roots, which the hub never forwards (Cursor
        /// security review: last-writer-wins on the process-global
        /// allowlist). The sandbox MUST be pinned at spawn time.
        case filesystemSandboxUnpinned(serverID: String)
    }

    /// Server packages whose sandbox is a process-global filesystem
    /// allowlist pinned by CLI arguments at spawn (official
    /// `@modelcontextprotocol/server-filesystem` semantics).
    private static let filesystemSandboxPackages = ["server-filesystem"]

    /// Arguments that carry no sandbox authority — the launcher script
    /// itself is argv[0] of the node invocation, not an allowed directory
    /// (Codex round 3: `arguments = [launcher.js]` alone passed the
    /// nonempty check while pinning nothing).
    private static func isLauncherArgument(_ argument: String) -> Bool {
        argument.hasSuffix(".js")
    }

    /// True when this server's sandbox is filesystem-allowlist based and
    /// therefore must carry at least one allowed-directory argument.
    private func requiresPinnedSandbox(_ server: HubServerConfig) -> Bool {
        Self.filesystemSandboxPackages.contains { server.packageName.contains($0) }
    }

    /// ADR invariants: ids are unique, short, `[a-z0-9-]` only (they name
    /// sockets and shim binaries); commands resolve to real executables;
    /// wave-1 roster is `shared` placement only; filesystem-class servers
    /// pin their sandbox directories as spawn-time arguments.
    public func validated() throws -> MCPHubConfiguration {
        var seen = Set<String>()
        for server in servers {
            guard !server.id.isEmpty else { throw ConfigurationError.emptyServerID }
            guard server.id.allSatisfy({ ($0.isLetter && $0.isLowercase) || $0.isNumber || $0 == "-" }) else {
                throw ConfigurationError.invalidServerID(server.id)
            }
            guard seen.insert(server.id).inserted else {
                throw ConfigurationError.duplicateServerID(server.id)
            }
            guard !server.command.isEmpty else { throw ConfigurationError.emptyCommand(server.id) }
            guard server.placement == .shared else {
                throw ConfigurationError.placementNotSharedInWave1(server.id)
            }
            // Cursor style review: env-bearing servers are gated, not just
            // avoided by convention — keys that look like credentials are
            // rejected in plain `environment`; secrets route via `secretBindings`
            // and `SecretsBroker` one-shot leases at spawn time (ADR-0020/0021).
            for key in server.environment.keys where Self.looksLikeSecretKey(key) {
                throw ConfigurationError.secretLookingEnvironmentKey(serverID: server.id, key: key)
            }
            var boundEnvKeys = Set<String>()
            for binding in server.secretBindings {
                guard Self.isValidEnvironmentKey(binding.environmentKey) else {
                    throw ConfigurationError.invalidSecretBindingEnvironmentKey(
                        serverID: server.id, key: binding.environmentKey
                    )
                }
                guard !ProcessUpstreamHost.environmentAllowlist.contains(binding.environmentKey) else {
                    throw ConfigurationError.secretBindingTargetsReservedEnvironmentKey(
                        serverID: server.id, key: binding.environmentKey
                    )
                }
                guard server.environment[binding.environmentKey] == nil else {
                    throw ConfigurationError.secretBindingCollidesWithEnvironment(
                        serverID: server.id, key: binding.environmentKey
                    )
                }
                guard boundEnvKeys.insert(binding.environmentKey).inserted else {
                    throw ConfigurationError.duplicateSecretBindingEnvironmentKey(
                        serverID: server.id, key: binding.environmentKey
                    )
                }
            }
            // Cursor security review (HIGH): the hub — not any client —
            // owns the filesystem sandbox. Client roots are never
            // forwarded (see JSONRPCRelay), so a filesystem server with no
            // allowed-directory argument would run UNSANDBOXED (its CLI
            // default is cwd-only, and the hub's cwd is not a sandbox).
            // Pinning at config time makes the sandbox auditable.
            if requiresPinnedSandbox(server),
               !server.arguments.contains(where: { !Self.isLauncherArgument($0) })
            {
                throw ConfigurationError.filesystemSandboxUnpinned(serverID: server.id)
            }
        }
        return self
    }

    // MARK: Load / save

    public static func load(from path: String) throws -> MCPHubConfiguration {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        let data = try Data(contentsOf: url)
        let decoded = try JSONDecoder().decode(MCPHubConfiguration.self, from: data)
        return try decoded.validated()
    }

    public func save(to path: String) throws {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url)
    }

    /// Credential-shaped env-key markers (case-insensitive substrings) —
    /// the wave-1 gate until the broker lands. An ENUM, not a bare string
    /// array: membership is exhaustive by construction, CaseIterable drives
    /// the tests, and a marker cannot drift in as an unreviewed string.
    public enum SecretKeyMarker: String, CaseIterable, Sendable {
        case secret, token, key, api, credential, password, passwd
    }

    public static func looksLikeSecretKey(_ key: String) -> Bool {
        let lowered = key.lowercased()
        return SecretKeyMarker.allCases.contains { lowered.contains($0.rawValue) }
    }

    /// Valid POSIX environment variable identifier (`[A-Za-z_][A-Za-z0-9_]*`, bounded).
    public static func isValidEnvironmentKey(_ key: String) -> Bool {
        guard !key.isEmpty, key.utf8.count <= 128 else { return false }
        var scalars = key.unicodeScalars.makeIterator()
        guard let first = scalars.next(), Self.isASCIIAlphaOrUnderscore(first) else {
            return false
        }
        while let next = scalars.next() {
            guard Self.isASCIIAlphanumericOrUnderscore(next) else { return false }
        }
        return true
    }

    private static func isASCIIAlphaOrUnderscore(_ scalar: UnicodeScalar) -> Bool {
        (scalar >= "A" && scalar <= "Z")
            || (scalar >= "a" && scalar <= "z")
            || scalar == "_"
    }

    private static func isASCIIAlphanumericOrUnderscore(_ scalar: UnicodeScalar) -> Bool {
        isASCIIAlphaOrUnderscore(scalar) || (scalar >= "0" && scalar <= "9")
    }

    /// Default config path (ADR-locked location).
    public static var defaultPath: String {
        "~/.andromeda/mcp-hub/servers.json"
    }
}
