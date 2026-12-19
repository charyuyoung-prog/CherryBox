import Foundation

@MainActor enum WorkMetadataText {
    static func export(work: Work, presentation: WorkPresentation, includesAvailability: Bool = true) -> String {
        let overview = presentation.overview
        var fields = WorkInfoEditing.fields(overview).filter { !$0.value.isEmpty && !WorkInfoEditing.isLegacySeriesField($0.key) }
        for key in ["CV", "聲優", "声优"] { fields.removeValue(forKey: key) }
        let actors = WorkCV.names(overview: overview, customCV: work.customCV, customCVAliases: work.customCVAliases)
        if !actors.isEmpty { fields["声优"] = actors.joined(separator: "、") }
        fields["标题"] = work.displayTitle
        let purchases = Set(["购入价", "币种", "购入时间", "购入日期"])
        let keys = fields.keys.sorted()
        func lines(_ names: [String]) -> String {
            names.map { "- \($0)：\(fields[$0] ?? "")" }.joined(separator: "\n")
        }
        let synopsis = work.customSynopsis ?? overview.synopsis
        let characters = characterText(work.customCharacters ?? overview.characters)
        let appreciation = overview.appreciation?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let excluded = WorkAudioManagementStore.excludedPaths(for: work)
        let mappings = work.usesOpenList ? [:] : overview.audioFilePaths
        let tracks = presentation.groups.flatMap(\.tracks).map {
            let path = mappings[$0.relativePath] ?? $0.relativePath
            let mapping = path == $0.relativePath ? "" : "\n- 档案音轨路径：\($0.relativePath)"
            let status = path.isEmpty ? "暂未关联" : $0.isAvailable ? "可用" : "文件缺失"
            let availability = includesAvailability ? "\n- 文件状态：\(status)" : ""
            return "### 音轨\n- 标题：\($0.title)\n- 音频文件：\(path)\(mapping)\(availability)\n- 清单状态：\(excluded.contains($0.relativePath) ? "已隐藏" : "已加入")\n- 内容要素：\($0.tags.joined(separator: "／"))"
        }.joined(separator: "\n\n")
        return "# 作品信息\n\n## 基本信息\n\(lines(keys.filter { !purchases.contains($0) }))\n\n"
            + "## 购买信息\n\(lines(keys.filter { purchases.contains($0) }))\n\n"
            + "## 剧情简介\n\(synopsis)\n\n## 角色介绍\n\(characters)\n\n"
            + "## 音轨信息\n\(tracks)\n"
            + (appreciation.isEmpty ? "" : "\n## 赏析\n\(appreciation)\n")
    }
    private static func characterText(_ text: String) -> String {
        WorkIntroduction.characters(from: text).map { character in
            let fields = character.fields.filter { !WorkRoleAppearance.isClassificationField(label: $0.label, value: $0.value) }
            return "### 角色\n- 姓名：" + character.name
                + fields.map { "\n- " + $0.label + "：" + $0.value }.joined()
                + (character.description.isEmpty ? "" : "\n\n介绍：\n" + character.description)
        }.joined(separator: "\n\n")
    }
}
