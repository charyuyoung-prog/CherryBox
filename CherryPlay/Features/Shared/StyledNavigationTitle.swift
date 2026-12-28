import SwiftUI

extension View {
    func styledNavigationTitle(_ title: String, serif: Bool = false) -> some View {
        modifier(StyledNavigationTitle(title: title, serif: serif))
    }
}

private struct StyledNavigationTitle: ViewModifier {
    let title: String
    let serif: Bool
    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !title.isEmpty {
                    ToolbarItem(placement: .principal) {
                        PageTitleLabel(title: title, serif: serif)
                    }
                }
            }
    }
}

struct PageTitleLabel: View {
    let title: String
    var serif = false
    @Environment(\.appTheme) private var theme
    @Environment(\.appLayout) private var layout
    @ScaledMetric(relativeTo: .title3) private var dynamicScale: CGFloat = 1

    var body: some View {
        Text(title)
            .font(serif ? .system(.title2, design: .serif).weight(.semibold)
                  : .system(size: layout.text(20, minimum: 17, dynamicScale: dynamicScale), weight: .semibold))
            .foregroundStyle(theme.palette.primaryText)
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
    }
}
