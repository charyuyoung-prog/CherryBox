import SwiftUI
import SwiftData

/// 从作品选择收藏夹，使用现有成员保存逻辑，不复制作品或媒体。
struct WorkAddToListSheet: View {
    let work: Work
    var excludingListID: UUID? = nil
    @Query(sort: \WorkList.position) private var lists: [WorkList]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var showingCreate = false
    @State private var name = ""
    @State private var error: String?
    @State private var membership = ObservedPreparation<Set<UUID>>([])
    @State private var selectedIDs = Set<UUID>()

    var body: some View {
        let destinations = lists.filter { $0.id != excludingListID }
            .movingToFront { membership.value.contains($0.id) }
        let selectedLists = destinations.filter { selectedIDs.contains($0.id) && !membership.value.contains($0.id) }
        return LibraryNavigationStack {
            CollectionDestinationList(destinations: destinations, addedIDs: membership.value,
                                      selection: $selectedIDs, unit: "个收藏夹",
                                      createTitle: "新建收藏夹", symbol: "folder",
                                      create: { name = ""; showingCreate = true }, name: { $0.name })
            .onAppear { observeMembership() }
            .onChange(of: lists) { observeMembership() }
            .onDisappear { membership.disconnect() }
            .styledNavigationTitle("添加到收藏夹")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { PageActionSymbol(symbol: "xmark") }
                        .accessibilityLabel("取消")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        guard !selectedLists.isEmpty else { return }
                        do {
                            try CollectionStore.addWorks([work], to: selectedLists, context: context)
                            dismiss()
                        } catch { self.error = "未能添加作品。\n\(error.localizedDescription)" }
                    } label: { PageActionSymbol(symbol: "checkmark") }
                    .accessibilityLabel("确认添加到收藏夹")
                    .disabled(selectedLists.isEmpty)
                }
            }
            .alert("新建收藏夹", isPresented: $showingCreate) {
                TextField("收藏夹名称", text: $name)
                Button("取消", role: .cancel) { }
                Button("创建") {
                    do { try CollectionStore.create(name: name, kind: .works, context: context) }
                    catch { self.error = "未能创建收藏夹。\n\(error.localizedDescription)" }
                }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .alert("未能保存", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
        }.tint(theme.palette.accent)
    }

    private func observeMembership() {
        membership.connect { [lists, workID = work.id] in
            Set(lists.filter { list in list.items.contains { $0.work?.id == workID } }.map(\.id))
        }
    }
}
