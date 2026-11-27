import Foundation
import Hummingbird
import HummingbirdWebSocket
import Logging
import HTTPTypes
import DamsonSupport
import DamsonService

/// Request context for every route: WebSocket-capable, and large bodies allowed (pictures as base64).
public struct DamsonContext: RequestContext, WebSocketRequestContext {
    public var coreContext: CoreRequestContextStorage
    public let webSocket: WebSocketHandlerReference<Self>

    public init(source: Source) {
        self.coreContext = .init(source: source)
        self.webSocket = .init()
    }

    public var maxUploadSize: Int { 64 * 1024 * 1024 }
}

/// The browser UI's server: REST under /api, live events on the /api/events WebSocket, the web app's files for everything else.
/// Listens on 127.0.0.1 only. Every request passes `AccessGuard`.
public final class DamsonServer: @unchecked Sendable {
    public let service: DamsonService
    let webRoot: URL
    let guardBox: Locked<AccessGuard>
    private let running = Locked<Task<Void, Never>?>(nil)
    private let macBox: Locked<any MacActing>
    /// Finder, open-with-app and the folder chooser (a recording fake in tests).
    public var macActions: any MacActing {
        get { macBox.current }
        set { macBox.withLock { $0 = newValue } }
    }
    /// HTTP/1 servers move Host into `authority`; a raw Host field, when present, is read first.
    static let hostField = HTTPField.Name("Host")!

    public init(service: DamsonService, port: Int, token: String, webRoot: URL, macActions: any MacActing = MacActions()) {
        self.service = service
        self.macBox = Locked(macActions)
        self.webRoot = webRoot
        self.guardBox = Locked(AccessGuard(port: port, token: token))
    }

    /// The web UI's files: `Damson.app/Contents/Resources/web` in the app, `Resources/web` in the repo (swift run, tests).
    /// Until Plan 2 builds the real UI this is a placeholder page.
    public static func defaultWebRoot() -> URL {
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("web"),
           FileManager.default.fileExists(atPath: bundled.appendingPathComponent("index.html").path) { return bundled }
        // Sources/DamsonServer/DamsonServer.swift -> repo root: the built web UI if there is one, else the placeholder.
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let built = repo.appendingPathComponent("web/dist")
        if FileManager.default.fileExists(atPath: built.appendingPathComponent("index.html").path) { return built }
        return repo.appendingPathComponent("Resources/web")
    }

    public var accessGuard: AccessGuard { guardBox.current }
    public var port: Int { guardBox.current.port }

    /// The link that signs a browser in: the page stores the token (localStorage is per port) and removes it from the address.
    public var url: URL { URL(string: "http://127.0.0.1:\(port)/?t=\(accessGuard.token)")! }

    /// Replaces the session token (open tabs must sign in again).
    public func setToken(_ token: String) {
        guardBox.withLock { $0 = AccessGuard(port: $0.port, token: token) }
    }

    /// The Hummingbird application. `port` overrides the configured one (0 = any free port, used by tests).
    public func application(port: Int? = nil) -> some ApplicationProtocol {
        let router = Router(context: DamsonContext.self)
        router.add(middleware: GuardMiddleware(server: self))
        addStateRoutes(to: router)
        addProjectRoutes(to: router)
        addCompanyRoutes(to: router)
        addStaticRoutes(to: router)
        let bindPort = port ?? self.port
        return Application(
            router: router,
            server: .http1WebSocketUpgrade(webSocketRouter: router),
            configuration: .init(address: .hostname("127.0.0.1", port: bindPort), serverName: "Damson"),
            onServerRunning: { [weak self] channel in
                guard let self, let actual = channel.localAddress?.port, actual != self.port else { return }
                self.guardBox.withLock { $0 = AccessGuard(port: actual, token: $0.token) }
            },
            logger: Logger(label: "damson.server")
        )
    }

    /// Runs the server in the background until `stop()`. `onError` gets a startup or runtime failure.
    public func start(onError: @escaping @Sendable (Error) -> Void = { _ in }) {
        let app = application()
        let task = Task {
            do { try await app.runService(gracefulShutdownSignals: []) } catch { onError(error) }
        }
        running.withLock { $0?.cancel(); $0 = task }
    }

    public func stop() {
        running.withLock { $0?.cancel(); $0 = nil }
    }
}

/// Rejects requests that are not from the Damson UI. Every request needs our Host (and Origin, when sent);
/// /api also needs the session token. The UI's own files are not secret, so pages load without it
/// (the sign-in link `/?t=<token>` is read by the page, which keeps the token in localStorage).
struct GuardMiddleware: RouterMiddleware {
    typealias Context = DamsonContext
    let server: DamsonServer

    static let protocolField = HTTPField.Name("Sec-WebSocket-Protocol")!
    static let referrerField = HTTPField.Name("Referrer-Policy")!

    /// The token a request presents: `Authorization: Bearer <t>`, or the WebSocket subprotocol `auth.<t>`.
    static func presentedToken(_ request: Request) -> String? {
        if let auth = request.headers[.authorization], auth.hasPrefix("Bearer ") { return String(auth.dropFirst(7)) }
        if let protocols = request.headers[protocolField] {
            for p in protocols.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) where p.hasPrefix("auth.") {
                return String(p.dropFirst(5))
            }
        }
        return nil
    }

    func handle(_ request: Request, context: Context, next: (Request, Context) async throws -> Response) async throws -> Response {
        let g = server.accessGuard
        let host = request.headers[DamsonServer.hostField] ?? request.head.authority
        let origin = request.headers[.origin]
        guard request.uri.path.hasPrefix("/api") else {
            if let reason = g.hostAndOriginOK(host: host, origin: origin) { return Self.refuse(reason, .forbidden, api: false) }
            var response = try await next(request, context)
            response.headers[Self.referrerField] = "no-referrer"
            return response
        }
        switch g.check(host: host, origin: origin, token: Self.presentedToken(request)) {
        case .allow:
            return try await next(request, context)
        case .forbidden(let reason):
            return Self.refuse(reason, .forbidden, api: true)
        case .unauthorized:
            return Self.refuse("Open Damson from the menu bar to sign in.", .unauthorized, api: true)
        }
    }

    static func refuse(_ message: String, _ status: HTTPResponse.Status, api: Bool) -> Response {
        if api { return JSON.error(message, status: status) }
        return Response(status: status, headers: [.contentType: "text/plain; charset=utf-8"],
                        body: .init(byteBuffer: ByteBuffer(string: message)))
    }
}
