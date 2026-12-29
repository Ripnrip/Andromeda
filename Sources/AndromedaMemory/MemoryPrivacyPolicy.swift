import Foundation

/// A pure privacy floor shared by runtime ingress, reconstructed records and projection authorization.
/// Classification never grants consent: a sensitive or uninspectably large payload stays local-only.
public enum MemoryPrivacyPolicy {
    /// Applies the mandatory content floor to the original request before any injected normalization.
    public static func effectivePrivacy(for intent: RememberIntent) -> PrivacyLevel {
        var scanner = SensitiveFieldScanner()
        if scanner.isRestricted(intent.content)
            || scanner.isRestricted(intent.source.subsystem)
            || scanner.isRestricted(intent.source.actor)
            || scanner.isRestricted(intent.source.label)
            || scanner.areRestricted(intent.tags, markerFields: true)
            || scanner.isRestricted(intent.metadata)
            || scanner.isRestricted(intent.relatedContext)
        {
            return .internal
        }
        return intent.privacyLevel
    }

    /// Rechecks every text-bearing record field, including derived summary and historical metadata.
    /// The recorded privacy label is a lower bound, not permission to bypass current content policy.
    public static func effectivePrivacy(for record: MemoryRecord) -> PrivacyLevel {
        var scanner = SensitiveFieldScanner()
        if scanner.isRestricted(record.content)
            || scanner.isRestricted(record.summary)
            || scanner.isRestricted(record.source.subsystem)
            || scanner.isRestricted(record.source.actor)
            || scanner.isRestricted(record.source.label)
            || scanner.areRestricted(record.tags, markerFields: true)
            || scanner.isRestricted(record.metadata)
            || scanner.isRestricted(record.relatedContext)
        {
            return .internal
        }
        return record.privacyLevel
    }

    /// Authorizes export only for explicitly public/project data that passes the current content floor.
    /// A queued snapshot is not continuing consent; retry callers must also resolve current authority.
    public static func isExportable(_ record: MemoryRecord) -> Bool {
        switch effectivePrivacy(for: record) {
        case .public, .project: true
        case .private, .internal: false
        }
    }

    /// Combines raw-input and classifier-output floors; normalization cannot erase forcing markers.
    static func effectivePrivacy(for intent: RememberIntent, classification: MemoryClassification) -> PrivacyLevel {
        let originalFloor = effectivePrivacy(for: intent)
        var scanner = SensitiveFieldScanner()
        if scanner.isRestricted(intent.content.trimmingCharacters(in: .whitespacesAndNewlines))
            || scanner.isRestricted(classification.summary)
            || scanner.isRestricted(intent.source.subsystem)
            || scanner.isRestricted(intent.source.actor)
            || scanner.isRestricted(intent.source.label)
            || scanner.areRestricted(classification.tags, markerFields: true)
            || scanner.isRestricted(classification.metadata)
            || scanner.isRestricted(intent.relatedContext)
        {
            return .internal
        }
        return originalFloor
    }

    /// Returns a derived policy view while preserving canonical identity, checksum and all payload fields.
    /// This deliberately does not rewrite or re-checksum historical journal events.
    static func reclassified(_ record: MemoryRecord) -> MemoryRecord {
        let privacy = effectivePrivacy(for: record)
        guard privacy != record.privacyLevel else { return record }
        return MemoryRecord(
            memoryID: record.memoryID,
            eventID: record.eventID,
            correlationID: record.correlationID,
            scope: record.scope,
            source: record.source,
            kind: record.kind,
            privacyLevel: privacy,
            summary: record.summary,
            content: record.content,
            tags: record.tags,
            metadata: record.metadata,
            relatedContext: record.relatedContext,
            checksum: record.checksum,
            createdAt: record.createdAt
        )
    }
}

/// Bounded, operation-local matching avoids non-Sendable shared Regex state and unbounded scanning.
/// The assignment suffix deliberately has no leading word boundary: underscores in prefixed keys
/// must not hide synthetic forms such as DATABASE_PASSWORD or SERVICE_API_KEY.
private struct SensitiveFieldScanner {
    private var remainingUTF8Bytes = 65_536
    private var remainingFields = 512

    /// Inspects a bounded field or conservatively restricts it when the inspection budget is exhausted.
    mutating func isRestricted(_ text: String, markerField: Bool = false) -> Bool {
        guard remainingFields > 0 else { return true }
        remainingFields -= 1
        let bytes = text.utf8.prefix(remainingUTF8Bytes + 1).count
        guard bytes <= remainingUTF8Bytes else { return true }
        remainingUTF8Bytes -= bytes

        if markerField {
            let delimiters = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "#[]"))
            let marker = text.trimmingCharacters(in: delimiters).lowercased()
            if marker.contains("cloak") || ["secret", "secrets", "credential", "credentials"].contains(marker) {
                return true
            }
        }

        // Compile-time literals cannot silently disappear on pattern-construction failure.
        // These match the existing shared visibility vocabulary without importing its storage package.
        // Word edges are spelled out because Swift's Unicode `\b` finds none in `cloak:x` or `password:x`.
        let cloak = #/(?i)(?:^|[^a-z0-9_])cloak(?![a-z0-9_])|\[secrets?\]|#(?:secrets?|credentials?)(?![a-z0-9_])|\[credentials?\]/#
        // GitHub tokens and a bare bearer secret are explicit alternatives. A short "Bearer" word does not match.
        let credential = #/(?i)AKIA[0-9A-Z]{16}|aws_secret_access_key|sk-[a-z0-9_-]{20,}|xox[baprs]-[0-9a-z]{10,}|-----BEGIN [A-Z ]*PRIVATE KEY-----|ghp_[a-z0-9]{16,}|github_pat_[a-z0-9_]{16,}|bearer[ \t]+[a-z0-9._~+/=-]{16,}/#
        let assignment = #/(?i)(password|passwd|api[_-]?key|client[_-]?secret|client[_-]?id)["']?\s*[:=]\s*("[^"]*"|'[^']*'|[^\s'"]+)/#
        return text.firstMatch(of: cloak) != nil
            || text.firstMatch(of: credential) != nil
            || text.firstMatch(of: assignment) != nil
    }

    /// Inspects array members incrementally without joining an unbounded aggregate string.
    mutating func areRestricted(_ fields: [String], markerFields: Bool = false) -> Bool {
        for field in fields {
            if isRestricted(field, markerField: markerFields) { return true }
        }
        return false
    }

    /// Checks metadata keys and values separately and recognizes split credential assignments.
    mutating func isRestricted(_ fields: [String: String]) -> Bool {
        for (key, value) in fields {
            if isRestricted(key, markerField: true) || isRestricted(value, markerField: true) { return true }
            // The individual fields were budgeted above; this bounded name check needs no joining.
            let credentialName = #/(?i)(password|passwd|api[_-]?key|client[_-]?secret|client[_-]?id)$/#
            if key.trimmingCharacters(in: .whitespacesAndNewlines).firstMatch(of: credentialName) != nil {
                return true
            }
        }
        return false
    }

    /// Includes contextual keys and values because they can also be persisted or exported by sinks.
    mutating func isRestricted(_ fields: [String: [String]]) -> Bool {
        for (key, values) in fields {
            if isRestricted(key, markerField: true) || areRestricted(values, markerFields: true) { return true }
        }
        return false
    }
}
