import SwiftUI
import DamsonSupport
import DamsonCore

/// What a person in the company view is doing right now.

extension AppModel {
    func toggleSelection(_ personID: String) {
        withAnimation(.easeInOut(duration: 0.15)) {
            if selectedPeople.contains(personID) {
                selectedPeople.remove(personID)
            } else {
                selectedPeople.insert(personID)
            }
        }
    }

    func setTeamSelected(_ team: Team, _ selected: Bool) {
        withAnimation(.easeInOut(duration: 0.15)) {
            for member in team.members {
                if selected { selectedPeople.insert(member.id) } else { selectedPeople.remove(member.id) }
            }
        }
    }

    func clearSelection() {
        withAnimation(.easeInOut(duration: 0.15)) { selectedPeople.removeAll() }
    }

    // MARK: Editing the company

    func addTeam(name: String) { service.addTeam(name: name) }
    func reloadSkills() { service.reloadSkills() }


    func addPerson(_ person: Person, to teamID: String) { service.addPerson(person, to: teamID) }
    func updatePerson(_ person: Person, team teamID: String) { service.updatePerson(person, team: teamID) }

    func deletePerson(_ id: String) {
        selectedPeople.remove(id)
        service.deletePerson(id)
    }

    /// The one person whose chat is open: exactly one card selected.
    var chatPerson: Person? {
        guard selectedPeople.count == 1, let id = selectedPeople.first else { return nil }
        return company.allPeople.first { $0.id == id }
    }

    var personChats: [String: [ChatMessage]] { service.personChats }
    var personResponding: Set<String> { service.personResponding }

    func clearPersonChat(_ person: Person) { service.clearChat(person.id) }

    /// Runs an Office command through the service; replies are spoken when `speak` is true.
    func runCompanyCommand(_ text: String, images: [Data] = [], speak: Bool, viaVoice: Bool = false) async -> Bool {
        if speak { speakingCommands += 1 }
        defer { if speak { speakingCommands -= 1 } }
        let result = await service.runCommand(text, images: images, selection: Array(selectedPeople), viaVoice: viaVoice)
        if Set(result.selection) != selectedPeople {
            withAnimation(.easeInOut(duration: 0.15)) { selectedPeople = Set(result.selection) }
        }
        return result.handled
    }
}
