import Foundation
import AndromedaVault

/// Explicit local invocation; no network or background process.
@main struct VaultCLI {
    static func main() throws {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.count == 4, args[0] == "handoff", args[3] == "--local-private" {
            print(try EvidenceHandoff.render(project: args[1], from: URL(fileURLWithPath: args[2])))
            return
        }
        if args.count == 6, args[0] == "ingest", args[5] == "--local-private" {
            let source = URL(fileURLWithPath: args[1])
            let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize
            guard let size, size <= 64 * 1024 * 1024 else {
                throw ConversationImportError.oversizedInput
            }
            let preview = try ConversationImporter.preview(data: Data(contentsOf: source), conversationID: args[2])
            let report = try PrivateIngestion().ingest(preview, project: args[3], into: URL(fileURLWithPath: args[4]))
            print(String(decoding: try JSONEncoder().encode(report), as: UTF8.self))
            return
        }
        guard args.count == 5, args[0] == "export", args[4] == "--reviewed-public-only" else {
            print("Usage: andromeda-vault export <reviewed-records.json> <project> <vault-directory> --reviewed-public-only")
            throw VaultError.invalidScope
        }
        let records = try JSONDecoder().decode([ReviewedMemory].self, from: Data(contentsOf: URL(fileURLWithPath: args[1])))
        let report = try VaultExporter().export(records, project: args[2], to: URL(fileURLWithPath: args[3]))
        print(String(decoding: try JSONEncoder().encode(report), as: UTF8.self))
    }
}
