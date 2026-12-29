/**
 * 🎭 The VisibilityFilter - The Sentinel of the Sanctum
 *
 * "Standing at the gates of the digital memory palace,
 * discerning which thoughts may soar into the shared ether,
 * and which must remain locked in the dark vault of private contemplation."
 *
 * - The Spellbinding Museum Director of Security & Privacy
 */

import Foundation

/// 🌟 Represents the standard classification of memory visibility
public enum VisibilityClass: String, Sendable, Codable, CaseIterable {
    case `public` = "public"
    case friends = "friends"
    case `private` = "private"
    case `internal` = "internal"

    /// 🔮 Parse a raw visibility string case-insensitively; unknown → nil (caller fail-closes to private)
    public static func parse(_ raw: String) -> VisibilityClass? {
        VisibilityClass(rawValue: raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }
}

/// 🌟 Defines target destinations/pipelines for episodic memories
public enum PipelineTarget: Sendable, Equatable, CaseIterable {
    /// iCloud / CloudKit private DB (own satellites) — public + friends only
    case externalReplication
    /// Explicit CloudKit alias of `externalReplication` (same gate)
    case cloudKit
    /// Qdrant / externalized vector graph — public + friends; never private/internal
    case vectorUpload
    /// Friends-facing export graph — public + friends
    case friendsExport
    /// Explicit export alias of `friendsExport` (same gate)
    case export
    /// Unrestricted public share surface — **public only** (friends stay cloaked from the town square)
    case publicShare
    /// Explicit share alias of `publicShare` (same gate)
    case share
    /// Local LadybugDB indexing — all classes
    case ladybugIndex
    /// Local Obsidian materialization — all classes
    case localMaterialization
}

/// 🎭 VisibilityFilter - Discerns dynamic visibility, redacts secrets, and gates pipelines on-device
public enum VisibilityFilter: Sendable {

    /// Match complete assignments, including quoted values and JSON-style keys.
    /// Consume configuration-name prefixes without a leading word boundary: underscore is
    /// a word character, and baseline sensitive-suffix recognition must remain fail-closed.
    /// Classification and redaction share this pattern so quoting cannot bypass either gate.
    private static var keyedSecretPattern: String { #"(?i)[a-z0-9_-]*"# + keyedSecretCore }

    /// The shared part. Classification only asks whether a match exists, and the prefix above can be
    /// empty, so leaving it out can't change the answer. It avoids rescanning every long word.
    /// No `\b` after the name: in Swift's Unicode rules `password:x` has no word boundary at the colon,
    /// so it slipped through. The separator that must follow already ends the name.
    private static var keyedSecretCore: String {
        #"(?i)(password|passwd|api[_-]?key|client[_-]?secret|client[_-]?id)["']?\s*[:=]\s*("[^"]*"|'[^']*'|[^\s'"]+)"#
    }

    /// GitHub tokens and a bare bearer secret. A computed compile-time literal cannot be dropped by `try?`.
    /// A lone "Bearer" word does not match: whitespace and a token of at least 16 characters are required.
    private static var forcedCredential: Regex<Substring> {
        #/(?i)ghp_[a-z0-9]{16,}|github_pat_[a-z0-9_]{16,}|bearer[ \t]+[a-z0-9._~+/=-]{16,}/#
    }

    // 🌟 Sensitive credential regex patterns — computed (Regex is non-Sendable; avoid static let)
    private static var sensitiveRegexes: [Regex<AnyRegexOutput>] {
        [
            #"AKIA[0-9A-Z]{16}"#,
            #"(?i)aws_secret_access_key"#,
            #"sk-[a-zA-Z0-9_-]{20,}"#,
            #"xox[baprs]-[0-9a-zA-Z]{10,}"#,
            #"-----BEGIN [A-Z ]*PRIVATE KEY-----"#,
            keyedSecretCore
        ].compactMap { try? Regex($0) }
    }

    // 🌟 Cloak / secrets markers in narrative text — computed for Sendable safety
    // Word edges are spelled out: Swift's Unicode `\b` finds no edge in `cloak:x` or `cloak.txt`, so
    // those slipped through. `MemoryPrivacyPolicy` keeps the same vocabulary; change both together.
    private static var cloakPatterns: [Regex<AnyRegexOutput>] {
        [
            #"(?i)\[cloak\]"#,
            #"(?i)#cloak(?![a-z0-9_])"#,
            #"(?i)(?:^|[^a-z0-9_])cloak(?![a-z0-9_])"#,
            #"(?i)\[secrets?\]"#,
            #"(?i)#secrets?(?![a-z0-9_])"#,
            #"(?i)\[credentials?\]"#,
            #"(?i)#credentials?(?![a-z0-9_])"#
        ].compactMap { try? Regex($0) }
    }

    /// The classification patterns, compiled once so a caller with many records doesn't recompile them
    /// for each one. `Regex` isn't Sendable, so make one where it's used rather than sharing it.
    struct Patterns {
        fileprivate let cloak = VisibilityFilter.cloakPatterns
        fileprivate let forced = VisibilityFilter.forcedCredential
        fileprivate let sensitive = VisibilityFilter.sensitiveRegexes
    }

    /// 🌟 Determine dynamic visibility class based on narrative content, suggested visibility, and tags.
    /// Cloak, secret, and credential markers or assignments force `internal`, including in tags.
    public static func determineVisibility(
        for narrative: String,
        suggestedVisibility: String = "private",
        tags: [String] = []
    ) -> String {
        determineVisibility(for: narrative, suggestedVisibility: suggestedVisibility, tags: tags, using: Patterns())
    }

    /// The same decision, with patterns the caller already compiled.
    static func determineVisibility(
        for narrative: String,
        suggestedVisibility: String,
        tags: [String],
        using patterns: Patterns
    ) -> String {
        // 1. Explicit cloak / secrets tags → internal (the vault door slams)
        if tagsContainCloakOrSecrets(tags) {
            return VisibilityClass.internal.rawValue
        }

        // 2. Treat tag payloads as content too; metadata must not bypass the narrative gate.
        let content = [narrative] + tags
        for pattern in patterns.cloak {
            if content.contains(where: { (try? pattern.firstMatch(in: $0)) != nil }) {
                return VisibilityClass.internal.rawValue
            }
        }

        // 3. Credential / secret patterns in narrative or tags → internal.
        // The compile-time token pattern is checked on its own so it cannot disappear from the `try?` list.
        if content.contains(where: { $0.firstMatch(of: patterns.forced) != nil }) {
            return VisibilityClass.internal.rawValue
        }
        for pattern in patterns.sensitive {
            if content.contains(where: { (try? pattern.firstMatch(in: $0)) != nil }) {
                return VisibilityClass.internal.rawValue
            }
        }

        // 4. Honor suggested class; unknown → private (fail closed)
        return VisibilityClass.parse(suggestedVisibility)?.rawValue
            ?? VisibilityClass.private.rawValue
    }

    /// 🌟 Redact sensitive credentials/API keys from narrative text with poetic placeholders
    public static func redactSensitiveData(in narrative: String) -> String {
        var redactedNarrative = narrative.replacing(forcedCredential, with: "[🔒 REDACTED SECRET]")

        let literalReplacements: [(String, String)] = [
            (#"AKIA[0-9A-Z]{16}"#, "[🔒 REDACTED AWS ACCESS KEY]"),
            (#"sk-[a-zA-Z0-9_-]{20,}"#, "[🔒 REDACTED API KEY]"),
            (#"xox[baprs]-[0-9a-zA-Z]{10,}"#, "[🔒 REDACTED SLACK TOKEN]"),
            (
                #"-----BEGIN [A-Z ]*PRIVATE KEY-----(?s).*?-----END [A-Z ]*PRIVATE KEY-----"#,
                "[🔒 REDACTED PRIVATE KEY]"
            )
        ]

        for (pattern, placeholder) in literalReplacements {
            if let regex = try? Regex(pattern) {
                redactedNarrative = redactedNarrative.replacing(regex, with: placeholder)
            }
        }

        // Replace all original assignments in one pass, without rematching inserted placeholders
        // or silently leaving credentials after an arbitrary replacement-count limit.
        if let keyedSecretRegex = try? Regex(keyedSecretPattern) {
            redactedNarrative = redactedNarrative.replacing(keyedSecretRegex, with: "[🔒 REDACTED SECRET]")
        }

        return redactedNarrative
    }

    /// 🌟 Verify whether a record with given visibility class may enter the target pipeline.
    ///
    /// Rules:
    /// - **CloudKit / export / vector / friendsExport:** drop `private` + `internal`; allow `public` + `friends`
    /// - **publicShare / share:** allow `public` only (friends never enter the town square)
    /// - **ladybug / local materialization:** all classes remain on-device
    public static func isAllowed(visibility: String, target: PipelineTarget) -> Bool {
        let vClass = VisibilityClass.parse(visibility) ?? .private

        switch target {
        case .externalReplication, .cloudKit, .vectorUpload, .friendsExport, .export:
            return vClass == .public || vClass == .friends

        case .publicShare, .share:
            return vClass == .public

        case .ladybugIndex, .localMaterialization:
            return true
        }
    }

    /// 🌟 True when the pipeline leaves the local device (share / export / CloudKit / vectors)
    public static func leavesDevice(_ target: PipelineTarget) -> Bool {
        switch target {
        case .externalReplication, .cloudKit, .vectorUpload, .friendsExport, .export, .publicShare, .share:
            return true
        case .ladybugIndex, .localMaterialization:
            return false
        }
    }

    /// 🌟 Gatekeeper payload verifier. Filters out restricted items.
    public static func filterRecords<T>(
        _ records: [T],
        visibilityKeyPath: KeyPath<T, String>,
        target: PipelineTarget
    ) -> [T] {
        records.filter { record in
            isAllowed(visibility: record[keyPath: visibilityKeyPath], target: target)
        }
    }

    /// 🔮 Classify then redact — the pre-export ritual before anything leaves the sanctum
    public static func prepareForEgress(
        narrative: String,
        suggestedVisibility: String = "private",
        tags: [String] = []
    ) -> (visibility: String, redactedNarrative: String) {
        let visibility = determineVisibility(
            for: narrative,
            suggestedVisibility: suggestedVisibility,
            tags: tags
        )
        let redacted = redactSensitiveData(in: narrative)
        return (visibility, redacted)
    }

    // MARK: - Private helpers

    /// 🎨 Tag array harbors cloak or secrets? The cloak wins.
    private static func tagsContainCloakOrSecrets(_ tags: [String]) -> Bool {
        tags.contains { tag in
            let markerDelimiters = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "#[]"))
            let normalized = tag.trimmingCharacters(in: markerDelimiters).lowercased()
            if normalized == "cloak" || normalized.contains("cloak") { return true }
            if normalized == "secret" || normalized == "secrets" { return true }
            if normalized == "credential" || normalized == "credentials" { return true }
            return false
        }
    }
}
