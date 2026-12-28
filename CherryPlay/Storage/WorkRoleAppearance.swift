import Foundation

/// 出演身份属于单部作品，只保存主动标记的助演项。
nonisolated struct WorkSupportingCast: Codable, Equatable, Sendable {
    var roles: Set<String> = []
    var credits: Set<WorkRoleCV.Assignment> = []

    static func read(_ data: Data?) -> Self? {
        guard let data else { return Self() }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    func includes(_ entry: PickEntry, workID: UUID) -> Bool {
        if let roleID = entry.sources.first(where: { $0.id == workID })?.appearanceRoleID {
            return roles.contains(roleID) || (roleID == entry.id && !roles.isDisjoint(with: entry.legacyIDs))
        }
        return roles.contains(entry.id) || !roles.isDisjoint(with: entry.legacyIDs)
    }

    struct Credit: Identifiable, Equatable, Sendable {
        let name: String
        let supporting: Bool
        var id: String { name }
    }

    static func assignments(overview: WorkOverview, cv: String?, aliases: Data?) -> [String: Set<WorkRoleCV.Assignment>] {
        var result: [String: Set<WorkRoleCV.Assignment>] = [:]
        for option in WorkRoleCV.options(overview: overview, customCV: cv, aliases: aliases) {
            let name = WorkRoleCV.actor(option.assignment, overview: overview, customCV: cv, aliases: aliases)
            result[name, default: []].insert(option.assignment)
        }
        return result
    }

    /// 只保留系列主演来源的配音，助演引用不会写入本作的主演名单。
    static func seriesCredits(selected: Set<String>, candidates: [PickEntry]) -> String? {
        let names = candidates.filter { selected.contains($0.id) }.map(\.leadingActor)
        let result = guestNames(manual: nil, automatic: names.joined(separator: "、"), excluding: [])
        return result.isEmpty ? nil : result.joined(separator: "、")
    }

    static func guestNames(manual: String?, automatic: String?, excluding original: [Credit]) -> [String] {
        var seen = Set(original.map { PickCatalog.normalized($0.name) })
        return WorkCV.split([manual, automatic].compactMap { $0 }.joined(separator: "、"))
            .filter { seen.insert(PickCatalog.normalized($0)).inserted }
    }

    @MainActor static func storyCredits(for work: Work, overview: WorkOverview) -> [Credit] {
        let original = credits(for: work, overview: overview)
        let added = guestNames(manual: work.guestCVNames, automatic: work.seriesGuestCVNames, excluding: original)
        return original + added.map { Credit(name: $0, supporting: true) }
    }

    @MainActor static func credits(for work: Work, overview: WorkOverview) -> [Credit] {
        let names = WorkCV.names(overview: overview, customCV: work.customCV, customCVAliases: work.customCVAliases)
        guard let saved = read(work.supportingCast), !saved.roles.isEmpty || !saved.credits.isEmpty else {
            return names.map { Credit(name: $0, supporting: false) }
        }
        let source = PickSource(id: work.id, overview: overview, customCV: work.customCV,
                                customCVAliases: work.customCVAliases, customRoleCVs: work.customRoleCVs)
        let manual = WorkRoleCVStore.manualRoles(for: work, overview: overview, profiles: work.characterProfiles)
        let overrides = WorkRoleCV.read(work.customRoleCVs)
        let manualCredits = manual.map { role -> PickEntry in
            guard let assignment = overrides[role.id] else { return role }
            var resolved = role
            resolved.actor = WorkRoleCV.actor(assignment, overview: overview, customCV: work.customCV,
                                              aliases: work.customCVAliases)
            return resolved
        }
        var roleCredits: [String: Bool] = [:]
        for role in PickCatalog.build([source]) + manualCredits {
            let supporting = saved.includes(role, workID: work.id)
            for actor in WorkCV.split(role.actor) {
                roleCredits[actor] = (roleCredits[actor] ?? true) && supporting
            }
        }
        let direct = assignments(overview: overview, cv: work.customCV, aliases: work.customCVAliases)
        return names.map { name in
            let supporting = roleCredits[name] ?? direct[name].map { $0.isSubset(of: saved.credits) } ?? false
            return Credit(name: name, supporting: supporting)
        }
    }

    static func leadingNames(for source: PickSource) -> [String] {
        credits(for: source).filter { !$0.supporting }.map(\.name)
    }

    /// 只读取单作快照。相同 CV 在同一部作品中同时配主演和助演时，按主演计一次。
    static func credits(for source: PickSource) -> [Credit] {
        let overview = source.overview
        let names = WorkCV.names(overview: overview, customCV: source.customCV, customCVAliases: source.customCVAliases)
        guard let saved = read(source.supportingCast), !saved.roles.isEmpty || !saved.credits.isEmpty else {
            return names.map { Credit(name: $0, supporting: false) }
        }
        let direct = assignments(overview: overview, cv: source.customCV, aliases: source.customCVAliases)
        var inferred: [String: Bool] = [:]
        func add(_ actor: String, supporting: Bool) {
            for name in WorkCV.split(actor) { inferred[name] = (inferred[name] ?? true) && supporting }
        }
        let automatic = PickCatalog.build([source])
        let originals = Set(automatic.flatMap { [$0.id] + $0.legacyIDs })
        for entry in automatic {
            let guest = saved.includes(entry, workID: source.id)
            add(entry.actor, supporting: guest)
        }
        for (id, assignment) in WorkRoleCV.read(source.customRoleCVs) where !originals.contains(id) {
            let name = WorkRoleCV.actor(assignment, overview: overview, customCV: source.customCV, aliases: source.customCVAliases)
            let guest = saved.roles.contains(id)
            add(name, supporting: guest)
        }
        return names.map { name in
            let keys = direct[name] ?? []
            let supporting = inferred[name] ?? (!keys.isEmpty && keys.isSubset(of: saved.credits))
            return Credit(name: name, supporting: supporting)
        }
    }
}

/// 过滤旧资料中的出演分类字段。
nonisolated enum WorkRoleAppearance {
    static func isClassificationField(label: String, value: String) -> Bool {
        let key = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if ["出演", "出演身份", "出演区分"].contains(key) { return true }
        guard ["角色定位", "役割"].contains(key) else { return false }
        return ["未区分", "未知", "unspecified", "主演", "主角", "主役", "lead", "main",
                "客串", "友情出演", "ゲスト", "guest", "cameo"]
            .contains(value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }
}
