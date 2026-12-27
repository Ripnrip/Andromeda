import Foundation
import AndromedaVault

/// Explicit local invocation; no network or background process.
@main struct VaultCLI {
    static func main() throws {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.count == 5, args[0] == "export", args[4] == "--reviewed-public-only" else {
            print("Usage: andromeda-vault export <reviewed-records.json> <project> <vault-directory> --reviewed-public-only")
            throw VaultError.invalidScope
        }
        let records = try JSONDecoder().decode([ReviewedMemory].self, from: Data(contentsOf: URL(fileURLWithPath: args[1])))
        let report = try VaultExporter().export(records, project: args[2], to: URL(fileURLWithPath: args[3]))
        print(String(decoding: try JSONEncoder().encode(report), as: UTF8.self))
    }
}
