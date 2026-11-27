import Foundation
import DamsonSupport
import DamsonCore

/// What a command from the Office command box did.
public struct CommandResult: Codable, Equatable, Sendable {
    public var handled: Bool
    /// The people selected after the command (front ends show them selected; one means their chat is open).
    public var selection: [String]
    public init(handled: Bool, selection: [String]) { self.handled = handled; self.selection = selection }
}

extension DamsonService {
    // MARK: Editing the company

    public func addPerson(_ person: Person, to teamID: String) {
        guard let i = company.teams.firstIndex(where: { $0.id == teamID }),
              company.teams[i].members.count < Company.maxMembers else { return }
        company.teams[i].members.append(person)
    }

    /// Saves changes to a person and moves them to `teamID` if that differs.
    public func updatePerson(_ person: Person, team teamID: String) {
        guard let from = company.teams.firstIndex(where: { $0.members.contains { $0.id == person.id } }),
              let to = company.teams.firstIndex(where: { $0.id == teamID }) else { return }
        if from == to {
            if let j = company.teams[from].members.firstIndex(where: { $0.id == person.id }) { company.teams[from].members[j] = person }
        } else if company.teams[to].members.count < Company.maxMembers {
            company.teams[from].members.removeAll { $0.id == person.id }
            company.teams[to].members.append(person)
        }
    }

    public func deletePerson(_ id: String) {
        guard company.allPeople.contains(where: { $0.id == id }) else { return }
        personStatus[id] = nil
        clearChat(id)
        for i in company.teams.indices { company.teams[i].members.removeAll { $0.id == id } }
    }

    // MARK: Chat

    static func wantsSelection(_ text: String) -> Bool {
        let tokens = CompanyCommandParser.fold(text).split(whereSeparator: { !$0.isLetter }).map(String.init)
        return tokens.contains { $0.hasPrefix("sec") || $0 == "select" }
    }

    func upsertChat(_ personID: String, _ message: ChatMessage) {
        var list = personChats[personID] ?? []
        if let i = list.firstIndex(where: { $0.id == message.id }) { list[i] = message } else { list.append(message) }
        personChats[personID] = list
        events.publish(.chatMessage(personID: personID, message: message))
    }

    /// Sends one message to a person and streams their reply (and any tool use) into their chat.
    public func chat(with personID: String, text: String, images: [Data] = [], viaVoice: Bool = false) async {
        guard let person = company.allPeople.first(where: { $0.id == personID }) else { return }
        let id = person.id
        upsertChat(id, ChatMessage(kind: .user, text: text, viaVoice: viaVoice, images: images))
        personResponding.insert(id)
        personStatus[id] = .working
        let currentReply = Locked<String?>(nil)   // the assistant bubble currently being filled
        let onSentence = self.onReplySentence

        _ = await engine.chat(with: person, company: company, text: text, images: images, onSentence: { [weak self] sentence in
            Task { @MainActor in
                guard let self else { return }
                let list = self.personChats[id] ?? []
                if let rid = currentReply.current, var m = list.first(where: { $0.id == rid }) {
                    m.text += (m.text.isEmpty ? "" : " ") + sentence
                    self.upsertChat(id, m)
                } else {
                    let m = ChatMessage(kind: .assistant, text: sentence, viaVoice: viaVoice)
                    currentReply.withLock { $0 = m.id }
                    self.upsertChat(id, m)
                }
            }
            onSentence?(sentence)
        }, onTool: { [weak self] summary in
            currentReply.withLock { $0 = nil }
            Task { @MainActor in self?.upsertChat(id, ChatMessage(kind: .tool, text: summary)) }
        })
        personResponding.remove(id)
        personStatus[id] = nil
    }

    public func clearChat(_ personID: String) {
        personChats[personID] = nil
        events.publish(.chatCleared(personID: personID))
        if let person = company.allPeople.first(where: { $0.id == personID }) {
            Task { await engine.clearPersonChat(person) }
        }
    }

    /// Picks the people (or teams) named in the command and lets their agents answer.
    /// With one person selected (their chat open), everything goes to them as a chat. Not handled when nobody is addressed.
    public func runCommand(_ text: String, images: [Data] = [], selection: [String], viaVoice: Bool = false) async -> CommandResult {
        // A waiting tool approval is answered by the user's own words, never by a model.
        if engine.resolveApprovalByWords(text) != nil { return CommandResult(handled: true, selection: selection) }
        let open = selection.count == 1 ? company.allPeople.first { $0.id == selection[0] } : nil
        // Chat open: words go to that person, unless the user asks to select someone else.
        if let open, !Self.wantsSelection(text) {
            await chat(with: open.id, text: text, images: images, viaVoice: viaVoice)
            return CommandResult(handled: true, selection: selection)
        }
        let command: CompanyCommand
        if let named = CompanyCommandParser.parse(text, company: company) {
            command = named
        } else if !selection.isEmpty {
            command = CompanyCommand(people: company.allPeople.filter { selection.contains($0.id) }, teams: [], text: text)
        } else {
            return CommandResult(handled: false, selection: selection)
        }
        let picked = command.people.map { $0.id }
        // Just picking someone ("Select Ayşe") opens their chat without sending anything.
        if Self.wantsSelection(text) {
            if command.people.count == 1 { onReplySentence?("Yes?") }
            return CommandResult(handled: true, selection: picked)
        }
        // A single person addressed by name starts a chat with them.
        if command.people.count == 1, let only = command.people.first {
            await chat(with: only.id, text: text, images: images, viaVoice: viaVoice)
            return CommandResult(handled: true, selection: picked)
        }
        DebugLog.write("company command: '\(text)' -> \(command.people.map { $0.name })")
        for person in command.people { personStatus[person.id] = .working }

        let agent = teamAgent
        let replies: [(String, String)] = await withTaskGroup(of: (String, String).self) { group in
            for person in command.people {
                group.addTask { (person.id, await agent.handle(command: text, for: person)) }
            }
            var collected: [(String, String)] = []
            for await item in group { collected.append(item) }
            return collected
        }
        for (id, reply) in replies { personStatus[id] = .replied(reply) }
        if let first = replies.first?.1 { onReplySentence?(first) }

        // The speech bubbles fade after a few seconds.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            for (id, _) in replies {
                if case .replied? = self.personStatus[id] { self.personStatus[id] = nil }
            }
        }
        return CommandResult(handled: true, selection: picked)
    }
}
