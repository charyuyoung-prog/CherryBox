import SwiftUI

extension View {
    func styledNavigationTitle(_ title: String, serif: Bool = false) -> some View {
        modifier(StyledNavigationTitle(title: title, serif: serif))
    }
}

private struct StyledNavigationTitle: ViewModifier {
    let title: String
    let serif: Bool
    @Environment(\.appTheme) private var theme

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !title.isEmpty {
                    ToolbarItem(placement: .principal) {
                        Text(title)
                            .font(serif ? .system(.title2, design: .serif).weight(.semibold)
                                  : .system(size: 20, weight: .semibold))
                            .foregroundStyle(theme.palette.primaryText)
                            .lineLimit(1)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
            }
    }
}
