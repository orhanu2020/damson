import Foundation
import CoreGraphics
import Hummingbird
import HTTPTypes
import DamsonCore
import DamsonService

// MARK: Bodies

struct NewProjectBody: Decodable {
    var name: String
    var brief: String
    var links: [String]?
    /// Base64 image data; each is shrunk to PNG (1568 px longest side).
    var pictures: [Data]?
}

struct ProjectPatchBody: Decodable {
    var name: String?
    var brief: String?
    var mode: ProjectMode?
    var plannedSprints: Int?
}

struct TaskBody: Decodable { var title: String?; var description: String? }
struct MoveBody: Decodable { var index: Int }

struct StartBody: Decodable { var from: String?; var all: Bool? }
struct GateBody: Decodable { var note: String?; var anyway: Bool? }
struct PicturesBody: Decodable { var pictures: [Data] }
struct LinksBody: Decodable { var links: [String] }

/// One process edit. `op` names a DamsonService method; the other fields are its arguments.
struct ProcessOpBody: Decodable {
    var op: String
    var stepID: String?
    var kind: StepKind?
    var x: Double?
    var y: Double?
    var edgeID: String?
    var from: String?
    var to: String?
    var condition: EdgeCondition?
    /// setEdge: true removes the connection.
    var remove: Bool?
    var fromSide: FlowSide?
    var toSide: FlowSide?
    var docID: String?
    var path: String?
    var note: String?
    var file: String?
    var input: FlowInput?
    var personID: String?
    var label: String?
    var noteID: String?
    // Step fields the step settings change (editStep).
    var name: String?
    var about: String?
    var env: String?
    var extra: String?
    var outputName: String?
    var customRole: TeamRole?
    // Note fields (editNote).
    var text: String?
    var color: FlowNote.Color?
    var width: Double?
    var height: Double?
}

struct ProcessResult: Encodable {
    var project: ProjectView
    var createdID: String?
    var ok: Bool
}

struct FileEntry: Encodable {
    var path: String
    var size: Int
    var modified: Date
}

extension DamsonServer {
    /// Edits the SwiftUI app allows while a project runs: positions and notes.
    static let layoutOps: Set<String> = ["moveStep", "moveDocument", "setEdgeLabel", "addNote", "editNote", "removeNote"]
    static let runningMessage = "The project is running. Stop it first."

    func addProjectRoutes(to router: Router<DamsonContext>) {
        let service = self.service
        let api = router.group("/api/projects")

        @Sendable func find(_ context: DamsonContext) async throws -> Project {
            let id = try context.parameters.require("id")
            guard let p = await MainActor.run(body: { service.projects.first { $0.id == id } }) else {
                throw HTTPError(.notFound, message: "No such project.")
            }
            return p
        }
        @Sendable func current(_ id: String) async -> ProjectView? { await MainActor.run { service.view(id: id) } }
        @Sendable func running(_ id: String) async -> Bool { await MainActor.run { service.isRunning(id) } }

        api.post { request, context in
            let body = try await request.decode(as: NewProjectBody.self, context: context)
            let name = body.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let brief = body.brief.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !brief.isEmpty else { return JSON.error("A project needs a name and requirements.", status: .badRequest) }
            let pictures = (body.pictures ?? []).compactMap(ImageShrinker.png(from:))
            let links = (body.links ?? []).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let p = await MainActor.run { service.createProject(name: name, brief: brief, pictures: pictures, links: links) }
            return try JSON.response(await MainActor.run { service.view(p) }, status: .created)
        }

        api.patch(":id") { request, context in
            let p = try await find(context)
            let body = try await request.decode(as: ProjectPatchBody.self, context: context)
            if body.brief != nil, await running(p.id) { return JSON.error(Self.runningMessage, status: .conflict) }
            await MainActor.run {
                if let name = body.name { service.renameProject(p.id, to: name) }
                if let brief = body.brief { service.setBrief(p.id, brief.trimmingCharacters(in: .whitespacesAndNewlines)) }
                if let mode = body.mode { service.setMode(p.id, mode) }
                if let n = body.plannedSprints { service.setPlannedSprints(p.id, n) }
            }
            return try JSON.response(await current(p.id))
        }

        api.delete(":id") { _, context in
            let p = try await find(context)
            if await running(p.id) { return JSON.error(Self.runningMessage, status: .conflict) }
            await MainActor.run { service.deleteProject(p.id) }
            return Response(status: .noContent)
        }

        api.post(":id/start") { request, context in
            let p = try await find(context)
            if await running(p.id) { return JSON.error("The project is already running.", status: .conflict) }
            let body = (try? await request.decode(as: StartBody.self, context: context)) ?? StartBody()
            await MainActor.run { service.startProject(p.id, from: body.from, all: body.all ?? false) }
            return try JSON.response(await current(p.id))
        }

        api.post(":id/stop") { _, context in
            let p = try await find(context)
            await MainActor.run { service.cancelProject(p.id) }
            return try JSON.response(await current(p.id))
        }

        api.post(":id/pause") { _, context in
            let p = try await find(context)
            await MainActor.run { service.pauseProject(p.id) }
            return try JSON.response(await current(p.id))
        }

        api.post(":id/resume") { _, context in
            let p = try await find(context)
            if await running(p.id) { return JSON.error("The project is already running.", status: .conflict) }
            await MainActor.run { service.resumeProject(p.id) }
            return try JSON.response(await current(p.id))
        }

        // The backlog: allowed while the team runs. Only tasks still in the backlog can be changed.
        let notInBacklog = "Only tasks in the backlog can be changed."
        api.post(":id/tasks") { request, context in
            let p = try await find(context)
            let body = try await request.decode(as: TaskBody.self, context: context)
            let made = await MainActor.run { service.addTask(p.id, title: body.title ?? "", details: body.description ?? "") }
            guard made != nil else { return JSON.error("A task needs a title.", status: .badRequest) }
            return try JSON.response(await current(p.id), status: .created)
        }
        api.patch(":id/tasks/:task") { request, context in
            let p = try await find(context)
            let task = try context.parameters.require("task")
            let body = try await request.decode(as: TaskBody.self, context: context)
            let ok = await MainActor.run { service.editTask(p.id, task, title: body.title, details: body.description) }
            guard ok else { return JSON.error(notInBacklog, status: .conflict) }
            return try JSON.response(await current(p.id))
        }
        api.post(":id/tasks/:task/move") { request, context in
            let p = try await find(context)
            let task = try context.parameters.require("task")
            let body = try await request.decode(as: MoveBody.self, context: context)
            let ok = await MainActor.run { service.moveTask(p.id, task, to: body.index) }
            guard ok else { return JSON.error(notInBacklog, status: .conflict) }
            return try JSON.response(await current(p.id))
        }
        api.delete(":id/tasks/:task") { _, context in
            let p = try await find(context)
            let task = try context.parameters.require("task")
            let ok = await MainActor.run { service.deleteTask(p.id, task) }
            guard ok else { return JSON.error(notInBacklog, status: .conflict) }
            return try JSON.response(await current(p.id))
        }

        api.post(":id/gates/:step/approve") { request, context in
            let p = try await find(context)
            let step = try context.parameters.require("step")
            let body = (try? await request.decode(as: GateBody.self, context: context)) ?? GateBody()
            await MainActor.run { service.approveGate(p.id, step, note: body.note ?? "", anyway: body.anyway ?? false) }
            return try JSON.response(await current(p.id))
        }
        api.post(":id/gates/:step/reject") { request, context in
            let p = try await find(context)
            let step = try context.parameters.require("step")
            let body = (try? await request.decode(as: GateBody.self, context: context)) ?? GateBody()
            await MainActor.run { service.rejectGate(p.id, step, note: body.note ?? "") }
            return try JSON.response(await current(p.id))
        }
        api.post(":id/gates/:step/reopen") { _, context in
            let p = try await find(context)
            let step = try context.parameters.require("step")
            await MainActor.run { service.reopenGate(p.id, step) }
            return try JSON.response(await current(p.id))
        }

        api.put(":id/environments/:name") { request, context in
            let p = try await find(context)
            if await running(p.id) { return JSON.error(Self.runningMessage, status: .conflict) }
            var env = try await request.decode(as: EnvSettings.self, context: context)
            env.name = try context.parameters.require("name")
            await MainActor.run { service.updateEnvironment(p.id, env) }
            return try JSON.response(await current(p.id))
        }

        api.post(":id/process") { request, context in
            let p = try await find(context)
            let body = try await request.decode(as: ProcessOpBody.self, context: context)
            if !Self.layoutOps.contains(body.op), await running(p.id) { return JSON.error(Self.runningMessage, status: .conflict) }
            let outcome: (created: String?, ok: Bool)? = await MainActor.run { Self.apply(body, to: p.id, service: service) }
            guard let outcome else { return JSON.error("Unknown or incomplete process edit '\(body.op)'.", status: .badRequest) }
            return try JSON.response(ProcessResult(project: await MainActor.run { service.view(id: p.id) ?? service.view(p) }, createdID: outcome.created, ok: outcome.ok))
        }

        api.post(":id/examples") { request, context in
            let p = try await find(context)
            if await running(p.id) { return JSON.error(Self.runningMessage, status: .conflict) }
            let body = try await request.decode(as: PicturesBody.self, context: context)
            let pictures = body.pictures.compactMap(ImageShrinker.png(from:))
            await MainActor.run { service.addExamplePictures(p.id, pictures) }
            return try JSON.response(await current(p.id))
        }
        api.delete(":id/examples/:file") { _, context in
            let p = try await find(context)
            if await running(p.id) { return JSON.error(Self.runningMessage, status: .conflict) }
            let file = try context.parameters.require("file")
            await MainActor.run { service.removeExample(p.id, file: "\(ProjectFlow.examplesFolder)/\(file)") }
            return try JSON.response(await current(p.id))
        }
        api.put(":id/links") { request, context in
            let p = try await find(context)
            if await running(p.id) { return JSON.error(Self.runningMessage, status: .conflict) }
            let body = try await request.decode(as: LinksBody.self, context: context)
            let links = body.links.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            await MainActor.run { service.setExampleLinks(p.id, links) }
            return try JSON.response(await current(p.id))
        }

        api.get(":id/files") { _, context in
            let p = try await find(context)
            return try JSON.response(Self.listFiles(in: p.folderURL))
        }
        api.get(":id/files/**") { _, context in
            let p = try await find(context)
            let relative = context.parameters.getCatchAll().joined(separator: "/")
            guard let url = PathGuard.resolve(relative, inside: p.folderURL) else { return JSON.error("Not found.", status: .notFound) }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue,
                  let data = try? Data(contentsOf: url) else { return JSON.error("Not found.", status: .notFound) }
            return Response(status: .ok, headers: Self.projectFileHeaders(for: url),
                            body: .init(byteBuffer: ByteBuffer(bytes: data)))
        }
    }

    /// Agents write project files, so they are never active content on Damson's origin: no scripts run (CSP sandbox),
    /// no type sniffing, and HTML, SVG and XML are sent as plain text.
    static func projectFileHeaders(for url: URL) -> HTTPFields {
        let ext = url.pathExtension.lowercased()
        let active: Set<String> = ["html", "htm", "xhtml", "svg", "svgz", "xml", "xsl", "xslt", "js", "mjs", "css"]
        let type: String
        if active.contains(ext) { type = "text/plain; charset=utf-8" }
        else if let media = MediaType.getMediaType(forExtension: ext), !media.description.contains("html"), !media.description.contains("xml") { type = media.description }
        else { type = "application/octet-stream" }
        return [.contentType: type, .cacheControl: "no-cache", .contentSecurityPolicy: "sandbox",
                HTTPField.Name("X-Content-Type-Options")!: "nosniff"]
    }

    /// The documents a project shows: everything under handoff/, reports/, deploy/ and environments/.
    static func listFiles(in folder: URL) -> [FileEntry] {
        var out: [FileEntry] = []
        let fm = FileManager.default
        for sub in ["handoff", "reports", "deploy", "environments"] {
            let dir = folder.appendingPathComponent(sub).resolvingSymlinksInPath()
            guard let e = fm.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey],
                                        options: [.skipsHiddenFiles]) else { continue }
            for case let url as URL in e {
                let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey])
                guard v?.isRegularFile == true, v?.isSymbolicLink != true else { continue }
                let full = url.resolvingSymlinksInPath().path
                guard full.hasPrefix(dir.path + "/") else { continue }
                let rel = sub + "/" + full.dropFirst(dir.path.count + 1)
                out.append(FileEntry(path: rel, size: v?.fileSize ?? 0, modified: v?.contentModificationDate ?? Date()))
            }
        }
        return out.sorted { $0.path < $1.path }
    }

    /// Runs one process edit. Nil when the op is unknown or misses an argument.
    @MainActor
    static func apply(_ b: ProcessOpBody, to id: String, service s: DamsonService) -> (created: String?, ok: Bool)? {
        let point = CGPoint(x: b.x ?? 0, y: b.y ?? 0)
        switch b.op {
        case "addStep":
            guard let kind = b.kind else { return nil }
            let new = s.addStep(id, kind: kind, at: point); return (new, new != nil)
        case "moveStep":
            guard let step = b.stepID else { return nil }
            s.moveStep(id, step, to: point); return (nil, true)
        case "removeStep":
            guard let step = b.stepID else { return nil }
            s.removeStep(id, step); return (nil, true)
        case "editStep":
            guard let step = b.stepID else { return nil }
            s.editStep(id, step) { st in
                if let v = b.name { st.name = v }
                if let v = b.about { st.about = v }
                if let v = b.env { st.env = v.isEmpty ? nil : v }
                if let v = b.extra { st.extra = v }
                if let v = b.outputName { st.outputName = v }
                if let v = b.customRole { st.customRole = v }
                if let v = b.note { st.note = v }
            }
            return (nil, true)
        case "connect":
            guard let from = b.from, let to = b.to else { return nil }
            let ok = s.connect(id, from: from, to: to, condition: b.condition ?? .always, fromSide: b.fromSide, toSide: b.toSide)
            return (nil, ok)
        case "reconnect":
            guard let edge = b.edgeID else { return nil }
            let new = s.reconnect(id, edge, from: b.from, to: b.to, fromSide: b.fromSide, toSide: b.toSide); return (new, new != nil)
        case "setEdge":
            guard let edge = b.edgeID else { return nil }
            if b.remove == true { s.setEdge(id, edge, condition: nil) }
            else { guard let c = b.condition else { return nil }; s.setEdge(id, edge, condition: c) }
            return (nil, true)
        case "setEdgeLabel":
            guard let edge = b.edgeID else { return nil }
            s.setEdgeLabel(id, edge, b.label ?? ""); return (nil, true)
        case "insertStep":
            guard let kind = b.kind, let edge = b.edgeID else { return nil }
            let new = s.insertStep(id, kind: kind, on: edge); return (new, new != nil)
        case "duplicateStep":
            guard let step = b.stepID else { return nil }
            let new = s.duplicateStep(id, step); return (new, new != nil)
        case "addOutput":
            guard let step = b.stepID else { return nil }
            let new = s.addOutput(id, step); return (new, new != nil)
        case "renameOutput":
            guard let step = b.stepID, let doc = b.docID, let path = b.path else { return nil }
            s.renameOutput(id, step, doc, to: path); return (nil, true)
        case "editOutput":
            guard let step = b.stepID, let doc = b.docID else { return nil }
            s.editOutput(id, step, doc) { o in if let n = b.note { o.note = n } }; return (nil, true)
        case "removeOutput":
            guard let step = b.stepID, let doc = b.docID else { return nil }
            s.removeOutput(id, step, doc); return (nil, true)
        case "moveDocument":
            guard let step = b.stepID, let doc = b.docID else { return nil }
            s.moveDocument(id, step, doc, to: point); return (nil, true)
        case "addInput":
            guard let step = b.stepID, let from = b.from, let file = b.file else { return nil }
            return (nil, s.addInput(id, to: step, from: from, file: file))
        case "removeInput":
            guard let step = b.stepID, let input = b.input else { return nil }
            s.removeInput(id, from: step, input); return (nil, true)
        case "addStepAgent":
            guard let step = b.stepID, let person = b.personID else { return nil }
            s.addStepAgent(id, step, person); return (nil, true)
        case "removeStepAgent":
            guard let step = b.stepID, let person = b.personID else { return nil }
            s.removeStepAgent(id, step, person); return (nil, true)
        case "arrangeSteps":
            s.arrangeSteps(id); return (nil, true)
        case "addNote":
            return (s.addNote(id, at: point), true)
        case "editNote":
            guard let note = b.noteID else { return nil }
            s.editNote(id, note) { n in
                if let v = b.text { n.text = v }
                if let v = b.color { n.color = v }
                if let v = b.width { n.width = v }
                if let v = b.height { n.height = v }
                if let x = b.x { n.x = x }
                if let y = b.y { n.y = y }
            }
            return (nil, true)
        case "removeNote":
            guard let note = b.noteID else { return nil }
            s.removeNote(id, note); return (nil, true)
        case "resetProcess":
            s.resetProcess(id); return (nil, true)
        default:
            return nil
        }
    }
}
