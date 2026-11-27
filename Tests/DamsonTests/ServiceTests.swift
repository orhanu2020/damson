import XCTest
@testable import DamsonCore
@testable import DamsonService

final class ServiceTests: XCTestCase {
    func testEventEncodesTypeAndPayload() throws {
        let data = try JSONEncoder().encode(ServiceEvent.projectLog(projectID: "p1", line: "hi"))
        let obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertEqual(obj["type"] as? String, "project.log")
        XCTAssertEqual((obj["payload"] as? [String: Any])?["line"] as? String, "hi")
    }

    func testHubDeliversToEverySubscriberAndSurvivesOneEnding() async {
        let hub = EventHub()
        var a: AsyncStream<ServiceEvent>? = hub.subscribe()
        let b = hub.subscribe()
        a = nil                                    // first tab closes
        hub.publish(.notice("x"))
        var it = b.makeAsyncIterator()
        guard case .notice("x")? = await it.next() else { return XCTFail("no event") }
        _ = a
    }

    func testChatMessageImagesRoundTripAsBase64() throws {
        var m = ChatMessage(kind: .user, text: "t"); m.images = [Data([1, 2, 3])]
        let data = try JSONEncoder().encode(m)
        let obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertEqual(obj["images"] as? [String], [Data([1, 2, 3]).base64EncodedString()])
        let back = try JSONDecoder().decode(ChatMessage.self, from: data)
        XCTAssertEqual(back.images, [Data([1, 2, 3])]); XCTAssertEqual(back.id, m.id)
    }
}
