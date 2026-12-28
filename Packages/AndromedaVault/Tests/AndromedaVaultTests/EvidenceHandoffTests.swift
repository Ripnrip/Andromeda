import Foundation
import XCTest
@testable import AndromedaVault

final class EvidenceHandoffTests: XCTestCase {
    /// Ensure evidence references are project scoped and never expose raw transcript text.
    func testScopeAndPrivacy() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let preview = ConversationPreview(sourceID: "conversation", title: "Synthetic", turns: [
            .init(sourceID: "node", role: "user", text: "synthetic-private-body")
        ], omittedNodes: 0)
        let store = PrivateIngestion()
        _ = try store.ingest(preview, project: "A", into: root)
        _ = try store.ingest(preview, project: "B", into: root)
        let a = try EvidenceHandoff.render(project: "A", from: root)
        let b = try EvidenceHandoff.render(project: "B", from: root)
        XCTAssertTrue(a.contains("DRAFT"))
        XCTAssertFalse(a.contains("synthetic-private-body"))
        XCTAssertEqual(a.components(separatedBy: "- `andromeda-private-records/").count, 2)
        XCTAssertNotEqual(a, b)
        XCTAssertFalse(try EvidenceHandoff.render(project: "C", from: root).contains("- `andromeda-private-records/"))
    }
}
