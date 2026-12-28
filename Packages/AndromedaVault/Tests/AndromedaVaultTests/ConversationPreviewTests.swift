import Foundation
import XCTest
@testable import AndromedaVault

final class ConversationPreviewTests: XCTestCase {
    /// Active branch only, no alternate branch or system messages.
    func testActiveBranch() throws {
        let data = Data("""
        [{"id":"c1","title":"Example","current_node":"a","mapping":{
          "root":{"parent":null,"message":null},
          "u":{"parent":"root","message":{"author":{"role":"user"},"content":{"content_type":"text","parts":["Question"]}}},
          "a":{"parent":"u","message":{"author":{"role":"assistant"},"content":{"content_type":"text","parts":["Answer"]}}},
          "alternate":{"parent":"u","message":{"author":{"role":"assistant"},"content":{"content_type":"text","parts":["Other"]}}}
        }}]
        """.utf8)
        let result = try ConversationImporter.preview(data: data, conversationID: "c1")
        XCTAssertEqual(result.turns.map(\.text), ["Question", "Answer"])
        XCTAssertEqual(result.omittedNodes, 2)
        XCTAssertThrowsError(try ConversationImporter.preview(data: data, conversationID: "missing"))
    }

    /// Malformed cyclic branches fail rather than hang.
    func testCycle() {
        let data = Data("""
        [{"id":"c1","current_node":"a","mapping":{"a":{"parent":"a","message":null}}}]
        """.utf8)
        XCTAssertThrowsError(try ConversationImporter.preview(data: data, conversationID: "c1"))
    }

    /// A handoff is explicitly a draft, not a generated factual summary.
    func testHandoff() {
        XCTAssertTrue(HandoffTemplate.render().contains("DRAFT"))
        XCTAssertTrue(HandoffTemplate.render().contains("next authorized action"))
    }
}
