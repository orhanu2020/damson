import XCTest
@testable import DamsonServer

final class ServerGuardTests: XCTestCase {
    let g = AccessGuard(port: 4100, token: "secret-token")

    func testGuardAllowsLocalHostsWithToken() {
        XCTAssertEqual(g.check(host: "127.0.0.1:4100", origin: nil, cookieToken: "secret-token"), .allow)
        XCTAssertEqual(g.check(host: "localhost:4100", origin: "http://localhost:4100", cookieToken: "secret-token"), .allow)
        XCTAssertEqual(g.check(host: "127.0.0.1:4100", origin: "http://127.0.0.1:4100", cookieToken: "secret-token"), .allow)
    }

    func testGuardRejectsRebindingHost() {
        guard case .forbidden = g.check(host: "evil.test:4100", origin: nil, cookieToken: "secret-token") else { return XCTFail() }
        guard case .forbidden = g.check(host: nil, origin: nil, cookieToken: "secret-token") else { return XCTFail() }
    }

    func testGuardRejectsForeignOrigin() {
        guard case .forbidden = g.check(host: "127.0.0.1:4100", origin: "https://evil.test", cookieToken: "secret-token") else { return XCTFail() }
        guard case .forbidden = g.check(host: "127.0.0.1:4100", origin: "null", cookieToken: "secret-token") else { return XCTFail() }
    }

    func testGuardRejectsWrongPortOrigin() {
        guard case .forbidden = g.check(host: "127.0.0.1:4100", origin: "http://127.0.0.1:9999", cookieToken: "secret-token") else { return XCTFail() }
    }

    func testGuardRequiresToken() {
        XCTAssertEqual(g.check(host: "127.0.0.1:4100", origin: nil, cookieToken: nil), .unauthorized)
        XCTAssertEqual(g.check(host: "127.0.0.1:4100", origin: nil, cookieToken: "x"), .unauthorized)
    }

    func testPathGuardRejectsTraversalAbsoluteAndSymlinkEscape() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("handoff"), withIntermediateDirectories: true)
        try Data("b".utf8).write(to: root.appendingPathComponent("handoff/00-brief.md"))
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("pg-out-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("s".utf8).write(to: outside.appendingPathComponent("f"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: outside)

        XCTAssertNil(PathGuard.resolve("../x", inside: root))
        XCTAssertNil(PathGuard.resolve("/etc/passwd", inside: root))
        XCTAssertNil(PathGuard.resolve("app/../../x", inside: root))
        XCTAssertNil(PathGuard.resolve("", inside: root))
        XCTAssertNil(PathGuard.resolve("link/f", inside: root))
        let ok = PathGuard.resolve("handoff/00-brief.md", inside: root)
        XCTAssertEqual(ok?.lastPathComponent, "00-brief.md")
    }

    func testSessionTokenIsLongAndUrlSafe() {
        let t = SessionToken.random()
        XCTAssertGreaterThanOrEqual(t.count, 43)
        XCTAssertNil(t.rangeOfCharacter(from: CharacterSet(charactersIn: "+/=")))
        XCTAssertNotEqual(t, SessionToken.random())
    }
}
