import XCTest
@testable import DamsonCore
@testable import DamsonService
@testable import DamsonStore
@testable import DamsonTools

/// A service over temporary files, with the workspace in a temp folder.
@MainActor
func makeService(teamAgent: TeamAgent = LangGraphTeamAgent()) throws -> (DamsonService, URL) {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("damson-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    var settings = DamsonSettings()
    settings.workspacePath = dir.appendingPathComponent("work").path
    let engine = DamsonEngine(store: try DamsonStore.inMemory(), settings: settings)
    let service = DamsonService(engine: engine, settings: settings,
                                projectsFile: dir.appendingPathComponent("projects.json"),
                                companyFile: dir.appendingPathComponent("company.json"), teamAgent: teamAgent,
                                saveSettings: { _ in })
    return (service, dir)
}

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

    @MainActor
    func testCreateProjectWritesBriefExamplesAndLinksAndPublishes() async throws {
        let (service, _) = try makeService()
        let stream = service.subscribe()
        let p = service.createProject(name: "Goal App", brief: "Track goals", pictures: [Data([1]), Data([2])], links: ["https://a.test"])
        let f = p.folderURL
        XCTAssertEqual(try String(contentsOf: f.appendingPathComponent("handoff/00-brief.md"), encoding: .utf8), "Track goals")
        XCTAssertEqual(try Data(contentsOf: f.appendingPathComponent("handoff/examples/example-01.png")), Data([1]))
        XCTAssertEqual(try Data(contentsOf: f.appendingPathComponent("handoff/examples/example-02.png")), Data([2]))
        XCTAssertEqual(try String(contentsOf: f.appendingPathComponent("handoff/examples/links.md"), encoding: .utf8), "https://a.test")
        var it = stream.makeAsyncIterator()
        guard case .projectUpdated(let got)? = await it.next() else { return XCTFail("no event") }
        XCTAssertEqual(got.id, p.id)
    }

    @MainActor
    func testRenameKeepsFolder() throws {
        let (service, _) = try makeService()
        let p = service.createProject(name: "Old", brief: "b")
        service.renameProject(p.id, to: "  New name ")
        XCTAssertEqual(service.projects.first?.name, "New name")
        XCTAssertEqual(service.projects.first?.folder, p.folder)
        service.renameProject(p.id, to: "   ")
        XCTAssertEqual(service.projects.first?.name, "New name")
    }

    @MainActor
    func testRemoveExampleRefusesPathsOutsideExamples() throws {
        let (service, _) = try makeService()
        let p = service.createProject(name: "X", brief: "brief")
        service.removeExample(p.id, file: "handoff/00-brief.md")
        service.removeExample(p.id, file: "handoff/examples/../00-brief.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: p.folderURL.appendingPathComponent("handoff/00-brief.md").path))
    }

    // MARK: Commands (Task 4)

    static let turkish = Company(name: "Test Co", teams: [
        Team(id: "software", name: "Software", members: [
            Person(id: "ayse", name: "Ayşe Kaya", role: "Team Lead"),
            Person(id: "mehmet", name: "Mehmet Demir", role: "Backend Developer"),
        ]),
    ])

    @MainActor
    func testSelectCommandReturnsSelectionWithoutSending() async throws {
        let (service, _) = try makeService(teamAgent: StubTeamAgent(delayNanoseconds: 0))
        service.company = Self.turkish
        let result = await service.runCommand("Select Ayşe", images: [], selection: [])
        XCTAssertEqual(result, CommandResult(handled: true, selection: ["ayse"]))
        XCTAssertNil(service.personChats["ayse"])
    }

    @MainActor
    func testUnaddressedCommandWithNoSelectionIsNotHandled() async throws {
        let (service, _) = try makeService(teamAgent: StubTeamAgent(delayNanoseconds: 0))
        service.company = Self.turkish
        let result = await service.runCommand("hello", images: [], selection: [])
        XCTAssertFalse(result.handled)
    }

    @MainActor
    func testApprovalByWordsWinsOverChat() async throws {
        let (service, _) = try makeService(teamAgent: StubTeamAgent(delayNanoseconds: 0))
        service.company = Self.turkish
        let center = service.engine.approvals
        let waiting = Task.detached {
            await center.requestApproval(ApprovalRequest(id: "a1", taskID: "t", subtaskID: "s", tool: "shell", summary: "rm x", createdAt: Date()))
        }
        while center.pendingRequests().isEmpty { await Task.yield() }
        let result = await service.runCommand("approve", images: [], selection: ["ayse"])
        XCTAssertTrue(result.handled)
        XCTAssertNil(service.personChats["ayse"])
        let decision = await waiting.value
        XCTAssertNotEqual(decision, .deny)
    }

    // MARK: Settings (Task 5)

    func testSettingsWithoutWebPortDecode() throws {
        let old = #"{"workspacePath":"~/Work","trustLevel":"ask"}"#
        let s = try JSONDecoder().decode(DamsonSettings.self, from: Data(old.utf8))
        XCTAssertNil(s.webPort)
        XCTAssertEqual(s.workspacePath, "~/Work")
        var withPort = s; withPort.webPort = 5173
        let back = try JSONDecoder().decode(DamsonSettings.self, from: JSONEncoder().encode(withPort))
        XCTAssertEqual(back.webPort, 5173)
    }

    @MainActor
    func testUpdateSettingsReachesEngineAndPublishes() async throws {
        let (service, _) = try makeService()
        let stream = service.subscribe()
        var s = service.settings; s.ollamaURL = "http://x.test:1"
        service.updateSettings(s)
        XCTAssertEqual(service.engine.settings.ollamaURL, "http://x.test:1")
        var it = stream.makeAsyncIterator()
        guard case .settingsUpdated(let got)? = await it.next() else { return XCTFail("no event") }
        XCTAssertEqual(got.ollamaURL, "http://x.test:1")
    }

    @MainActor
    func testApprovalsFollowTheEngine() async throws {
        let (service, _) = try makeService()
        await service.start(loadExternal: false)
        let center = service.engine.approvals
        let waiting = Task.detached {
            await center.requestApproval(ApprovalRequest(id: "a2", taskID: "t", subtaskID: "s", tool: "shell", summary: "ls", createdAt: Date()))
        }
        for _ in 0..<200 where service.approvals.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertEqual(service.approvals.map { $0.id }, ["a2"])
        service.resolveApproval(id: "a2", .deny)
        _ = await waiting.value
        for _ in 0..<200 where !service.approvals.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(service.approvals.isEmpty)
        service.shutdown()
    }
}
