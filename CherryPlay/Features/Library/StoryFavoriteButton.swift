import SwiftUI
import SwiftData

struct StoryFavoriteButton: View {
    @Environment(\.modelContext) private var context
    @Environment(\.appTheme) private var theme
    @Environment(\.appLayout) private var layout
    let work: Work
    let cardMode: LibraryDisplayMode
    @State private var failure: String?

    var body: some View {
        Button {
            Task {
                do { try await PickFavorites.update(.work(work.id), in: context) }
                catch { failure = error.localizedDescription }
            }
        } label: {
            let symbol = work.favorite ? "heart.fill" : "heart"
            Image(systemName: symbol)
                .font(.system(size: layout.symbol(cardMode == .compact ? 12 : 14, minimum: 11), weight: .medium))
                .foregroundStyle((work.favorite ? theme.palette.accent : theme.palette.primaryText).opacity(0.85))
                .frame(width: layout.visual(30), height: layout.visual(30))
                .background(theme.palette.surface.opacity(0.3), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(work.favorite ? "取消最爱" : "添加到最爱")：\(work.displayTitle)")
        .accessibilityValue(work.favorite ? "已添加" : "未添加")
        .alert("最爱未保存", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("好", role: .cancel) { failure = nil }
        } message: { Text(failure ?? "") }
    }
}

private struct FavoriteMigration: ViewModifier {
    @Environment(\.modelContext) private var context
    @State private var favoriteMigrationError: String?
    let works: [Work]

    func body(content: Content) -> some View {
        content.task(id: works.filter { $0.favoriteResolved == nil }.map(\.id)) {
            guard works.contains(where: { $0.favoriteResolved == nil }) else { return }
            do { try await PickFavorites.update(in: context) }
            catch is CancellationError { }
            catch { favoriteMigrationError = error.localizedDescription }
        }
        .alert("最爱整理失败", isPresented: Binding(get: { favoriteMigrationError != nil }, set: { if !$0 { favoriteMigrationError = nil } })) {
            Button("好", role: .cancel) { favoriteMigrationError = nil }
        } message: { Text(favoriteMigrationError ?? "") }
    }
}

extension View {
    func resolveStoryFavorites(_ works: [Work]) -> some View {
        modifier(FavoriteMigration(works: works))
    }
}
