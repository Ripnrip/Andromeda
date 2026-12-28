import Foundation
import XCTest
@testable import AndromedaVault

final class PrivateIngestionTests: XCTestCase {
    /// Verify incremental replay, project isolation, private classification and conflict refusal.
    func testReplayAndConflict() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        func preview(_ text: String) -> ConversationPreview {
            .init(sourceID: "conversation", title: "Synthetic", turns: [
                .init(sourceID: "node", role: "user", text: text)
            ], omittedNodes: 0)
        }
        let store = PrivateIngestion()
        XCTAssertEqual(try store.ingest(preview("original"), project: "A", into: root).added, 1)
        XCTAssertEqual(try store.ingest(preview("original"), project: "A", into: root).unchanged, 1)
        XCTAssertEqual(try store.ingest(preview("original"), project: "B", into: root).added, 1)
        XCTAssertThrowsError(try store.ingest(preview("changed"), project: "A", into: root))
        let dir = root.appendingPathComponent("andromeda-private-records")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 2)
        for file in files {
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: String])
            XCTAssertEqual(object["visibility"], "private")
            XCTAssertEqual(object["text"], "original")
        }
    }
}
