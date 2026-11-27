import Foundation
import Hummingbird
import HummingbirdWebSocket
import DamsonService

extension DamsonServer {
    func addStateRoutes(to router: Router<DamsonContext>) {
        let service = self.service
        router.get("/api/meta") { _, _ in try JSON.response(await MainActor.run { service.metaDTO() }) }

        router.get("/api/state") { _, _ in
            let state = await MainActor.run { service.stateDTO() }
            return try JSON.response(state)
        }

        // Server → browser only. Commands go over REST.
        // The handler ends when the tab closes the socket (or the server shuts down); the subscription ends with it.
        // The browser asks for subprotocols ["damson", "auth.<token>"]; the server answers "damson".
        // A socket ends when the session token changes (Reset browser access).
        let server = self
        router.ws("/api/events", shouldUpgrade: { _, _ in
            .upgrade([GuardMiddleware.protocolField: "damson"])
        }) { inbound, outbound, _ in
            let token = server.accessGuard.token
            let stream = await MainActor.run { service.subscribe() }
            try await outbound.write(.text(#"{"type":"hello","payload":{"version":1}}"#))
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    let encoder = JSON.encoder()
                    for await event in stream {
                        let data: Data?
                        if case .projectUpdated(let p) = event {
                            // Projects go out as views (titles, files, crew, running) like everywhere else in the API.
                            let view = await MainActor.run { service.view(p) }
                            data = try? encoder.encode(ProjectEvent(payload: view))
                        } else if case .companyUpdated = event {
                            let view = await MainActor.run { service.companyView() }
                            data = try? encoder.encode(CompanyEvent(payload: view))
                        } else {
                            data = try? encoder.encode(event)
                        }
                        guard let data, let text = String(data: data, encoding: .utf8) else { continue }
                        try await outbound.write(.text(text))
                    }
                }
                group.addTask {
                    // The browser sends nothing; this only waits for the close.
                    for try await _ in inbound {}
                }
                group.addTask {
                    while !Task.isCancelled, server.accessGuard.token == token {
                        try await Task.sleep(nanoseconds: 300_000_000)
                    }
                }
                _ = try await group.next()
                group.cancelAll()
            }
        }
    }

    func addStaticRoutes(to router: Router<DamsonContext>) {
        let root = webRoot
        let serve: @Sendable (Request, DamsonContext) async throws -> Response = { request, _ in
            let path = request.uri.path
            if path.hasPrefix("/api") { return JSON.error("Not found.", status: .notFound) }
            let relative = String(path.drop(while: { $0 == "/" }))
            var file = relative.isEmpty ? nil : PathGuard.resolve(relative, inside: root)
            var isDir: ObjCBool = false
            if let f = file, !FileManager.default.fileExists(atPath: f.path, isDirectory: &isDir) || isDir.boolValue { file = nil }
            let target = file ?? root.appendingPathComponent("index.html")
            guard let data = try? Data(contentsOf: target) else { return Response(status: .notFound) }
            let type = MediaType.getMediaType(forExtension: target.pathExtension)?.description ?? "application/octet-stream"
            return Response(status: .ok, headers: [.contentType: type, .cacheControl: "no-cache"],
                            body: .init(byteBuffer: ByteBuffer(bytes: data)))
        }
        router.get("/", use: serve)
        router.get("**", use: serve)
    }
}

struct ProjectEvent: Encodable {
    var type = "project.updated"
    var payload: ProjectView
}

struct CompanyEvent: Encodable {
    var type = "company.updated"
    var payload: CompanyView
}
