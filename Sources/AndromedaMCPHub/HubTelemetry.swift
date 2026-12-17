import AndromedaSecrets
import Foundation

#if canImport(OSLog)
    import os
#endif

/// Typed, privacy-safe failure reasons when spawn-time secret lease injection is denied.
/// Never carries secret bytes, Keychain service/account names, or raw backend errors.
public enum HubSecretLeaseFailureReason: String, Sendable, CaseIterable, Equatable {
    case leaseDenied = "lease_denied"
    case leaseExpired = "lease_expired"
    case leaseUnknown = "lease_unknown"
    case capabilityUnknown = "capability_unknown"
    case secretUnavailable = "secret_unavailable"
    case invalidSecretValue = "invalid_secret_value"
    case asyncSpawnRequired = "async_spawn_required"
}

// MARK: - Events

/// Typed hub events — enum, not stringly logging (canon: emoji logging at
/// decision points; each case carries its scan-friendly glyph).
public enum HubEvent: Sendable {
    case hubStarted(socketDirectory: String, servers: Int)
    case upstreamSpawned(serverID: String, command: String, attempt: Int)
    case upstreamSpawnFailed(serverID: String, attempt: Int)
    case upstreamExited(serverID: String, restarts: Int)
    case upstreamRestartScheduled(serverID: String, restarts: Int, backoffSeconds: Double)
    case upstreamExhausted(serverID: String, restarts: Int)
    /// Restart budget rearmed after the cooldown. The previous process
    /// treated exhaustion as terminal for the life of the hub.
    case upstreamRearmed(serverID: String)
    case shimConnected(serverID: String, connection: String)
    case shimDisconnected(serverID: String, connection: String)
    case upstreamResponseRouted(serverID: String, connection: String)
    case upstreamNotificationBroadcast(serverID: String, receivers: Int)
    /// A client frame was rejected before forwarding (duplicate id members
    /// are a routing-hijack vector — Cursor security review).
    case malformedFrameRejected(serverID: String, connection: String)
    /// A client frame was rejected — typed reason names the policy branch
    /// (duplicate id members, or a JSON-RPC batch array).
    case frameRejected(serverID: String, connection: String, reason: String)
    /// A client `notifications/roots/list_changed` was dropped — the hub,
    /// not any client, owns the sandbox allowlist (Cursor security review).
    case rootsNotificationDropped(serverID: String, connection: String)
    /// A server-initiated `roots/*` request was answered by the hub with
    /// empty roots instead of being broadcast to shims.
    case rootsRequestAnsweredByHub(serverID: String)
    /// The hub answered a shim itself because no upstream is available
    /// (spawn failed or the restart budget is exhausted).
    case upstreamUnavailableReply(serverID: String, connection: String)
    /// A client request id was rewritten into the connection-namespaced form.
    case idNamespaced(serverID: String, connection: String)
    /// A `notifications/cancelled` `params.requestId` was rewritten into
    /// the connection-namespaced form.
    case cancelledRequestIDRewritten(serverID: String, connection: String)
    /// Upstream stderr diagnostics were drained (keeps the child un-blocked).
    /// `tail` is the last line, credential-shaped text already scrubbed.
    case stderrDrained(serverID: String, bytes: Int, tail: String)
    /// One-shot `SecretsBroker` lease was resolved and injected into a spawning
    /// upstream's environment (curtain capability + env key only — never secret bytes).
    case secretLeaseInjected(serverID: String, capability: SecretCapabilityID, environmentKey: String)
    /// Spawn-time `SecretsBroker` lease injection failed closed before launching the upstream.
    case secretLeaseDenied(serverID: String, capability: SecretCapabilityID, reason: HubSecretLeaseFailureReason)

    /// Emoji glyph per decision point (canon logging law).
    var glyph: String {
        switch self {
        case .hubStarted: "🚀"
        case .upstreamSpawned: "🐣"
        case .upstreamSpawnFailed: "💥"
        case .upstreamExited: "👋"
        case .upstreamRestartScheduled: "🔁"
        case .upstreamExhausted: "🛑"
        case .upstreamRearmed: "🔄"
        case .shimConnected: "🔌"
        case .shimDisconnected: "🔌"
        case .upstreamResponseRouted: "📬"
        case .upstreamNotificationBroadcast: "📡"
        case .malformedFrameRejected: "🚫"
        case .frameRejected: "🚫"
        case .rootsNotificationDropped: "🛡️"
        case .rootsRequestAnsweredByHub: "🛡️"
        case .upstreamUnavailableReply: "⚠️"
        case .idNamespaced: "🏷️"
        case .cancelledRequestIDRewritten: "✂️"
        case .stderrDrained: "🧹"
        case .secretLeaseInjected: "🔐"
        case .secretLeaseDenied: "🔒"
        }
    }

    var kind: String {
        switch self {
        case .hubStarted: "hub.started"
        case .upstreamSpawned: "upstream.spawned"
        case .upstreamSpawnFailed: "upstream.spawn_failed"
        case .upstreamExited: "upstream.exited"
        case .upstreamRestartScheduled: "upstream.restart_scheduled"
        case .upstreamExhausted: "upstream.exhausted"
        case .upstreamRearmed: "upstream.rearmed"
        case .shimConnected: "shim.connected"
        case .shimDisconnected: "shim.disconnected"
        case .upstreamResponseRouted: "upstream.response_routed"
        case .upstreamNotificationBroadcast: "upstream.notification_broadcast"
        case .malformedFrameRejected: "frame.malformed_rejected"
        case .frameRejected: "frame.rejected"
        case .rootsNotificationDropped: "roots.notification_dropped"
        case .rootsRequestAnsweredByHub: "roots.request_answered_by_hub"
        case .upstreamUnavailableReply: "hub.upstream_unavailable_reply"
        case .idNamespaced: "frame.id_namespaced"
        case .cancelledRequestIDRewritten: "frame.cancelled_request_id_rewritten"
        case .stderrDrained: "upstream.stderr_drained"
        case .secretLeaseInjected: "upstream.secret_lease_injected"
        case .secretLeaseDenied: "upstream.secret_lease_denied"
        }
    }

    var fields: [String: String] {
        switch self {
        case let .hubStarted(socketDirectory, servers):
            ["socket_directory": socketDirectory, "servers": String(servers)]
        case let .upstreamSpawned(serverID, command, attempt):
            ["server": serverID, "command": command, "attempt": String(attempt)]
        case let .upstreamSpawnFailed(serverID, attempt):
            ["server": serverID, "attempt": String(attempt)]
        case let .upstreamExited(serverID, restarts):
            ["server": serverID, "restarts": String(restarts)]
        case let .upstreamRestartScheduled(serverID, restarts, backoffSeconds):
            [
                "server": serverID,
                "restarts": String(restarts),
                "backoff_seconds": String(format: "%.1f", backoffSeconds),
            ]
        case let .upstreamExhausted(serverID, restarts):
            ["server": serverID, "restarts": String(restarts)]
        case let .upstreamRearmed(serverID):
            ["server": serverID]
        case let .shimConnected(serverID, connection):
            ["server": serverID, "connection": connection]
        case let .shimDisconnected(serverID, connection):
            ["server": serverID, "connection": connection]
        case let .upstreamResponseRouted(serverID, connection):
            ["server": serverID, "connection": connection]
        case let .upstreamNotificationBroadcast(serverID, receivers):
            ["server": serverID, "receivers": String(receivers)]
        case let .malformedFrameRejected(serverID, connection):
            ["server": serverID, "connection": connection]
        case let .frameRejected(serverID, connection, reason):
            ["server": serverID, "connection": connection, "reason": reason]
        case let .rootsNotificationDropped(serverID, connection):
            ["server": serverID, "connection": connection]
        case let .rootsRequestAnsweredByHub(serverID):
            ["server": serverID]
        case let .upstreamUnavailableReply(serverID, connection):
            ["server": serverID, "connection": connection]
        case let .idNamespaced(serverID, connection):
            ["server": serverID, "connection": connection]
        case let .cancelledRequestIDRewritten(serverID, connection):
            ["server": serverID, "connection": connection]
        case let .stderrDrained(serverID, bytes, tail):
            ["server": serverID, "bytes": String(bytes), "tail": tail]
        case let .secretLeaseInjected(serverID, capability, environmentKey):
            ["server": serverID, "capability": capability.rawValue, "env_key": environmentKey]
        case let .secretLeaseDenied(serverID, capability, reason):
            ["server": serverID, "capability": capability.rawValue, "reason": reason.rawValue]
        }
    }

    var summary: String {
        let rendered = fields.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: " ")
        return "\(kind) \(rendered)"
    }
}

// MARK: - Sink

/// Where events go: os.Logger today, JSONL append alongside.
public struct HubTelemetry: Sendable {
    public static let shared = HubTelemetry()

    private let logger = Logger(subsystem: "ai.andromeda.mcp-hub", category: "hub")
    private let jsonlQueue = DispatchQueue(label: "ai.andromeda.mcp-hub.jsonl")
    private let jsonlPath: String

    public init(jsonlPath: String = "~/.andromeda/logs/mcp-hub.jsonl") {
        self.jsonlPath = (jsonlPath as NSString).expandingTildeInPath
    }

    public func event(_ event: HubEvent) {
        logger.info("\(event.glyph) \(event.summary, privacy: .public)")

        let line = Self.encode(event: event)
        jsonlQueue.async { [jsonlPath] in
            let url = URL(fileURLWithPath: jsonlPath)
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            if let data = (line + "\n").data(using: .utf8) {
                if !FileManager.default.fileExists(atPath: jsonlPath) {
                    FileManager.default.createFile(atPath: jsonlPath, contents: nil)
                }
                if let handle = FileHandle(forWritingAtPath: jsonlPath) {
                    defer { try? handle.close() }
                    _ = try? handle.seekToEnd()
                    try? handle.write(contentsOf: data)
                }
            }
        }
    }

    /// Stable JSONL encoding: {"ts": ..., "kind": ..., "fields": {...}}.
    static func encode(event: HubEvent, at date: Date = Date()) -> String {
        let ts = ISO8601DateFormatter().string(from: date)
        var object: [String: Any] = ["ts": ts, "kind": event.kind]
        for (key, value) in event.fields {
            object["f_\(key)"] = value
        }
        guard let data = try? JSONSerialization.data(
            withJSONObject: object, options: [.sortedKeys]
        ), let line = String(data: data, encoding: .utf8) else {
            return "{\"ts\":\"\(ts)\",\"kind\":\"\(event.kind)\"}"
        }
        return line
    }
}
