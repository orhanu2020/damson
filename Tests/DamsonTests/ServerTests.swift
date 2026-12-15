import XCTest
@testable import DamsonServer

final class ServerGuardTests: XCTestCase {
    let g = AccessGuard(port: 4100, token: "secret-token")

    func testGuardAllowsLocalHostsWithToken() {
        XCTAssertEqual(g.check(host: "127.0.0.1:4100", origin: nil, token: "secret-token"), .allow)
        XCTAssertEqual(g.check(host: "localhost:4100", origin: "http://localhost:4100", token: "secret-token"), .allow)
        XCTAssertEqual(g.check(host: "127.0.0.1:4100", origin: "http://127.0.0.1:4100", token: "secret-token"), .allow)
    }

    func testGuardRejectsRebindingHost() {
        guard case .forbidden = g.check(host: "evil.test:4100", origin: nil, token: "secret-token") else { return XCTFail() }
        guard case .forbidden = g.check(host: nil, origin: nil, token: "secret-token") else { return XCTFail() }
    }

    func testGuardRejectsForeignOrigin() {
        guard case .forbidden = g.check(host: "127.0.0.1:4100", origin: "https://evil.test", token: "secret-token") else { return XCTFail() }
        guard case .forbidden = g.check(host: "127.0.0.1:4100", origin: "null", token: "secret-token") else { return XCTFail() }
    }

    func testGuardRejectsWrongPortOrigin() {
        guard case .forbidden = g.check(host: "127.0.0.1:4100", origin: "http://127.0.0.1:9999", token: "secret-token") else { return XCTFail() }
    }

    func testGuardRequiresToken() {
        XCTAssertEqual(g.check(host: "127.0.0.1:4100", origin: nil, token: nil), .unauthorized)
        XCTAssertEqual(g.check(host: "127.0.0.1:4100", origin: nil, token: "x"), .unauthorized)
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
@testable import DamsonTools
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
        if cookie { h[.authorization] = "Bearer \(token)" }
        for (k, v) in extra { h[k] = v }
        return h
    }

    func testSignInLinkServesPageAndNeverSetsACookie() async throws {
        let (server, _) = try makeServer()
        try await server.application().test(.router) { client in
            try await client.execute(uri: "/?t=\(token)", method: .get, headers: tab(cookie: false)) { res in
                XCTAssertEqual(res.status, .ok)
                XCTAssertNil(res.headers[.setCookie])
                XCTAssertEqual(res.headers[HTTPField.Name("Referrer-Policy")!], "no-referrer")
                XCTAssertEqual(String(buffer: res.body), "PLACEHOLDER")
            }
            // A cookie is not a credential any more (cookies are shared by every port on localhost).
            var h = tab(cookie: false); h[.cookie] = "damson_session=\(token)"
            try await client.execute(uri: "/api/state", method: .get, headers: h) { res in
                XCTAssertEqual(res.status, .unauthorized)
            }
            var wrong = tab(cookie: false); wrong[.authorization] = "Bearer nope"
            try await client.execute(uri: "/api/state", method: .get, headers: wrong) { res in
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
            var h = tab(cookie: false); h[DamsonServer.hostField] = "evil.test:\(port)"
            try await client.execute(uri: "/projects/abc", method: .get, headers: h) { res in
                XCTAssertEqual(res.status, .forbidden)
            }
        }
    }

    /// A WebSocket the way a browser tab opens it: Origin and Cookie of the Damson UI.
    nonisolated func browserSocket(port: Int, origin: String? = nil, cookie: Bool = true) -> URLSessionWebSocketTask {
        var req = URLRequest(url: URL(string: "ws://localhost:\(port)/api/events")!)
        req.httpShouldHandleCookies = false
        req.setValue(origin ?? "http://localhost:\(port)", forHTTPHeaderField: "Origin")
        if cookie { req.setValue("damson, auth.\(token)", forHTTPHeaderField: "Sec-WebSocket-Protocol") }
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

    func testResetClosesOpenSockets() async throws {
        let (server, _) = try makeServer()
        try await server.application(port: 0).test(.live) { client in
            let socket = browserSocket(port: client.port!)
            let hello = try await socket.receive()
            XCTAssertEqual(type(of: hello), "hello")
            server.setToken("a-brand-new-token-value")
            do {
                _ = try await socket.receive()
                XCTFail("socket kept streaming after reset")
            } catch {}
        }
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

// MARK: Project API (Task 8)

@MainActor
final class ProjectAPITests: XCTestCase {
    let t = ServerTests()

    func send(_ server: DamsonServer, _ method: HTTPRequest.Method, _ uri: String, json: Any? = nil,
              check: @escaping @Sendable (TestResponse) throws -> Void) async throws {
        let body = try json.map { ByteBuffer(bytes: try JSONSerialization.data(withJSONObject: $0)) }
        var headers = t.tab()
        if body != nil { headers[.contentType] = "application/json" }
        try await server.application().test(.router) { client in
            try await client.execute(uri: uri, method: method, headers: headers, body: body) { res in try check(res) }
        }
    }

    nonisolated static func obj(_ res: TestResponse) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(buffer: res.body)) as! [String: Any]
    }

    /// A 1×1 PNG.
    static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!

    func testCreateProjectSavesPicturesAndLinks() async throws {
        let (server, service) = try t.makeServer()
        try await send(server, .post, "/api/projects", json: ["name": "Goal", "brief": "Track goals", "links": ["https://a.test"],
                                                           "pictures": [Self.png.base64EncodedString()]]) { res in
            XCTAssertEqual(res.status, .created)
            XCTAssertEqual(try Self.obj(res)["name"] as? String, "Goal")
        }
        let p = try XCTUnwrap(service.projects.first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: p.folderURL.appendingPathComponent("handoff/examples/example-01.png").path))
        XCTAssertEqual(ProjectFlow.exampleLinks(in: p), ["https://a.test"])
        try await send(server, .post, "/api/projects", json: ["name": "", "brief": "x"]) { res in XCTAssertEqual(res.status, .badRequest) }
    }

    func testRenameViaPatch() async throws {
        let (server, service) = try t.makeServer()
        let p = service.createProject(name: "Old", brief: "b")
        try await send(server, .patch, "/api/projects/\(p.id)", json: ["name": "New"]) { res in
            XCTAssertEqual(res.status, .ok)
            XCTAssertEqual(try Self.obj(res)["name"] as? String, "New")
        }
        XCTAssertEqual(service.projects.first?.name, "New")
    }

    func testEditWhileRunningIs409() async throws {
        let (server, service) = try t.makeServer()
        let p = service.createProject(name: "Run", brief: "b")
        service.markRunningForTests(p.id)
        try await send(server, .post, "/api/projects/\(p.id)/process", json: ["op": "addStep", "kind": "task", "x": 10, "y": 10]) { res in
            XCTAssertEqual(res.status, .conflict)
        }
        try await send(server, .post, "/api/projects/\(p.id)/start", json: [:]) { res in XCTAssertEqual(res.status, .conflict) }
        // Moving a step is allowed while running.
        let step = p.steps[0].id
        try await send(server, .post, "/api/projects/\(p.id)/process", json: ["op": "moveStep", "stepID": step, "x": 5, "y": 5]) { res in XCTAssertEqual(res.status, .ok) }
    }

    func testProcessAddStepReturnsCreatedID() async throws {
        let (server, service) = try t.makeServer()
        let p = service.createProject(name: "P", brief: "b")
        let before = p.steps.count
        try await send(server, .post, "/api/projects/\(p.id)/process", json: ["op": "addStep", "kind": "task", "x": 10, "y": 10]) { res in
            XCTAssertEqual(res.status, .ok)
            XCTAssertNotNil(try Self.obj(res)["createdID"] as? String)
        }
        XCTAssertEqual(service.projects.first?.steps.count, before + 1)
        try await send(server, .post, "/api/projects/\(p.id)/process", json: ["op": "nope"]) { res in XCTAssertEqual(res.status, .badRequest) }
    }

    func testFileTraversalIs404() async throws {
        let (server, service) = try t.makeServer()
        let p = service.createProject(name: "F", brief: "b")
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("out-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("secret".utf8).write(to: outside.appendingPathComponent("s.txt"))
        try FileManager.default.createSymbolicLink(at: p.folderURL.appendingPathComponent("handoff/link"), withDestinationURL: outside)
        for path in ["../../etc/passwd", "%2e%2e/%2e%2e/etc/passwd", "handoff/link/s.txt", "handoff/../../x"] {
            try await send(server, .get, "/api/projects/\(p.id)/files/\(path)") { res in
                XCTAssertEqual(res.status, .notFound, path)
                XCTAssertFalse(String(buffer: res.body).contains("secret"))
            }
        }
    }

    func testServesBriefAndExamplePictureAndListsFiles() async throws {
        let (server, service) = try t.makeServer()
        let p = service.createProject(name: "S", brief: "the brief", pictures: [Self.png])
        try await send(server, .get, "/api/projects/\(p.id)/files/handoff/examples/example-01.png") { res in
            XCTAssertEqual(res.status, .ok)
            XCTAssertEqual(res.headers[.contentType], "image/png")
        }
        try await send(server, .get, "/api/projects/\(p.id)/files") { res in
            let list = try JSONSerialization.jsonObject(with: Data(buffer: res.body)) as! [[String: Any]]
            XCTAssertTrue(list.contains { $0["path"] as? String == "handoff/00-brief.md" })
        }
    }

    func testUnknownProjectIs404() async throws {
        let (server, _) = try t.makeServer()
        try await send(server, .patch, "/api/projects/nope", json: ["name": "x"]) { res in XCTAssertEqual(res.status, .notFound) }
        try await send(server, .get, "/api/projects/nope/files") { res in XCTAssertEqual(res.status, .notFound) }
    }

    func testImageShrinkerLimitsLongestSide() throws {
        let big = try XCTUnwrap(ImageShrinker.testImage(width: 3000, height: 1000))
        let out = try XCTUnwrap(ImageShrinker.png(from: big))
        let size = try XCTUnwrap(ImageShrinker.pixelSize(of: out))
        XCTAssertEqual(size.width, 1568); XCTAssertEqual(size.height, 523)
        XCTAssertNil(ImageShrinker.png(from: Data("not an image".utf8)))
    }
}

// MARK: Company, approvals, settings, Mac actions (Task 9)

final class RecordingMac: MacActing, @unchecked Sendable {
    let calls = Locked<[String]>([])
    func reveal(_ url: URL) async { calls.withLock { $0.append("reveal \(url.lastPathComponent)") } }
    func open(_ url: URL) async { calls.withLock { $0.append("open \(url.lastPathComponent)") } }
    func chooseFolder() async -> URL? { calls.withLock { $0.append("choose") }; return URL(fileURLWithPath: "/tmp/chosen-workspace") }
}

@MainActor
final class CompanyAPITests: XCTestCase {
    let t = ServerTests()
    let api = ProjectAPITests()

    func makeServer(mac: RecordingMac = RecordingMac()) throws -> (DamsonServer, DamsonService) {
        let (server, service) = try t.makeServer()
        server.macActions = mac
        service.company = ServiceTests.turkish
        return (server, service)
    }

    func testCommandSelectReturnsSelection() async throws {
        let (server, _) = try makeServer()
        try await api.send(server, .post, "/api/command", json: ["text": "Select Ayşe", "selection": []]) { res in
            XCTAssertEqual(res.status, .ok)
            let o = try ProjectAPITests.obj(res)
            XCTAssertEqual(o["handled"] as? Bool, true)
            XCTAssertEqual(o["selection"] as? [String], ["ayse"])
        }
    }

    func testApprovalDecisionResolves() async throws {
        let (server, service) = try makeServer()
        await service.start(loadExternal: false)
        let center = service.engine.approvals
        let waiting = Task.detached {
            await center.requestApproval(ApprovalRequest(id: "a9", taskID: "t", subtaskID: "s", tool: "shell", summary: "ls", createdAt: Date()))
        }
        while center.pendingRequests().isEmpty { await Task.yield() }
        try await api.send(server, .post, "/api/approvals/a9", json: ["decision": "approveOnce"]) { res in
            XCTAssertEqual(res.status, .noContent)
        }
        let decision = await waiting.value
        XCTAssertEqual(decision, .approveOnce)
        try await api.send(server, .post, "/api/approvals/a9", json: ["decision": "sometimes"]) { res in
            XCTAssertEqual(res.status, .badRequest)
        }
        service.shutdown()
    }

    func testSettingsRoundTrip() async throws {
        let (server, service) = try makeServer()
        var s = service.settings; s.ollamaURL = "http://ollama.test:1"
        let body = try JSONSerialization.jsonObject(with: JSON.encoder().encode(s))
        try await api.send(server, .put, "/api/settings", json: body) { res in XCTAssertEqual(res.status, .ok) }
        try await api.send(server, .get, "/api/settings") { res in
            XCTAssertEqual(try ProjectAPITests.obj(res)["ollamaURL"] as? String, "http://ollama.test:1")
        }
        XCTAssertEqual(service.settings.ollamaURL, "http://ollama.test:1")
    }

    func testPeopleEditing() async throws {
        let (server, service) = try makeServer()
        try await api.send(server, .post, "/api/people", json: ["teamID": "software", "person": ["id": "can", "name": "Can Yıldız", "role": "Tester"]]) { res in
            XCTAssertEqual(res.status, .ok)
        }
        XCTAssertTrue(service.company.allPeople.contains { $0.id == "can" })
        try await api.send(server, .delete, "/api/people/can") { res in XCTAssertEqual(res.status, .noContent) }
        XCTAssertFalse(service.company.allPeople.contains { $0.id == "can" })
    }

    func testMacOpenRejectsOutsidePath() async throws {
        let mac = RecordingMac()
        let (server, service) = try makeServer(mac: mac)
        let p = service.createProject(name: "M", brief: "b")
        try await api.send(server, .post, "/api/mac/open", json: ["projectID": p.id, "path": "../../x"]) { res in
            XCTAssertEqual(res.status, .notFound)
        }
        XCTAssertTrue(mac.calls.current.isEmpty)
        try await api.send(server, .post, "/api/mac/open", json: ["projectID": p.id, "path": "handoff/00-brief.md"]) { res in
            XCTAssertEqual(res.status, .noContent)
        }
        try await api.send(server, .post, "/api/mac/reveal", json: ["projectID": p.id]) { res in XCTAssertEqual(res.status, .noContent) }
        XCTAssertEqual(mac.calls.current, ["open 00-brief.md", "reveal \(p.folderURL.lastPathComponent)"])
    }

    func testChooseWorkspaceSavesSetting() async throws {
        let (server, service) = try makeServer()
        try await api.send(server, .post, "/api/mac/choose-workspace") { res in
            XCTAssertEqual(try ProjectAPITests.obj(res)["path"] as? String, "/tmp/chosen-workspace")
        }
        XCTAssertEqual(service.settings.workspacePath, "/tmp/chosen-workspace")
    }
}

// MARK: Port choice (Task 10)

final class PortPickerTests: XCTestCase {
    func testPortPickerAvoidsBusyPort() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, len) } }
        XCTAssertEqual(bound, 0)
        XCTAssertEqual(listen(fd, 1), 0)
        _ = withUnsafeMutablePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) } }
        let busy = Int(UInt16(bigEndian: addr.sin_port))

        let chosen = PortPicker.choose(saved: busy)
        XCTAssertNotEqual(chosen, busy)
        XCTAssertTrue(PortPicker.isFree(chosen))
        XCTAssertGreaterThan(PortPicker.choose(saved: nil), 0)
    }

    func testWebRootFindsWebUIInRepo() {
        let root = DamsonServer.defaultWebRoot()
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("index.html").path), root.path)
    }
}

// MARK: Final review fixes

@MainActor
final class ReviewFixTests: XCTestCase {
    let t = ServerTests()
    let api = ProjectAPITests()

    func testDeleteAndEnvironmentAndTidyUpWhileRunningAre409() async throws {
        let (server, service) = try t.makeServer()
        let p = service.createProject(name: "R", brief: "b")
        service.markRunningForTests(p.id)
        try await api.send(server, .delete, "/api/projects/\(p.id)") { res in XCTAssertEqual(res.status, .conflict) }
        try await api.send(server, .put, "/api/projects/\(p.id)/environments/qa", json: ["name": "qa", "target": "localDocker", "options": [:]]) { res in
            XCTAssertEqual(res.status, .conflict)
        }
        try await api.send(server, .post, "/api/projects/\(p.id)/process", json: ["op": "arrangeSteps"]) { res in XCTAssertEqual(res.status, .conflict) }
        XCTAssertNotNil(service.projects.first { $0.id == p.id })
    }

    func testAgentWrittenHTMLIsNotActiveContent() async throws {
        let (server, service) = try t.makeServer()
        let p = service.createProject(name: "H", brief: "b")
        try Data("<script>fetch('/api/settings')</script>".utf8).write(to: p.folderURL.appendingPathComponent("handoff/report.html"))
        try Data("<svg onload='x()'/>".utf8).write(to: p.folderURL.appendingPathComponent("handoff/a.svg"))
        for file in ["handoff/report.html", "handoff/a.svg", "handoff/00-brief.md"] {
            try await api.send(server, .get, "/api/projects/\(p.id)/files/\(file)") { res in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(res.headers[.contentSecurityPolicy], "sandbox", file)
                XCTAssertEqual(res.headers[HTTPField.Name("X-Content-Type-Options")!], "nosniff", file)
                let type = res.headers[.contentType] ?? ""
                XCTAssertFalse(type.contains("html") || type.contains("svg") || type.contains("xml"), "\(file): \(type)")
            }
        }
    }
}

// MARK: Plan 2, Task 1: project views and meta

@MainActor
final class ProjectViewTests: XCTestCase {
    let t = ServerTests()
    let api = ProjectAPITests()

    func testStateProjectsCarryStepInfo() async throws {
        let (server, service) = try t.makeServer()
        let made = service.createProject(name: "V", brief: "b", pictures: [ProjectAPITests.png], links: ["https://x.test"])
        try FileManager.default.createDirectory(at: made.folderURL.appendingPathComponent("handoff/examples/some-folder"), withIntermediateDirectories: true)
        try await api.send(server, .get, "/api/state") { res in
            let o = try ProjectAPITests.obj(res)
            let p = (o["projects"] as! [[String: Any]])[0]
            XCTAssertEqual(p["running"] as? Bool, false)
            XCTAssertEqual(p["examples"] as? [String], ["handoff/examples/example-01.png"])
            XCTAssertEqual(p["links"] as? [String], ["https://x.test"])
            let info = (p["stepInfo"] as! [String: [String: Any]])["requirements"]!
            XCTAssertEqual(info["title"] as? String, "Requirements")
            XCTAssertEqual(info["outputFile"] as? String, "handoff/01-analysis-and-requirements.md")
            XCTAssertEqual(info["role"] as? String, "businessAnalysis")
            XCTAssertEqual(info["canFail"] as? Bool, false)
            XCTAssertEqual((p["stepInfo"] as! [String: [String: Any]])["review"]?["canFail"] as? Bool, true)
            XCTAssertNotNil(p["steps"]); XCTAssertEqual(p["name"] as? String, "V")
            XCTAssertEqual((p["order"] as? [String])?.first, "requirements")
            XCTAssertNotNil((p["environmentSummaries"] as? [String: String])?["qa"])
            let company = o["company"] as! [String: Any]
            XCTAssertNotNil(company["teams"])
            XCTAssertNotNil(company["capabilities"] as? [String: String])
        }
    }

    func testMetaListsKindsModesTargets() async throws {
        let (server, _) = try t.makeServer()
        try await api.send(server, .get, "/api/meta") { res in
            let o = try ProjectAPITests.obj(res)
            let kinds = (o["stepKinds"] as! [[String: Any]]).map { $0["kind"] as! String }
            XCTAssertTrue(kinds.contains("task") && kinds.contains("approval"))
            XCTAssertEqual((o["modes"] as! [[String: Any]]).map { $0["id"] as! String }, ["auto", "manual", "acceptEdits", "plan", "bypass"])
            let docker = (o["deployTargets"] as! [[String: Any]]).first { $0["id"] as? String == "localDocker" }!
            XCTAssertFalse((docker["options"] as! [[String: Any]]).isEmpty)
            XCTAssertTrue((o["claudeModels"] as! [String]).contains("claude-sonnet-5-5"))
            XCTAssertFalse((o["tools"] as! [[String: Any]]).isEmpty)
        }
    }

    func testEventProjectUpdatedIsEnriched() async throws {
        let (server, service) = try t.makeServer()
        try await server.application(port: 0).test(.live) { client in
            let socket = t.browserSocket(port: client.port!)
            _ = try await socket.receive()
            await MainActor.run { _ = service.createProject(name: "E", brief: "b") }
            let m = try await socket.receive()
            guard case .string(let text) = m, let o = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                  let payload = o["payload"] as? [String: Any] else { return XCTFail() }
            XCTAssertEqual(o["type"] as? String, "project.updated")
            XCTAssertNotNil(payload["stepInfo"])
            socket.cancel(with: .goingAway, reason: nil)
        }
    }
}

// MARK: Backlog and sprints API

extension ProjectAPITests {
    func testEditingSprintTaskIs409() async throws {
        let (server, service) = try t.makeServer()
        let p = service.createProject(name: "Sprint", brief: "b")
        service.update(p.id) { q in q.addTask(title: "A", details: ""); q.addTask(title: "B", details: ""); q.plannedSprints = 2; q.startSprint() }
        service.markRunningForTests(p.id)
        try await send(server, .patch, "/api/projects/\(p.id)/tasks/T-001", json: ["title": "X"]) { res in XCTAssertEqual(res.status, .conflict) }
        try await send(server, .delete, "/api/projects/\(p.id)/tasks/T-001") { res in XCTAssertEqual(res.status, .conflict) }
        try await send(server, .post, "/api/projects/\(p.id)/tasks/T-001/move", json: ["index": 0]) { res in XCTAssertEqual(res.status, .conflict) }
        try await send(server, .post, "/api/projects/\(p.id)/tasks", json: ["title": "New", "description": "d"]) { res in
            XCTAssertEqual(res.status, .created)
            let board = try Self.obj(res)["board"] as? [String: [String]]
            XCTAssertEqual(board?["backlog"], ["T-002", "T-003"])
        }
        try await send(server, .patch, "/api/projects/\(p.id)/tasks/T-002", json: ["title": "B2", "description": "x"]) { res in XCTAssertEqual(res.status, .ok) }
        try await send(server, .post, "/api/projects/\(p.id)/tasks/T-003/move", json: ["index": 0]) { res in XCTAssertEqual(res.status, .ok) }
        try await send(server, .delete, "/api/projects/\(p.id)/tasks/T-002") { res in XCTAssertEqual(res.status, .ok) }
        try await send(server, .post, "/api/projects/\(p.id)/tasks", json: ["title": "  "]) { res in XCTAssertEqual(res.status, .badRequest) }
        try await send(server, .patch, "/api/projects/\(p.id)", json: ["plannedSprints": 99]) { res in XCTAssertEqual(res.status, .ok) }
        let q = try XCTUnwrap(service.projects.first { $0.id == p.id })
        XCTAssertEqual(q.backlog.map(\.title), ["New"])
        XCTAssertEqual(q.task("T-002")?.state, .dropped)
        XCTAssertEqual(q.plannedSprints, 50)
    }

    func testViewHasBoardAndSprint() throws {
        let (_, service) = try t.makeServer()
        let p = service.createProject(name: "View", brief: "b")
        service.update(p.id) { q in q.addTask(title: "A", details: ""); q.startSprint() }
        let data = try JSONEncoder().encode(service.view(id: p.id))
        let obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let board = obj["board"] as? [String: [String]]
        XCTAssertEqual(Set(board?.keys ?? [:].keys), ["backlog", "todo", "inProgress", "testing", "done"])
        XCTAssertEqual(board?["todo"], ["T-001"])
        XCTAssertEqual(obj["sprint"] as? Int, 1)
        XCTAssertEqual(obj["activeSteps"] as? [String], [])
        XCTAssertEqual(obj["plannedSprints"] as? Int, 3)
        XCTAssertEqual(obj["nextSprintSize"] as? Int, 0)
    }

    func testPauseAndResumeRoutes() async throws {
        let (server, service) = try t.makeServer()
        let p = service.createProject(name: "Pause", brief: "b")
        service.update(p.id) { $0.team = .running }
        try await send(server, .post, "/api/projects/\(p.id)/pause") { res in XCTAssertEqual(res.status, .ok) }
        XCTAssertEqual(service.projects.first { $0.id == p.id }?.team, .paused)
        service.markRunningForTests(p.id)
        try await send(server, .post, "/api/projects/\(p.id)/resume") { res in XCTAssertEqual(res.status, .conflict) }
    }
}
