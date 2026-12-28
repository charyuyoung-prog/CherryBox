import SwiftUI

/// 仅操作临时草稿，点击保存后才交给播放器写入作品。
struct PlayerArtworkEditor: View {
    @Environment(\.appLayout) private var adaptive
    @Binding var placement: PlayerArtworkPlacement
    let onCancel: () -> Void
    let onSave: () -> Void
    let loadLocalImages: () async -> [PlayerLocalArtworkChoice]
    var hasCoverImage = false
    var characters: [PlayerArtworkCharacter] = []
    var imageDisplaySize: CGSize? = nil
    var imageWidthFraction: CGFloat = 1
    var imageHeightFraction: CGFloat = 1
    var imageHeightExtra: CGFloat = 0
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    private var landscape: Bool { verticalSizeClass == .compact }
    @Environment(\.appTheme) private var theme
    @Environment(\.playerControlAccent) private var controlAccent
    private var editorInk: Color {
        theme == .day ? DaytimePlayerColors.coverToolbarInk : controlAccent
    }

    @State private var showsLocalImages = false
    @State private var dragStart: CGSize?
    @State private var scaleStart: Double?

    var body: some View {
        GeometryReader { geometry in
            let imageWidth = imageDisplaySize?.width ?? (geometry.size.width + geometry.safeAreaInsets.leading + geometry.safeAreaInsets.trailing) * imageWidthFraction
            let imageHeight = imageDisplaySize?.height ?? (geometry.size.height + geometry.safeAreaInsets.top + geometry.safeAreaInsets.bottom + imageHeightExtra) * imageHeightFraction
            ZStack {
                Color.clear.contentShape(Rectangle())
                    .gesture(DragGesture().onChanged { value in
                        if dragStart == nil { dragStart = CGSize(width: placement.x, height: placement.y) }
                        guard let dragStart else { return }
                        placement.x = Double(dragStart.width + value.translation.width / max(imageWidth, 1))
                        placement.y = Double(dragStart.height + value.translation.height / max(imageHeight, 1))
                        placement = placement.normalized
                    }.onEnded { _ in dragStart = nil })
                    .simultaneousGesture(MagnifyGesture().onChanged { value in
                        if scaleStart == nil { scaleStart = placement.scale }
                        placement.scale = min(3, max(0.5, (scaleStart ?? 1) * value.magnification))
                    }.onEnded { _ in scaleStart = nil })
                    .accessibilityLabel("封面调整区域，拖动移动，双指缩放")
                VStack(spacing: adaptive.visual(12)) {
                    HStack {
                        Button(action: onCancel) {
                            PageActionSymbol(symbol: "xmark")
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }.accessibilityLabel("取消")
                        Spacer()
                        Text("调整封面").font(.headline)
                            .foregroundStyle(theme == .day ? DaytimePlayerColors.coverPrimaryInk : editorInk)
                        Spacer()
                        Button(action: onSave) {
                            PageActionSymbol(symbol: "checkmark")
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }.accessibilityLabel("保存")
                    }.font(.subheadline.weight(.semibold)).frame(height: 52)
                        .padding(.horizontal, adaptive.visual(14))
                        .modifier(ArtworkEditorPanel(theme: theme, nightBackingOpacity: 0.08))
                    Spacer(minLength: 0)
                    if landscape { landscapeTools } else {
                    VStack(spacing: adaptive.visual(8)) {
                        HStack(spacing: adaptive.visual(8)) {
                            cycleImageButton
                                .frame(maxWidth: .infinity)
                            localImagesButton
                        }
                        HStack(spacing: adaptive.visual(12)) {
                            Image(systemName: "minus.magnifyingglass")
                            Slider(value: $placement.scale, in: 0.5...3)
                                .accessibilityLabel("封面缩放")
                            Text(placement.scale.formatted(.percent.precision(.fractionLength(0))))
                                .font(.caption.monospacedDigit()).frame(width: 44)
                            Image(systemName: "plus.magnifyingglass")
                        }.frame(minHeight: AppLayout.interactionHeight)
                        HStack(spacing: 0) {
                            Button { placement.quarterTurns = (placement.quarterTurns + 3) % 4 } label: {
                                Label("左转", systemImage: "rotate.left")
                                    .frame(maxWidth: .infinity).frame(height: 44).contentShape(Rectangle())
                            }
                            Button { placement = placement.defaultComposition } label: {
                                Text("恢复默认")
                                    .frame(maxWidth: .infinity).frame(height: 44).contentShape(Rectangle())
                            }
                            Button { placement.quarterTurns = (placement.quarterTurns + 1) % 4 } label: {
                                Label("右转", systemImage: "rotate.right")
                                    .frame(maxWidth: .infinity).frame(height: 44).contentShape(Rectangle())
                            }
                        }.font(.subheadline)
                    }.padding(adaptive.visual(14)).modifier(ArtworkEditorPanel(theme: theme, nightBackingOpacity: 0.16))
                    }
                }.padding(.horizontal, adaptive.visual(16)).padding(.top, adaptive.visual(8)).padding(.bottom, adaptive.visual(4))
            }.foregroundStyle(editorInk)
                .tint(editorInk).buttonStyle(.plain)
        }
    }

    private var selectedCharacterName: String {
        (characters.first { $0.id == placement.characterID } ?? characters.first)?.name ?? "角色图"
    }

    private var landscapeTools: some View {
        HStack(spacing: adaptive.visual(12)) {
            cycleImageButton
            localImagesButton
            Slider(value: $placement.scale, in: 0.5...3).accessibilityLabel("封面缩放")
            Text(placement.scale.formatted(.percent.precision(.fractionLength(0))))
                .font(.caption.monospacedDigit()).frame(width: 40)
            Button { placement.quarterTurns = (placement.quarterTurns + 3) % 4 } label: {
                Image(systemName: "rotate.left").frame(width: 44, height: 44)
            }.accessibilityLabel("左转九十度")
            Button { placement = placement.defaultComposition } label: {
                Image(systemName: "arrow.counterclockwise").frame(width: 44, height: 44)
            }.accessibilityLabel("恢复默认")
            Button { placement.quarterTurns = (placement.quarterTurns + 1) % 4 } label: {
                Image(systemName: "rotate.right").frame(width: 44, height: 44)
            }.accessibilityLabel("右转九十度")
        }.padding(.horizontal, adaptive.visual(12)).frame(height: 52)
            .modifier(ArtworkEditorPanel(theme: theme, nightBackingOpacity: 0.16))
    }

    private var cycleImageButton: some View {
        let isCover = placement.selectedSource == .cover
        return Button {
            placement = placement.cyclingImage(characters: characters, hasCover: hasCoverImage)
        } label: {
            sourceLabel(
                placement.selectedSource == .local ? "人物／封面" : (isCover ? "封面图" : selectedCharacterName),
                icon: isCover ? "photo" : "person.crop.rectangle",
                selected: placement.selectedSource != .local
            )
        }.accessibilityHint("切换下一张人物图或封面图")
    }

    private var localImagesButton: some View {
        Button { showsLocalImages = true } label: {
            sourceLabel("作品图片", icon: "photo.on.rectangle", selected: placement.selectedSource == .local)
        }
        .accessibilityAddTraits(placement.selectedSource == .local ? [.isSelected] : [])
        .popover(isPresented: $showsLocalImages) {
            PlayerLocalArtworkPicker(selectedPath: placement.localImagePath, load: loadLocalImages) { choice in
                if placement.localImagePath != choice.path || placement.selectedSource != .local {
                    placement = PlayerArtworkPlacement(source: .local, localImagePath: choice.path)
                }
                showsLocalImages = false
            }
        }
    }

    private func sourceLabel(_ title: String, icon: String, selected: Bool) -> some View {
        HStack(spacing: adaptive.visual(6)) {
            Label(title, systemImage: icon).lineLimit(1)
            if selected { Image(systemName: "checkmark") }
        }
        .font(.subheadline)
        .frame(maxWidth: landscape ? nil : .infinity)
        .padding(.horizontal, landscape ? adaptive.visual(8) : 0)
        .frame(minHeight: 36)
        .background(editorInk.opacity(selected ? 0.16 : 0.04), in: Capsule())
        .frame(minHeight: AppLayout.interactionHeight)
        .contentShape(Rectangle())
    }
}

private struct ArtworkEditorPanel: ViewModifier {
    @Environment(\.appLayout) private var adaptive
    let theme: AppTheme
    let nightBackingOpacity: Double

    @ViewBuilder func body(content: Content) -> some View {
        if theme == .day {
            content.background(.white.opacity(0.72), in: RoundedRectangle(cornerRadius: adaptive.visual(26)))
        } else {
            content.modifier(MiniPlayerGlass(radius: 26, backingOpacity: nightBackingOpacity))
        }
    }
}

private struct PlayerLocalArtworkPicker: View {
    @Environment(\.appLayout) private var adaptive
    let selectedPath: String?
    let load: () async -> [PlayerLocalArtworkChoice]
    let onSelect: (PlayerLocalArtworkChoice) -> Void
    @State private var choices: [PlayerLocalArtworkChoice]?

    var body: some View {
        CompactOptionPopover(rowCount: 0, width: 300, minimumHeight: 380) {
            if let choices {
                if choices.isEmpty {
                    Text("本作暂无本地图片。").padding(adaptive.visual(12))
                } else {
                    WorkArtworkChoices(images: choices.map(\.url), selected: choices.first { $0.path == selectedPath }?.url) { url in
                        if let choice = choices.first(where: { $0.url == url }) { onSelect(choice) }
                    }.padding(adaptive.visual(6))
                }
            } else {
                ProgressView("正在读取作品图片…").padding(adaptive.visual(12))
            }
        }
        .task {
            let images = await load()
            guard !Task.isCancelled else { return }
            choices = images
        }
    }
}
