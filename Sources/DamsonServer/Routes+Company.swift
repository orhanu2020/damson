import Foundation
import Hummingbird
import DamsonTools
import DamsonCore
import DamsonService

struct CommandBody: Decodable {
    var text: String
    var selection: [String]?
    var pictures: [Data]?
}
struct ChatBody: Decodable { var text: String; var pictures: [Data]? }
struct TeamBody: Decodable { var name: String }
struct PersonBody: Decodable { var person: Person; var teamID: String }
struct DecisionBody: Decodable { var decision: String }
struct MacPathBody: Decodable { var projectID: String; var path: String? }
struct ChosenFolder: Encodable { var path: String? }

extension DamsonServer {
    func addCompanyRoutes(to router: Router<DamsonContext>) {
        let service = self.service
        let server = self

        // MARK: Commands and chat

        router.post("/api/command") { request, context in
            let body = try await request.decode(as: CommandBody.self, context: context)
            let pictures = (body.pictures ?? []).compactMap(ImageShrinker.png(from:))
            let result = await service.runCommand(body.text, images: pictures, selection: body.selection ?? [])
            return try JSON.response(result)
        }

        router.post("/api/people/:id/chat") { request, context in
            let id = try context.parameters.require("id")
            guard await MainActor.run(body: { service.company.allPeople.contains { $0.id == id } }) else {
                return JSON.error("No such agent.", status: .notFound)
            }
            let body = try await request.decode(as: ChatBody.self, context: context)
            let pictures = (body.pictures ?? []).compactMap(ImageShrinker.png(from:))
            // The reply streams to the browser as chat.message events.
            Task { await service.chat(with: id, text: body.text, images: pictures) }
            return Response(status: .accepted)
        }

        router.delete("/api/people/:id/chat") { _, context in
            let id = try context.parameters.require("id")
            await MainActor.run { service.clearChat(id) }
            return Response(status: .noContent)
        }

        // MARK: Company

        router.post("/api/teams") { request, context in
            let body = try await request.decode(as: TeamBody.self, context: context)
            let name = body.name.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return JSON.error("A team needs a name.", status: .badRequest) }
            let company = await MainActor.run { service.addTeam(name: name); return service.companyView() }
            return try JSON.response(company)
        }

        router.post("/api/people") { request, context in
            let body = try await request.decode(as: PersonBody.self, context: context)
            let company = await MainActor.run { service.addPerson(body.person, to: body.teamID); return service.companyView() }
            return try JSON.response(company)
        }

        router.put("/api/people/:id") { request, context in
            var body = try await request.decode(as: PersonBody.self, context: context)
            body.person.id = try context.parameters.require("id")
            let person = body.person, team = body.teamID
            let company = await MainActor.run { service.updatePerson(person, team: team); return service.companyView() }
            return try JSON.response(company)
        }

        router.delete("/api/people/:id") { _, context in
            let id = try context.parameters.require("id")
            await MainActor.run { service.deletePerson(id) }
            return Response(status: .noContent)
        }

        router.post("/api/company/standard-agents") { _, _ in
            let company = await MainActor.run { service.setupDeliveryTeams(); return service.companyView() }
            return try JSON.response(company)
        }

        router.get("/api/skills") { _, _ in
            let skills = await MainActor.run { service.skills.map { SkillDTO(id: $0.id, name: $0.name, description: $0.description, plugin: $0.plugin) } }
            return try JSON.response(skills)
        }
        router.post("/api/skills/reload") { _, _ in
            let skills = await MainActor.run { service.reloadSkills(); return service.skills.map { SkillDTO(id: $0.id, name: $0.name, description: $0.description, plugin: $0.plugin) } }
            return try JSON.response(skills)
        }

        // MARK: Approvals

        router.post("/api/approvals/:id") { request, context in
            let id = try context.parameters.require("id")
            let body = try await request.decode(as: DecisionBody.self, context: context)
            let decision: ApprovalDecision? = switch body.decision {
            case "approve", "approveOnce": .approveOnce
            case "approveForTask": .approveForTask
            case "deny": .deny
            default: nil
            }
            guard let decision else { return JSON.error("Decision must be approveOnce, approveForTask or deny.", status: .badRequest) }
            await MainActor.run { service.resolveApproval(id: id, decision) }
            return Response(status: .noContent)
        }

        // MARK: Settings

        router.get("/api/settings") { _, _ in try JSON.response(await MainActor.run { service.settings }) }
        router.put("/api/settings") { request, context in
            let new = try await request.decode(as: DamsonSettings.self, context: context)
            let saved = await MainActor.run { service.updateSettings(new); return service.settings }
            return try JSON.response(saved)
        }
        router.post("/api/settings/local-models") { _, _ in
            try JSON.response(await MainActor.run { service.useLocalModelsOnly(); return service.settings })
        }
        router.post("/api/settings/ollama/refresh") { _, _ in
            await MainActor.run { service.refreshOllamaModels() }
            return Response(status: .accepted)
        }
        router.post("/api/mcp/reload") { _, _ in
            await MainActor.run { service.reloadMCP() }
            return Response(status: .accepted)
        }

        // MARK: Mac actions (done by the app on this Mac)

        @Sendable func target(_ body: MacPathBody) async -> URL? {
            guard let p = await MainActor.run(body: { service.projects.first { $0.id == body.projectID } }) else { return nil }
            guard let path = body.path, !path.isEmpty else { return p.folderURL }
            return PathGuard.resolve(path, inside: p.folderURL)
        }

        router.post("/api/mac/reveal") { request, context in
            let body = try await request.decode(as: MacPathBody.self, context: context)
            guard let url = await target(body) else { return JSON.error("Not found.", status: .notFound) }
            await server.macActions.reveal(url)
            return Response(status: .noContent)
        }
        router.post("/api/mac/open") { request, context in
            let body = try await request.decode(as: MacPathBody.self, context: context)
            guard let url = await target(body), FileManager.default.fileExists(atPath: url.path) else { return JSON.error("Not found.", status: .notFound) }
            await server.macActions.open(url)
            return Response(status: .noContent)
        }
        router.post("/api/mac/choose-workspace") { _, _ in
            guard let url = await server.macActions.chooseFolder() else { return try JSON.response(ChosenFolder(path: nil)) }
            await MainActor.run {
                var s = service.settings
                s.workspacePath = url.path
                service.updateSettings(s)
            }
            return try JSON.response(ChosenFolder(path: url.path))
        }
    }
}
