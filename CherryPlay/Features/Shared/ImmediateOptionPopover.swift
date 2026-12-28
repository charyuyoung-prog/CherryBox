import SwiftUI

/// 与排序菜单使用同一系统弹出层；此入口不带箭头，沿用系统轻量弹出与收起动画。
struct ImmediateOptionPopover<Content: View>: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    let size: CGSize
    @ViewBuilder var content: () -> Content
    @Environment(\.appLayout) private var layout
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @ScaledMetric(relativeTo: .subheadline) private var dynamicScale: CGFloat = 1
    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }
    func makeCoordinator() -> Coordinator { Coordinator(isPresented: $isPresented) }
    func updateUIViewController(_ controller: UIViewController, context: Context) {
        context.coordinator.isPresented = $isPresented
        if !isPresented {
            if let presented = context.coordinator.host {
                presented.dismiss(animated: true)
                context.coordinator.host = nil
            }
            return
        }
        let root = HostedContent(content: content(), layout: layout, typeSize: typeSize)
        let preferredSize = CGSize(width: layout.popoverWidth(size.width, accessibility: typeSize.isAccessibilitySize),
                                   height: layout.popoverHeight(size.height * max(1, dynamicScale),
                                                                compactHeight: verticalSizeClass == .compact))
        if let host = context.coordinator.host {
            host.rootView = root
            host.preferredContentSize = preferredSize
            return
        }
        let host = UIHostingController(rootView: root)
        host.view.backgroundColor = .clear
        host.modalPresentationStyle = .popover
        host.preferredContentSize = preferredSize
        guard let popover = host.popoverPresentationController else { return }
        popover.sourceView = controller.view
        popover.sourceRect = controller.view.bounds
        popover.permittedArrowDirections = []
        popover.delegate = context.coordinator
        context.coordinator.host = host
        // 等待按钮的控制器进入视图树，避免首次显示时尚无父控制器。
        DispatchQueue.main.async { [weak controller, weak host] in
            guard let controller, let host, context.coordinator.isPresented.wrappedValue else { return }
            guard let window = controller.view.window else {
                context.coordinator.host = nil
                return
            }
            controller.view.layoutIfNeeded()
            host.popoverPresentationController?.sourceView = window
            host.popoverPresentationController?.sourceRect = controller.view.convert(controller.view.bounds, to: window)
            controller.present(host, animated: true)
        }
    }
    struct HostedContent: View {
        let content: Content
        let layout: AppLayout.Metrics
        let typeSize: DynamicTypeSize

        var body: some View {
            content.environment(\.appLayout, layout).environment(\.dynamicTypeSize, typeSize)
        }
    }

    final class Coordinator: NSObject, UIPopoverPresentationControllerDelegate {
        var isPresented: Binding<Bool>
        var host: UIHostingController<HostedContent>?
        init(isPresented: Binding<Bool>) { self.isPresented = isPresented }
        func adaptivePresentationStyle(for controller: UIPresentationController) -> UIModalPresentationStyle { .none }
        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            host = nil
            isPresented.wrappedValue = false
        }
    }
}
