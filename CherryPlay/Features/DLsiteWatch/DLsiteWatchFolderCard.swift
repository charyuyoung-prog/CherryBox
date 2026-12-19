import SwiftUI

/// DLsite关注沿用全App双列文件夹的外形。
struct DLsiteWatchFolderCard: View {
    let item: DLsiteWatchPresentation.ShelfItem
    var body: some View {
        GlassFolderCard(title: item.title, countText: "\(item.count) 部", covers: item.covers)
    }
}
