import AndromedaSecrets
import Foundation

// MARK: - Diagnostic scrub

/// Last stderr line kept in telemetry. Credential-shaped lines are replaced
/// wholesale so a child that prints an env dump cannot land in the jsonl.
public enum DiagnosticScrub {
    private static let markers = [
        "api_key", "api-key", "apikey", "token", "secret", "password",
        "authorization", "bearer", "github_pat_",
    ]

    private static let leakDetector = SecretLeakDetector()

    /// Scrub the whole line first, then clip. Clipping before the scrub
    /// can cut a credential in half and leave the remaining half loggable.
    public static func tail(_ data: Data, limit: Int = 180) -> String {
        let text = String(decoding: data, as: UTF8.self)
        let line = text.split(whereSeparator: \.isNewline).last.map(String.init) ?? text
        return String(redact(line).prefix(limit))
    }

    /// Complete stderr lines from one pipe read. A chunk that ends mid-line
    /// stays in `assembler` — scrubbing each `availableData` slice on its
    /// own leaks the second half of a split credential (Codex P2).
    public static func completedLines(_ data: Data, assembler: BoundedDiagnosticAssembler) -> [String] {
        assembler.append(data).map { tail($0) }
    }

    static func redact(_ line: String) -> String {
        let lower = line.lowercased()
        if markers.contains(where: { lower.contains($0) }) || !leakDetector.isClean(line) {
            return "<redacted>"
        }
        return line
    }
}

/// Stderr-only assembler. Caps the unterminated tail so a newline-less
/// progress stream cannot retain every byte, and never emits a fragment of
/// a line that crossed the cap — that fragment can be the secret half.
/// `@unchecked Sendable`: `lock` guards `buffer` and `discarding`.
public final class BoundedDiagnosticAssembler: @unchecked Sendable {
    public static let defaultLimit = 1024
    public static let droppedMarker = "<dropped oversized diagnostic>"

    private let lock = NSLock()
    private var buffer = Data()
    private var discarding = false
    private let limit: Int

    public init(limit: Int = defaultLimit) {
        self.limit = limit
    }

    public func append(_ data: Data) -> [Data] {
        lock.lock()
        defer { lock.unlock() }
        var lines: [Data] = []
        for byte in data {
            if byte == 0x0A || byte == 0x0D {
                lines.append(contentsOf: finishLine())
                continue
            }
            if discarding {
                continue
            }
            if buffer.count >= limit {
                discarding = true
                buffer.removeAll(keepingCapacity: false)
                continue
            }
            buffer.append(byte)
        }
        return lines
    }

    /// Pipe closed. A discarded overflow becomes the marker, never the bytes.
    public func flush() -> Data {
        lock.lock()
        defer { lock.unlock() }
        if discarding {
            discarding = false
            buffer.removeAll(keepingCapacity: false)
            return Data(Self.droppedMarker.utf8)
        }
        let pending = buffer
        buffer.removeAll(keepingCapacity: false)
        return pending
    }

    public var pendingByteCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return buffer.count
    }

    private func finishLine() -> [Data] {
        if discarding {
            discarding = false
            buffer.removeAll(keepingCapacity: false)
            return [Data(Self.droppedMarker.utf8)]
        }
        if buffer.isEmpty {
            return []
        }
        let line = buffer
        buffer.removeAll(keepingCapacity: false)
        return [line]
    }
}

// MARK: - Census

/// What the jsonl says each upstream last did. `mcp-hub status` is a
/// different process from the daemon, so it cannot read the supervisor's
/// memory — the log is the contract.
public enum UpstreamCensus {
    public enum Phase: String, Equatable, Sendable {
        case unknown
        case up
        case exited
        case exhausted
        case rearmed
    }

    /// Last lifecycle kind per server id. Non-lifecycle lines are ignored.
    public static func phases(in jsonl: String) -> [String: Phase] {
        var phases: [String: Phase] = [:]
        for line in jsonl.split(whereSeparator: \.isNewline) {
            guard let event = Event(line: String(line)) else { continue }
            phases[event.server] = event.phase
        }
        return phases
    }

    private struct Event {
        let server: String
        let phase: Phase

        init?(line: String) {
            guard let data = line.data(using: .utf8),
                let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let kind = object["kind"] as? String,
                let server = object["f_server"] as? String,
                let phase = Self.phase(for: kind)
            else {
                return nil
            }
            self.server = server
            self.phase = phase
        }

        private static func phase(for kind: String) -> Phase? {
            switch kind {
            case "upstream.spawned": .up
            case "upstream.exited", "upstream.spawn_failed": .exited
            case "upstream.exhausted": .exhausted
            case "upstream.rearmed": .rearmed
            default: nil
            }
        }
    }
}
