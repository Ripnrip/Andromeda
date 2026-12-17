import AndromedaMCPHub
import AndromedaSecrets
import ArgumentParser
import Foundation
import Logging
import MemoryKit

#if canImport(OSLog)
    import os
#endif
struct MCPHubCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "mcp-hub",
        abstract: "Shared MCP hub: validate, status, and orphan lifecycle.",
        subcommands: [Run.self, Validate.self, Status.self, Reap.self, Watch.self],
        defaultSubcommand: Status.self
    )

    // MARK: - Common

    /// One logger for every subcommand's diagnostics — os.Logger, not
    /// print(), so hub CLI lines land in the unified log (queryable,
    /// leveled, privacy-aware) exactly like the library's own telemetry.
    /// print() stays ONLY for the human-facing table output a terminal
    /// user reads (status lines, validation report) — presentation, not
    /// logging.
    static let diagnostics = os.Logger(subsystem: "ai.andromeda.mcp-hub", category: "cli")

    static func loadConfiguration(path: String?) throws -> MCPHubConfiguration {
        let resolved = path ?? MCPHubConfiguration.defaultPath
        guard FileManager.default.fileExists(
            atPath: (resolved as NSString).expandingTildeInPath
        ) else {
            throw ValidationError(
                "no hub config at \(resolved) — see docs/adr/ADR-0019-mcp-hub-config-schema.md"
            )
        }
        do {
            return try MCPHubConfiguration.load(from: resolved)
        } catch let error as MCPHubConfiguration.ConfigurationError {
            diagnostics.error("💥 invalid hub config: \(String(describing: error), privacy: .public)")
            throw ValidationError("invalid hub config: \(error)")
        }
    }

    // MARK: - Subcommands

    struct Run: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Run the hub daemon (launchd entry — KeepAlive owns restarts)."
        )

        @Option(help: "Path to servers.json (default ~/.andromeda/mcp-hub/servers.json).")
        var config: String?

        @Option(name: .long, help: "Keychain service for github_proxy lease resolution (or ANDROMEDA_GITHUB_TOKEN_SERVICE).")
        var githubTokenService: String?

        @Option(name: .long, help: "Keychain account for github_proxy lease resolution (or ANDROMEDA_GITHUB_TOKEN_ACCOUNT).")
        var githubTokenAccount: String?

        @Option(name: .long, help: "Keychain service for slack_proxy lease resolution (or ANDROMEDA_SLACK_TOKEN_SERVICE).")
        var slackTokenService: String?

        @Option(name: .long, help: "Keychain account for slack_proxy lease resolution (or ANDROMEDA_SLACK_TOKEN_ACCOUNT).")
        var slackTokenAccount: String?

        /// Wires `SecretsBroker` with `MacOSKeychainSecretProvider` only for capabilities
        /// whose Keychain service+account pair was explicitly configured; unconfigured
        /// capabilities stay absent so the broker remains fail-closed (ADR-0020/0021).
        /// Throws `ValidationError` if only half of a service/account pair is supplied.
        static func makeSecretsBroker(
            githubService: String?,
            githubAccount: String?,
            slackService: String?,
            slackAccount: String?,
            environment: [String: String] = ProcessInfo.processInfo.environment,
            provider: any SecretProviding = MacOSKeychainSecretProvider()
        ) throws -> SecretsBroker {
            func resolved(_ option: String?, _ envKey: String) -> String? {
                guard let value = option ?? environment[envKey], !value.isEmpty else {
                    return nil
                }
                return value
            }

            func resolvePair(
                capability: SecretCapabilityID,
                serviceOption: String?,
                serviceEnv: String,
                accountOption: String?,
                accountEnv: String
            ) throws -> SecretReference? {
                let service = resolved(serviceOption, serviceEnv)
                let account = resolved(accountOption, accountEnv)
                switch (service, account) {
                case let (.some(s), .some(a)):
                    return SecretReference(service: s, account: a)
                case (.none, .none):
                    return nil
                case (.some, .none), (.none, .some):
                    throw ValidationError(
                        "partial Keychain reference for \(capability.rawValue): supply both \(serviceEnv) and \(accountEnv) (or both CLI flags)"
                    )
                }
            }

            var catalog: [SecretCapabilityID: SecretReference] = [:]
            if let ref = try resolvePair(
                capability: .githubProxy,
                serviceOption: githubService,
                serviceEnv: "ANDROMEDA_GITHUB_TOKEN_SERVICE",
                accountOption: githubAccount,
                accountEnv: "ANDROMEDA_GITHUB_TOKEN_ACCOUNT"
            ) {
                catalog[.githubProxy] = ref
            }
            if let ref = try resolvePair(
                capability: .slackProxy,
                serviceOption: slackService,
                serviceEnv: "ANDROMEDA_SLACK_TOKEN_SERVICE",
                accountOption: slackAccount,
                accountEnv: "ANDROMEDA_SLACK_TOKEN_ACCOUNT"
            ) {
                catalog[.slackProxy] = ref
            }
            guard !catalog.isEmpty else {
                return SecretsBroker()
            }
            return SecretsBroker(provider: provider, catalog: catalog)
        }

        func run() async throws {
            let configuration = try MCPHubCommand.loadConfiguration(path: config)
            let broker = try Self.makeSecretsBroker(
                githubService: githubTokenService,
                githubAccount: githubTokenAccount,
                slackService: slackTokenService,
                slackAccount: slackTokenAccount
            )
            let hub = MCPHub(configuration: configuration, secretsBroker: broker)
            do {
                try await hub.start()
            } catch let error as MCPHub.MCPHubError {
                throw ValidationError("hub failed to start: \(error)")
            }
            // Keep alive; readability handlers do the work.
            let capabilities = await broker.listedCapabilities().map(\.rawValue).joined(separator: ",")
            let leaseSummary = capabilities.isEmpty ? "deny-all" : capabilities
            print("mcp-hub: hosting \(configuration.servers.count) server(s) [secrets: \(leaseSummary)] — sockets in \(configuration.socketDirectory)")
            // Cancellation-aware forever-sleep (Codex round 3): sleeping on
            // .seconds(Double.greatestFiniteMagnitude) traps converting to
            // Duration (_Int128 out of range) — a nan-value loop suspends
            // without any conversion and still never spins.
            while !Task.isCancelled {
                try await Task.sleep(nanoseconds: UInt64.max)
            }
        }
    }

    struct Validate: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Validate servers.json against the ADR-0019 / ADR-0021 invariants."
        )

        @Option(help: "Path to servers.json.")
        var config: String?

        func run() async throws {
            let configuration = try MCPHubCommand.loadConfiguration(path: config)
            var allHealthy = true
            for server in configuration.servers {
                let executableExists = FileManager.default.isExecutableFile(
                    atPath: (server.command as NSString).expandingTildeInPath
                )
                let marker = executableExists ? "✅" : "❌"
                let renderedArguments = server.arguments.joined(separator: " ")
                let bindingsNote: String
                if server.secretBindings.isEmpty {
                    bindingsNote = ""
                } else {
                    let renderedBindings = server.secretBindings
                        .map { "\($0.capability.rawValue)->\($0.environmentKey)" }
                        .joined(separator: ", ")
                    bindingsNote = " [secrets: \(renderedBindings)]"
                }
                print(
                    "\(marker) \(server.id) — \(server.packageName) [\(server.placement.rawValue)]"
                        + bindingsNote
                        + " → \(server.command) \(renderedArguments)"
                )
                if !executableExists {
                    allHealthy = false
                    print("     ⚠️ executable not found/resolvable — hub spawn would fail")
                }
            }
            if !allHealthy {
                throw ValidationError("one or more executables unresolved — fix before install (Codex P2)")
            }
        }
    }

    struct Status: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Show hub socket census (up + accepting, or down)."
        )

        @Option(help: "Path to servers.json.")
        var config: String?

        func run() async throws {
            let configuration = try MCPHubCommand.loadConfiguration(path: config)
            let logText = (try? String(contentsOfFile: configuration.telemetryLogPath, encoding: .utf8)) ?? ""
            let phases = UpstreamCensus.phases(in: logText)
            for server in configuration.servers {
                let socketPath = configuration.socketPath(for: server.id)
                let probe = HubSocketProbe.probeListening(path: socketPath)
                let phase = phases[server.id] ?? .unknown
                let marker = statusMarker(listening: probe.isListening, phase: phase)
                let detail = statusDetail(listening: probe.isListening, phase: phase)
                print("\(marker) \(server.id) — \(socketPath) (\(detail))")
                if let refusal = probe.refusalReason {
                    // ⚪️ the census says down — WHY it says down is a
                    // decision point that belongs in the unified log.
                    MCPHubCommand.diagnostics.notice(
                        "⚪️ socket probe not listening: \(refusal, privacy: .public)"
                    )
                }
            }
            let telemetryPath = configuration.telemetryLogPath
            print("📊 telemetry: \(telemetryPath)")
        }

        /// Socket-up is not upstream-up. Exhausted is the lie the green
        /// dot told on 2026-10-21.
        private func statusMarker(listening: Bool, phase: UpstreamCensus.Phase) -> String {
            if listening && phase == .exhausted {
                return "🛑"
            }
            return listening ? "🟢" : "⚪️"
        }

        private func statusDetail(listening: Bool, phase: UpstreamCensus.Phase) -> String {
            if !listening {
                return "no hub"
            }
            if phase == .exhausted {
                return "listening, upstream exhausted"
            }
            return "listening"
        }
    }
}

// MARK: - Orphan reap

extension MCPHubCommand {
    /// `andromeda mcp-hub reap` — classify orphaned MCP servers and reap them.
    /// Dry-run by default; `--apply` sends signals. Every decision is logged
    /// to the unified log (`infra.mcp.reap`) per fleet visibility rules.
    struct Reap: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Find orphaned MCP servers (dead-broker zombies) and reap them. Dry-run unless --apply."
        )

        @Flag(help: "Actually send SIGTERM/SIGKILL. Without this, classify and report only.")
        var apply: Bool = false

        @Option(
            parsing: .upToNextOption,
            help: "PIDs to spare even if classified orphaned (intentional PPID-1 daemons, e.g. the claude-mem worker). Repeatable."
        )
        var spare: [Int32] = []

        func run() async throws {
            let reaper = MCPOrphanReaper()
            // LOUD ps failure (review #5): a dead snapshot must abort with a
            // clear error, never report a false "zero orphans" clean sweep.
            guard let rows = ShellMCPProcessTable.snapshotRows() else {
                throw ValidationError("ps snapshot failed — cannot classify safely; refusing to run (no false clean sweep)")
            }
            let report = await reaper.reap(rows: rows, apply: apply, sparePIDs: Set(spare))

            print("mcp-hub reap — \(report.dryRun ? "DRY RUN" : "APPLIED") at \(report.ranAt.formatted(.iso8601))")
            print("scanned MCP-looking processes: \(report.classifications.count)")
            for entry in report.classifications {
                let pid = entry.process.pid
                let rss = String(format: "%.1f", entry.process.memoryMB)
                switch entry.verdict {
                case let .orphaned(reason):
                    if report.spared.contains(pid) {
                        print("  🛡️ spared pid \(pid) (\(rss) MB) — orphaned but allowlisted — \(reason)")
                    } else {
                        print("  🧟 orphaned pid \(pid) (\(rss) MB) — \(reason)")
                    }
                case let .owned(brokerPID, brokerCommand):
                    print("  🔒 owned pid \(pid) (\(rss) MB) — broker \(brokerPID): \(brokerCommand.prefix(60))")
                case let .unknown(reason):
                    print("  ❓ unknown pid \(pid) (\(rss) MB) — \(reason)")
                }
            }
            print("orphans: \(report.orphanCount) | reaped: \(report.reaped.count) | failed: \(report.failed.count) | spared: \(report.spared.count)")
            // Hint gated on dryRun (review #6): a real --apply with 0 reaped
            // is a FAILURE, not a dry-run — say so, never suggest --apply again.
            if report.dryRun, report.orphanCount > 0, report.reaped.isEmpty {
                print("⚠️ dry-run: re-run with --apply to reap the orphans above.")
            } else if !report.dryRun, !report.failed.isEmpty {
                print("❌ apply ran but \(report.failed.count) signal(s) failed — see infra.mcp.reap logs; NOT a dry-run.")
            }
        }
    }
}
