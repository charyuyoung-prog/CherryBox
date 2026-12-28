import Foundation
import SwiftData

/// 一次只修改点中的卡和它的直接邻居。取消时，检查邻居还有没有其他亮着的关联。
@MainActor enum PickFavorites {
    enum Target {
        case work(UUID)
        case person(String)
    }

    static func update(_ target: Target? = nil, in context: ModelContext) async throws {
        let request = FetchDescriptor<Work>(predicate: #Predicate { !$0.isHidden && $0.trashedAt == nil },
                                            sortBy: [SortDescriptor(\.importedAt, order: .reverse)])
        let snapshots = HomeGreetingCatalog.Snapshot.unique(try context.fetch(request))
        let catalog = await HomeGreetingCatalog.shared.load(snapshots)
        try Task.checkCancellation()
        let works = try context.fetch(request)
        guard HomeGreetingCatalog.Snapshot.unique(works) == snapshots else { throw PickProfileError.unavailable }
        let profiles = try context.fetch(FetchDescriptor<PickProfile>())
        let entries = PickProfileStore.entries(automatic: catalog.automatic, sources: catalog.sources, profiles: profiles)
        try apply(target, works: works, entries: entries, profiles: profiles, in: context)
    }

    static func apply(_ target: Target?, works: [Work], entries: [PickEntry], profiles: [PickProfile],
                      in context: ModelContext) throws {
        let people = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let favorites = Set(entries.filter(\.isFavorite).map(\.id))
        let supported = Set(entries.filter(\.isFavorite).flatMap(\.workIDs))
        // 只从原有人物补齐旧故事，绝不拿刚补出的爱心反推其他人物。
        var selected = Set(works.filter { $0.favorite || ($0.favoriteResolved == nil && supported.contains($0.id)) }.map(\.id))
        var updates: [PickEntry] = []
        let adding: Bool
        switch target {
        case .work(let id):
            guard works.contains(where: { $0.id == id }) else { throw PickProfileError.unavailable }
            adding = !selected.contains(id)
            if adding { selected.insert(id) } else { selected.remove(id) }
            updates = people.values.filter { entry in
                entry.workIDs.contains(id) && entry.isFavorite != adding &&
                    (adding || selected.isDisjoint(with: entry.workIDs))
            }
        case .person(let id):
            guard let entry = people[id] else { throw PickProfileError.unavailable }
            adding = !favorites.contains(id)
            updates = [entry]
            if adding {
                selected.formUnion(entry.workIDs)
            } else {
                let remaining = entries.filter { $0.isFavorite && $0.id != id }
                selected.subtract(Set(entry.workIDs).subtracting(remaining.flatMap(\.workIDs)))
            }
        case nil:
            adding = false
        }

        let changed = works.filter { $0.favoriteResolved == nil || $0.favorite != selected.contains($0.id) }
        guard !changed.isEmpty || !updates.isEmpty else { return }
        let previous = changed.map { ($0, $0.favorite, $0.favoriteResolved) }
        let byID = Dictionary(profiles.map { ($0.catalogID, $0) }, uniquingKeysWith: { first, _ in first })
        var changes: [(profile: PickProfile, previous: Bool, name: String?, works: [Work], inserted: Bool)] = []
        do {
            for entry in updates {
                let existing = byID[entry.id]
                let profile = try PickProfileStore.classificationProfile(for: entry, existing: existing, in: context)
                changes.append((profile, profile.isFavorite, profile.automaticIdentityName, profile.linkedWorks, existing == nil))
                profile.isFavorite = adding
                if !profile.isManual && existing != nil {
                    if profile.automaticIdentityName == nil {
                        profile.automaticIdentityName = PickCatalog.normalized(entry.usingSource(nil).name)
                    }
                    let ids = Set(entry.workIDs).subtracting(profile.linkedWorks.map(\.id))
                    profile.linkedWorks += works.filter { ids.contains($0.id) }
                }
            }
            for work in changed {
                work.favorite = selected.contains(work.id)
                work.favoriteResolved = true
            }
            try context.save()
        } catch {
            for (work, favorite, resolved) in previous {
                work.favorite = favorite
                work.favoriteResolved = resolved
            }
            for change in changes {
                if change.inserted { context.delete(change.profile) }
                else {
                    change.profile.isFavorite = change.previous
                    change.profile.automaticIdentityName = change.name
                    change.profile.linkedWorks = change.works
                }
            }
            throw error
        }
    }
}
