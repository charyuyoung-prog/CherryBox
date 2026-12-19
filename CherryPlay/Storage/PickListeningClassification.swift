import Foundation
import SwiftData

nonisolated enum PickedCategory: String, CaseIterable, Codable {
    case love, later, skip
}

/// 每张故事和人物卡片只有一个分类。一次编辑更新直接关联，
/// 对有多个关联的卡片，只要其他关联仍支持原分类，就保留原分类。
nonisolated struct PickListeningClassification: Equatable {
    private(set) var works: [UUID: PickedCategory] = [:]
    private(set) var people: [String: PickedCategory] = [:]
    private var peopleByWork: [UUID: Set<String>] = [:]
    private var worksByPerson: [String: Set<UUID>] = [:]
    private(set) var repairedWorks: [UUID: String] = [:]
    private(set) var repairedPeople: [String: String] = [:]

    private static let prefix = "v2:"
    private static func category(_ raw: String) -> PickedCategory? {
        PickedCategory(rawValue: raw.hasPrefix(prefix) ? String(raw.dropFirst(prefix.count)) : raw)
    }
    private static func stored(_ category: PickedCategory?) -> String {
        prefix + (category?.rawValue ?? "")
    }

    init(works storedWorks: [UUID: String] = [:], people storedPeople: [String: String] = [:],
         links: [String: [UUID]] = [:]) {
        let ids = Set(storedWorks.keys)
        worksByPerson = links.mapValues { Set($0).intersection(ids) }
        for (person, workIDs) in worksByPerson {
            for work in workIDs { peopleByWork[work, default: []].insert(person) }
        }

        let originalWorks = storedWorks.compactMapValues(Self.category)
        let originalPeople = storedPeople.compactMapValues(Self.category)
        works = originalWorks
        people = originalPeople
        // 迁移历史独立覆盖和取消分类。只有原始记录参与判断，避免沿关联继续传播。
        for (id, raw) in storedWorks where !raw.hasPrefix(Self.prefix) {
            let related = peopleByWork[id, default: []]
            let linked = Set(related.compactMap { originalPeople[$0] })
            let supported = related.contains { person in
                guard let current = originalPeople[person] else { return false }
                return worksByPerson[person, default: []].subtracting([id]).contains { originalWorks[$0] == current }
            }
            let choice = Self.migrate(raw, linked: linked, otherSideSupported: supported)
            works[id] = choice
            if !raw.isEmpty || choice != nil { repairedWorks[id] = Self.stored(choice) }
        }
        for id in links.keys {
            let raw = storedPeople[id, default: ""]
            guard !raw.hasPrefix(Self.prefix) else { continue }
            let related = worksByPerson[id, default: []]
            let linked = Set(related.compactMap { originalWorks[$0] })
            let supported = related.contains { work in
                guard let current = originalWorks[work] else { return false }
                return peopleByWork[work, default: []].subtracting([id]).contains { originalPeople[$0] == current }
            }
            let choice = Self.migrate(raw, linked: linked, otherSideSupported: supported)
            people[id] = choice
            if !raw.isEmpty || choice != nil { repairedPeople[id] = Self.stored(choice) }
        }
        // 一对一必须相同。清除冲突的旧记录；若资料来自不同版本，已按新规则保存的选择优先。
        // 关联调整后原本不同的多个分类变成一对一时，也重新核对。
        for (id, linkedPeople) in peopleByWork where linkedPeople.count == 1 {
            guard let person = linkedPeople.first, worksByPerson[person]?.count == 1,
                  works[id] != people[person] else { continue }
            let workRaw = storedWorks[id, default: ""]
            let personRaw = storedPeople[person, default: ""]
            let workCurrent = workRaw.hasPrefix(Self.prefix)
            let personCurrent = personRaw.hasPrefix(Self.prefix)
            let resolved: PickedCategory?
            if workCurrent != personCurrent {
                resolved = workCurrent ? works[id] : people[person]
            } else if workCurrent, works[id] == nil || people[person] == nil {
                resolved = works[id] ?? people[person]
            } else {
                resolved = nil
            }
            works[id] = resolved
            people[person] = resolved
            let value = Self.stored(resolved)
            if workRaw != value { repairedWorks[id] = value }
            if personRaw != value { repairedPeople[person] = value }
        }
    }

    private static func migrate(_ raw: String, linked: Set<PickedCategory>, otherSideSupported: Bool) -> PickedCategory? {
        if let current = category(raw) {
            return linked.isEmpty || linked.contains(current) || otherSideSupported ? current : nil
        }
        // 旧取消分类，以及多状态记录，直接清除并重新整理。
        guard raw.isEmpty else { return nil }
        return linked.count == 1 ? linked.first : nil
    }

    func changing(_ category: PickedCategory?, work: UUID) -> (works: [UUID: String], people: [String: String]) {
        var changes: [String: String] = [:]
        for person in peopleByWork[work, default: []] {
            let otherWorks = worksByPerson[person, default: []].subtracting([work])
            let stillSupported = people[person].map { current in otherWorks.contains { works[$0] == current } } ?? false
            if !stillSupported { changes[person] = Self.stored(category) }
        }
        return ([work: Self.stored(category)], changes)
    }

    func changing(_ category: PickedCategory?, person: String) -> (works: [UUID: String], people: [String: String]) {
        var changes: [UUID: String] = [:]
        for work in worksByPerson[person, default: []] {
            let otherPeople = peopleByWork[work, default: []].subtracting([person])
            let stillSupported = works[work].map { current in otherPeople.contains { people[$0] == current } } ?? false
            if !stillSupported { changes[work] = Self.stored(category) }
        }
        return (changes, [person: Self.stored(category)])
    }

    @MainActor static func write(works workChanges: [UUID: String], people personChanges: [String: String],
                                 entries: [PickEntry], in context: ModelContext) throws -> () throws -> Void {
        let workIDs = Array(workChanges.keys)
        let personIDs = Array(personChanges.keys)
        let works = try context.fetch(FetchDescriptor<Work>(predicate: #Predicate { workIDs.contains($0.id) && !$0.isHidden && $0.trashedAt == nil }))
        guard works.count == workIDs.count else { throw PickProfileError.unavailable }
        let profiles = try context.fetch(FetchDescriptor<PickProfile>(predicate: #Predicate { personIDs.contains($0.catalogID) }))
        let byID = Dictionary(profiles.map { ($0.catalogID, $0) }, uniquingKeysWith: { first, _ in first })
        let entriesByID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let oldWorks = works.map { ($0, $0.pickedListeningCategory) }
        var oldProfiles: [(PickProfile, String?, Bool)] = []
        do {
            for (id, value) in personChanges {
                guard let entry = entriesByID[id] else { throw PickProfileError.unavailable }
                let profile = try PickProfileStore.classificationProfile(for: entry, existing: byID[id], in: context)
                oldProfiles.append((profile, profile.pickedListeningCategory, byID[id] == nil))
                profile.pickedListeningCategory = value
            }
            for work in works { work.pickedListeningCategory = workChanges[work.id] }
            try context.save()
        } catch {
            for (work, value) in oldWorks { work.pickedListeningCategory = value }
            for (profile, value, inserted) in oldProfiles {
                if inserted { context.delete(profile) }
                else { profile.pickedListeningCategory = value }
            }
            throw error
        }
        let previousProfiles = oldProfiles
        return {
            for (work, value) in oldWorks { work.pickedListeningCategory = value }
            // 新建的资料若只为了分类，撤销时恢复为空分类，避免影响后来整理。
            for (profile, value, _) in previousProfiles { profile.pickedListeningCategory = value }
            do { try context.save() }
            catch {
                for work in works { work.pickedListeningCategory = workChanges[work.id] }
                for (profile, _, _) in previousProfiles { profile.pickedListeningCategory = personChanges[profile.catalogID] }
                throw error
            }
        }
    }
}
