import SwiftUI

/// 只检索已有内存索引，不读取作品目录；空查询不创建人物卡片。
struct HomeGreetingPersonPicker: View {
    @Environment(\.appLayout) private var adaptive
    let people: [PickEntry]
    var workTitles: [UUID: String] = [:]
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var query = ""
    @State private var index: [HomeGreetingSearch.Record] = []
    @State private var results: [PickEntry] = []
    @State private var searching = false
    @State private var hasMore = false
    private var searchText: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        LibraryNavigationStack {
            VStack(spacing: adaptive.visual(20)) {
                HStack(spacing: adaptive.visual(8)) {
                    Image(systemName: "magnifyingglass").foregroundStyle(theme.palette.secondaryText)
                    TextField("搜索作品、CV或人物名", text: $query)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .accessibilityLabel("清空搜索")
                    }
                }.appFormFont(.body).padding(.horizontal, adaptive.visual(20)).frame(minHeight: 52)
                    .background {
                        if theme == .day { RoundedRectangle(cornerRadius: adaptive.visual(12)).fill(.white) }
                        else { HomeSettingsCardSurface(radius: 12) }
                    }
                ScrollView {
                    if searchText.isEmpty {
                        Text("输入作品、CV或人物名后显示结果")
                            .appFormFont(.note).foregroundStyle(theme.palette.secondaryText)
                            .frame(maxWidth: .infinity).padding(.top, adaptive.visual(20))
                    } else if searching {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, adaptive.visual(20))
                    } else if results.isEmpty {
                        Text("没有找到人物").appFormFont(.note).foregroundStyle(theme.palette.secondaryText)
                    } else {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: adaptive.visual(12)), count: 3), alignment: .leading, spacing: adaptive.visual(20)) {
                            ForEach(results) { person in
                                Button { selection = person.id; dismiss() } label: { PickCard(entry: person, actor: person.leadingActor) }
                                    .buttonStyle(.plain)
                            }
                        }
                        if hasMore {
                            Text("仅显示前60项，请补充关键词缩小范围")
                                .appFormFont(.note).foregroundStyle(theme.palette.secondaryText).padding(.top, adaptive.visual(12))
                        }
                    }
                }.scrollDismissesKeyboard(.interactively)
            }.padding(adaptive.visual(20))
                .frame(maxWidth: 640).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background { HomeAtmosphere() }
                .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
                .styledNavigationTitle("选择问候人物")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: { PageActionSymbol(symbol: "xmark", nightColor: .primary).frame(width: 44, height: 44) }
                            .accessibilityLabel("取消")
                    }
                }
                .task(id: people.map(\.id)) {
                    let people = people, titles = workTitles
                    let records = await Task.detached(priority: .userInitiated) {
                        HomeGreetingSearch.index(people, workTitles: titles)
                    }.value
                    guard !Task.isCancelled else { return }
                    index = records
                }
                .task(id: searchText + ":" + String(index.count)) {
                    let text = searchText
                    results = []; hasMore = false
                    guard !text.isEmpty else { searching = false; return }
                    searching = true
                    do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                    let records = index
                    let found = await Task.detached(priority: .userInitiated) {
                        HomeGreetingSearch.matches(records, query: text)
                    }.value
                    guard !Task.isCancelled else { return }
                    results = Array(found.prefix(60)); hasMore = found.count > 60; searching = false
                }
        }
    }
}

nonisolated enum HomeGreetingSearch {
    struct Record: Sendable {
        let person: PickEntry
        let fields: [String]
    }
    static func index(_ people: [PickEntry], workTitles: [UUID: String]) -> [Record] {
        people.map { person in
            Record(person: person, fields: [person.name] + person.leadingActors + person.workIDs.compactMap { workTitles[$0] })
        }
    }
    static func matches(_ records: [Record], query: String) -> [PickEntry] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return [] }
        return records.filter { record in
            terms.allSatisfy { term in record.fields.contains { $0.localizedStandardContains(term) } }
        }.map(\.person)
    }
}
