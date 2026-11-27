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

import Hummingbird
import HummingbirdTesting
import HummingbirdWSTesting
import HummingbirdWSClient
import HTTPTypes
@testable import DamsonService
@testable import DamsonCore
import DamsonSupport

/// Server tests: a service over temp files, a web root with a placeholder page.
@MainActor
final class ServerTests: XCTestCase {
    nonisolated let token = "test-token-0123456789"
    nonisolated let port = 4100

    func makeServer() throws -> (DamsonServer, DamsonService) {
        let (service, dir) = try makeService(teamAgent: StubTeamAgent(delayNanoseconds: 0))
        let web = dir.appendingPathComponent("web")
        try FileManager.default.createDirectory(at: web, withIntermediateDirectories: true)
        try Data("PLACEHOLDER".utf8).write(to: web.appendingPathComponent("index.html"))
        return (DamsonServer(service: service, port: port, token: token, webRoot: web), service)
    }

    /// Headers a browser tab of the Damson UI sends.
    nonisolated func tab(_ extra: [HTTPField.Name: String] = [:], cookie: Bool = true) -> HTTPFields {
        var h = HTTPFields()
        h[DamsonServer.hostField] = "127.0.0.1:\(port)"
        if cookie { h[.cookie] = "damson_session=\(token)" }
        for (k, v) in extra { h[k] = v }
        return h
    }

    func testTokenExchangeSetsCookieAndRedirects() async throws {
        let (server, _) = try makeServer()
        try await server.application().test(.router) { client in
            try await client.execute(uri: "/?t=\(token)", method: .get, headers: tab(cookie: false)) { res in
                XCTAssertEqual(res.status, .seeOther)
                XCTAssertEqual(res.headers[.location], "/")
                let cookie = res.headers[.setCookie] ?? ""
                XCTAssertTrue(cookie.contains("damson_session=\(self.token)"), cookie)
                XCTAssertTrue(cookie.contains("HttpOnly"), cookie)
                XCTAssertTrue(cookie.contains("SameSite=Strict"), cookie)
            }
            try await client.execute(uri: "/?t=wrong", method: .get, headers: tab(cookie: false)) { res in
                XCTAssertEqual(res.status, .unauthorized)
            }
        }
    }

    func testApiWithoutCookieIs401() async throws {
        let (server, _) = try makeServer()
        try await server.application().test(.router) { client in
            try await client.execute(uri: "/api/state", method: .get, headers: tab(cookie: false)) { res in
                XCTAssertEqual(res.status, .unauthorized)
            }
        }
    }

    func testApiWithForeignOriginOrHostIs403() async throws {
        let (server, _) = try makeServer()
        try await server.application().test(.router) { client in
            try await client.execute(uri: "/api/state", method: .get, headers: tab([.origin: "https://evil.test"])) { res in
                XCTAssertEqual(res.status, .forbidden)
            }
            var h = tab(); h[DamsonServer.hostField] = "evil.test:\(port)"
            try await client.execute(uri: "/api/state", method: .get, headers: h) { res in
                XCTAssertEqual(res.status, .forbidden)
            }
        }
    }

    func testStateReturnsProjects() async throws {
        let (server, service) = try makeServer()
        _ = service.createProject(name: "Alpha", brief: "b")
        try await server.application().test(.router) { client in
            try await client.execute(uri: "/api/state", method: .get, headers: tab()) { res in
                XCTAssertEqual(res.status, .ok)
                let obj = try JSONSerialization.jsonObject(with: Data(buffer: res.body)) as! [String: Any]
                let projects = obj["projects"] as! [[String: Any]]
                XCTAssertEqual(projects.first?["name"] as? String, "Alpha")
                XCTAssertNotNil(obj["settings"]); XCTAssertNotNil(obj["company"])
            }
        }
    }

    func testUnknownPathServesIndex() async throws {
        let (server, _) = try makeServer()
        try await server.application().test(.router) { client in
            try await client.execute(uri: "/projects/abc", method: .get, headers: tab()) { res in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(String(buffer: res.body), "PLACEHOLDER")
            }
            try await client.execute(uri: "/api/nope", method: .get, headers: tab()) { res in
                XCTAssertEqual(res.status, .notFound)
            }
            try await client.execute(uri: "/projects/abc", method: .get, headers: tab(cookie: false)) { res in
                XCTAssertEqual(res.status, .unauthorized)
            }
        }
    }

    /// A WebSocket the way a browser tab opens it: Origin and Cookie of the Damson UI.
    nonisolated func browserSocket(port: Int, origin: String? = nil, cookie: Bool = true) -> URLSessionWebSocketTask {
        var req = URLRequest(url: URL(string: "ws://localhost:\(port)/api/events")!)
        req.httpShouldHandleCookies = false
        req.setValue(origin ?? "http://localhost:\(port)", forHTTPHeaderField: "Origin")
        if cookie { req.setValue("damson_session=\(token)", forHTTPHeaderField: "Cookie") }
        let task = URLSession.shared.webSocketTask(with: req)
        task.resume()
        return task
    }

    nonisolated func type(of message: URLSessionWebSocketTask.Message) -> String {
        guard case .string(let t) = message,
              let o = try? JSONSerialization.jsonObject(with: Data(t.utf8)) as? [String: Any] else { return "" }
        return o["type"] as? String ?? ""
    }

    func testEventsStreamAndSurviveAClosedTab() async throws {
        let (server, service) = try makeServer()
        try await server.application(port: 0).test(.live) { client in
            let port = client.port!
            // First tab: gets hello, then closes.
            let first = browserSocket(port: port)
            let m0 = try await first.receive(); XCTAssertEqual(type(of: m0), "hello")
            first.cancel(with: .goingAway, reason: nil)
            // Second tab keeps receiving.
            let second = browserSocket(port: port)
            let m1 = try await second.receive(); XCTAssertEqual(type(of: m1), "hello")
            await MainActor.run { _ = service.createProject(name: "Live", brief: "b"); service.events.publish(.notice("x")) }
            let m2 = try await second.receive(); XCTAssertEqual(type(of: m2), "project.updated")
            let m3 = try await second.receive(); XCTAssertEqual(type(of: m3), "notice")
            second.cancel(with: .goingAway, reason: nil)
        }
        for _ in 0..<200 where service.events.subscriberCount > 0 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(service.events.subscriberCount, 0)
    }

    func testEventsRefuseForeignOriginAndMissingCookie() async throws {
        let (server, _) = try makeServer()
        try await server.application(port: 0).test(.live) { client in
            let port = client.port!
            for socket in [browserSocket(port: port, origin: "https://evil.test"), browserSocket(port: port, cookie: false)] {
                do {
                    _ = try await socket.receive()
                    XCTFail("upgraded a socket that should be refused")
                } catch {}
            }
        }
    }
}
