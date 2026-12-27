import Foundation
import XCTest
@testable import AndromedaVault

final class VaultTests: XCTestCase {
    /// Verify repeatability, project scope and fail-closed visibility.
    func testScopeAndRepeat() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let records = ["public", "private", "internal", "friends", "unknown"].map {
            ReviewedMemory(id: UUID(), project: "sample", visibility: $0, narrative: "Synthetic", provenance: "fixture")
        } + [ReviewedMemory(id: UUID(), project: "other", visibility: "public", narrative: "Other", provenance: "fixture")]
        let exporter = VaultExporter()
        let first = try exporter.export(records, project: "sample", to: root)
        XCTAssertEqual(first.written, 1)
        XCTAssertEqual(first.excluded, 5)
        XCTAssertEqual(try exporter.export(records, project: "sample", to: root).unchanged, 1)
    }

    /// Existing notes remain unchanged even when the source changes.
    func testConflict() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        func record(_ body: String) -> ReviewedMemory {
            ReviewedMemory(id: id, project: "sample", visibility: "public", narrative: body, provenance: "fixture")
        }
        let exporter = VaultExporter()
        _ = try exporter.export([record("original")], project: "sample", to: root)
        XCTAssertThrowsError(try exporter.export([record("changed")], project: "sample", to: root))
        let note = root.appendingPathComponent("Andromeda-Generated").appendingPathComponent(id.uuidString.lowercased() + ".md")
        XCTAssertTrue(try String(contentsOf: note, encoding: .utf8).contains("original"))
    }
}
