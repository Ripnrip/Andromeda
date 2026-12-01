import Foundation
import MemoryKit
import Testing

/// Pure contract proofs only: these tests never open a store, spawn a process, or call a provider.
@Suite("Memory v1 verb contract")
struct MemoryV1VerbContractTests {
    private struct AliasContract: Sendable {
        let alias: MemoryCompatibilityAlias
        let id: String
        let verb: MemoryVerb
        let kind: CurtainWriteKind
        let hotPath: Bool
    }

    // Independent wire spellings deliberately pin the existing compatibility vocabulary.
    // Adding or renaming a client alias must be an explicit contract decision, not an inferred spelling.
    private static let aliases: [AliasContract] = [
        .init(alias: .memoryRecallDotted, id: "memory.recall", verb: .recall, kind: .episodic, hotPath: true),
        .init(alias: .recallShort, id: "recall", verb: .recall, kind: .episodic, hotPath: true),
        .init(alias: .memoryStoreDotted, id: "memory.store", verb: .retain, kind: .episodic, hotPath: true),
        .init(alias: .memoryStoreUnderscore, id: "memory_store", verb: .retain, kind: .episodic, hotPath: true),
        .init(alias: .storeShort, id: "store", verb: .retain, kind: .episodic, hotPath: true),
        .init(alias: .retainShort, id: "retain", verb: .retain, kind: .episodic, hotPath: true),
        .init(alias: .memoryForgetDotted, id: "memory.forget", verb: .forget, kind: .episodic, hotPath: true),
        .init(alias: .forgetShort, id: "forget", verb: .forget, kind: .episodic, hotPath: true),
        .init(alias: .memoryHealthDotted, id: "memory.health", verb: .health, kind: .episodic, hotPath: true),
        .init(alias: .healthShort, id: "health", verb: .health, kind: .episodic, hotPath: true),
        .init(alias: .memoryJournalDotted, id: "memory.journal", verb: .retain, kind: .journal, hotPath: false),
        .init(alias: .journalShort, id: "journal", verb: .retain, kind: .journal, hotPath: false),
        .init(
            alias: .memorySessionDumpDotted, id: "memory.session_dump",
            verb: .retain, kind: .sessionDump, hotPath: false
        ),
        .init(alias: .sessionDumpUnderscore, id: "session_dump", verb: .retain, kind: .sessionDump, hotPath: false),
        .init(alias: .sessionDumpSpaced, id: "session dump", verb: .retain, kind: .sessionDump, hotPath: false),
        .init(alias: .inferWrite, id: "infer.write", verb: .retain, kind: .inferAliasDeprecated, hotPath: true),
        .init(alias: .inferShort, id: "infer", verb: .retain, kind: .inferAliasDeprecated, hotPath: true),
    ]

    /// Pins canonical IDs and order without promoting any compatibility alias to a new client verb.
    @Test("Canonical verbs remain closed and retain their wire values")
    func canonicalContract() throws {
        let expected: [(verb: MemoryVerb, id: String)] = [
            (.recall, "memory_recall"),
            (.retain, "memory_retain"),
            (.forget, "memory_forget"),
            (.health, "memory_health"),
        ]
        #expect(MemoryVerbSurface.canonicalIDs == expected.map(\.id))
        #expect(MemoryVerb.allCases == expected.map(\.verb))

        for contract in expected {
            #expect(contract.verb.rawValue == contract.id)
            #expect(MemoryVerbSurface.resolve(contract.id) == .canonical(contract.verb))
            #expect(MemoryVerbSurface.resolve(" \t\(contract.id.uppercased())\r\n") == .canonical(contract.verb))
            #expect(MemoryVerbSurface.isCanonicalHotPath(contract.id))
            #expect(CurtainWriteKindResolver.resolve(capabilityAlias: contract.id) == .episodic)

            let encoded = try JSONEncoder().encode(contract.verb)
            #expect(try JSONDecoder().decode(String.self, from: encoded) == contract.id)
            #expect(try JSONDecoder().decode(MemoryVerb.self, from: encoded) == contract.verb)
        }
    }

    /// Checks the complete existing alias set, including non-write aliases whose kind is only a fallback.
    /// Write-kind resolution is metadata for retain intake, not permission to dispatch recall as a write.
    @Test("Every existing alias has an exact verb, kind, and legacy hot-path classification")
    func completeAliasContract() {
        #expect(MemoryCompatibilityAlias.allCases.map(\.rawValue) == Self.aliases.map(\.id))
        let expectedMap = Dictionary(uniqueKeysWithValues: Self.aliases.map { ($0.id, $0.verb) })
        #expect(MemoryVerbSurface.compatibilityAliases == expectedMap)
        #expect(MemoryVerbSurface.offHotPathAliases == Set(Self.aliases.filter { !$0.hotPath }.map(\.id)))

        for contract in Self.aliases {
            #expect(contract.alias.rawValue == contract.id)
            #expect(contract.alias.verb == contract.verb)
            #expect(contract.alias.isHotPath == contract.hotPath)
            #expect(MemoryVerbSurface.resolve(contract.id) == .compatibilityShim(
                contract.verb, alias: contract.id, hotPath: contract.hotPath
            ))
            #expect(CurtainWriteKindResolver.resolve(capabilityAlias: contract.id) == contract.kind)
            #expect(!MemoryVerbSurface.isCanonicalHotPath(contract.id))
        }
    }

    /// Reproduces the normalization mismatch: previously padded journal/session/infer aliases resolved
    /// to retain but silently lost their special kind. Both parsers must agree on the normalized ID.
    @Test("Alias normalization preserves write-kind semantics")
    func normalizedAliasKinds() {
        for contract in Self.aliases {
            let padded = " \t\(contract.id.uppercased())\r\n"
            let expected = MemoryVerbResolution.compatibilityShim(
                contract.verb, alias: contract.id, hotPath: contract.hotPath
            )
            #expect(MemoryVerbSurface.resolve(padded) == expected)
            #expect(CurtainWriteKindResolver.resolve(capabilityAlias: padded) == contract.kind)
            #expect(!MemoryVerbSurface.isCanonicalHotPath(padded))
        }
    }

    /// The deprecated infer spellings remain episodic retain shims, never canonical generation verbs.
    /// Their legacy hot-path flag is not an advertisement; only canonicalIDs define canonical verbs.
    @Test("Deprecated infer alias cannot acquire inference semantics")
    func inferRemainsDeprecatedMemoryWrite() {
        for alias in [MemoryCompatibilityAlias.inferWrite, .inferShort] {
            #expect(alias.verb == .retain)
            #expect(CurtainWriteKindResolver.resolve(capabilityAlias: alias.rawValue) == .inferAliasDeprecated)
            #expect(!MemoryVerbSurface.canonicalIDs.contains(alias.rawValue))
            #expect(!MemoryVerbSurface.isCanonicalHotPath(alias.rawValue))
        }
        #expect(MemoryVerbSurface.resolve("infer.generate") == nil)
        #expect(MemoryVerbSurface.resolve("write.too") == nil)
    }

    /// Rejects wildcard, prefix/suffix, command-line, and invented-alias input at the dispatch parser.
    /// The resolver's established episodic fallback must not fabricate journal/session/infer kinds.
    @Test("Unknown capabilities and near matches cannot extend the surface")
    func unsupportedCapabilities() {
        let unsupported = [
            "", " \t\r\n", "memory.*", "memory", "memory.write", "memory.retain",
            "memory_journal", "memory_session_dump", "sessiondump", "memory.session-dump",
            "memory.session_dump.extra", "memory.journal.extra", "infer.write.extra", "infer_write",
            "memory.store payload", "memory.recall payload", "memory.journal payload",
            "memory.session_dump payload", "infer.write payload", "session  dump", "session\tdump",
            "prefix.memory.store", "prefix.infer.write", "memory.store\u{0}",
        ]
        for id in unsupported {
            #expect(MemoryVerbSurface.resolve(id) == nil)
            #expect(!MemoryVerbSurface.isCanonicalHotPath(id))
            #expect(CurtainWriteKindResolver.resolve(capabilityAlias: id) == .episodic)
        }
        #expect(CurtainWriteKindResolver.resolve(capabilityAlias: nil) == .episodic)
    }

    /// Write-kind raw values are persisted metadata, not new capability IDs. Preserve their existing
    /// Codable representation, including the tombstone kind that only the forget path assigns.
    @Test("Write-kind serialization remains compatible")
    func persistedWriteKinds() throws {
        let expected: [(kind: CurtainWriteKind, id: String)] = [
            (.episodic, "episodic"),
            (.journal, "journal"),
            (.sessionDump, "sessionDump"),
            (.inferAliasDeprecated, "inferAliasDeprecated"),
            (.forgetTombstone, "forgetTombstone"),
        ]
        for contract in expected {
            let encoded = try JSONEncoder().encode(contract.kind)
            #expect(try JSONDecoder().decode(String.self, from: encoded) == contract.id)
            #expect(try JSONDecoder().decode(CurtainWriteKind.self, from: encoded) == contract.kind)
        }
    }
}
