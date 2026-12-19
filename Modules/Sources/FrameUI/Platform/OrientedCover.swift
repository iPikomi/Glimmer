import SwiftUI
import UIKit

/// Closes the page shown by `orientedCover`.
public struct CloseCoverAction {
    let action: () -> Void
    public func callAsFunction() { action() }
}

extension EnvironmentValues {
    /// Set inside a page shown by `orientedCover`.
    @Entry public var closeCover: CloseCoverAction?
}

public extension View {
    /// Like `fullScreenCover`, but the page can be held in other orientations than the page
    /// under it. The screen turns to `orientations` as part of the page fading in. On the way out
    /// the page turns back upright first and then fades, so the page under it never turns.
    /// Close it from inside with the `closeCover` environment action; setting `item` to nil from
    /// behind the cover may not be noticed until the page under it is back on screen.
    func orientedCover<Item: Identifiable, Content: View>(
        item: Binding<Item?>, orientations: UIInterfaceOrientationMask = .landscape,
        @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        background(OrientedCoverPresenter(item: item, orientations: orientations, content: content))
    }

    func orientedCover<Content: View>(
        isPresented: Binding<Bool>, orientations: UIInterfaceOrientationMask = .landscape,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        let item = Binding<CoverToken?> {
            isPresented.wrappedValue ? CoverToken() : nil
        } set: {
            if $0 == nil { isPresented.wrappedValue = false }
        }
        return orientedCover(item: item, orientations: orientations) { _ in content() }
    }
}

private struct CoverToken: Identifiable {
    var id: Int { 0 }
}

private struct OrientedCoverPresenter<Item: Identifiable, Content: View>: UIViewControllerRepresentable {
    @Binding var item: Item?
    let orientations: UIInterfaceOrientationMask
    let content: (Item) -> Content

    func makeUIViewController(context: Context) -> CoverAnchor { CoverAnchor() }

    func updateUIViewController(_ anchor: CoverAnchor, context: Context) {
        guard let item else { return anchor.hide() }
        let binding = $item
        // Hides the cover itself as well: the page under a full screen cover is out of the
        // window, so SwiftUI does not update it and clearing the item alone reaches nobody.
        let close = CloseCoverAction { [weak anchor] in
            binding.wrappedValue = nil
            anchor?.hide()
        }
        let page = CoverRoot(page: AnyView(content(item).id(item.id)), environment: context.environment, close: close)
        anchor.show(AnyView(page), orientations: orientations)
    }

    static func dismantleUIViewController(_ anchor: CoverAnchor, coordinator: ()) {
        anchor.hide()
    }
}

/// The cover's page with the environment of the view that shows it, as `fullScreenCover`
/// would pass it on. Size classes stay the cover's own: they change when it turns sideways.
private struct CoverRoot: View {
    let page: AnyView
    let environment: EnvironmentValues
    let close: CloseCoverAction

    var body: some View {
        let environment = environment
        page
            .environment(\.closeCover, close)
            .transformEnvironment(\.self) { own in
                var passed = environment
                passed.horizontalSizeClass = own.horizontalSizeClass
                passed.verticalSizeClass = own.verticalSizeClass
                own = passed
            }
    }
}

/// An invisible controller in the presenting view's place, which presents and dismisses the cover.
final class CoverAnchor: UIViewController {
    private var shown: OrientedHostingController?
    /// The cover on its way out; another one waits until it is gone.
    private var closing: OrientedHostingController?
    private var pending: (() -> Void)?

    override func loadView() {
        view = UIView()
        view.isUserInteractionEnabled = false
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard closing == nil else { return }
        let run = pending
        pending = nil
        run?()
    }

    func show(_ page: AnyView, orientations: UIInterfaceOrientationMask) {
        if let shown {
            shown.rootView = page
            return
        }
        guard closing == nil, viewIfLoaded?.window != nil else {
            pending = { [weak self] in self?.show(page, orientations: orientations) }
            return
        }
        // A cover that just left may still be holding the app upright.
        OrientationLock.allowCover()
        let controller = OrientedHostingController(rootView: page)
        controller.orientations = UIDevice.current.userInterfaceIdiom == .phone ? orientations : OrientationLock.standard
        controller.modalPresentationStyle = .fullScreen
        controller.modalTransitionStyle = .crossDissolve
        controller.view.backgroundColor = .black
        var presenter: UIViewController = self
        while let next = presenter.presentedViewController, !next.isBeingDismissed { presenter = next }
        shown = controller
        OrientationLock.cover = controller
        presenter.present(controller, animated: true)
    }

    func hide() {
        pending = nil
        guard let shown else { return }
        self.shown = nil
        closing = shown
        OrientationLock.cover = nil
        OrientationLock.holdUpright()
        // Turn first, then leave. Turning as part of the dismissal races the system's own
        // orientation update, which swings the page underneath sideways and back again.
        shown.turnUpright { [weak self] in
            let done = {
                OrientationLock.releaseWhenUpright()
                guard let self else { return }
                self.closing = nil
                let run = self.pending
                self.pending = nil
                run?()
            }
            guard let presenter = shown.presentingViewController else { return done() }
            presenter.dismiss(animated: true, completion: done)
        }
    }
}

/// The cover's own controller: it answers the system with the orientations the page asks for.
final class OrientedHostingController: UIHostingController<AnyView> {
    var orientations: UIInterfaceOrientationMask = .landscape

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { orientations }

    private var whenUpright: (() -> Void)?

    /// Turns the page upright with the system's own animation, then runs `completion`; at once
    /// when it already is upright.
    func turnUpright(_ completion: @escaping () -> Void) {
        orientations = .portrait
        guard let scene = view.window?.windowScene, scene.effectiveGeometry.interfaceOrientation.isLandscape else {
            return completion()
        }
        whenUpright = completion
        setNeedsUpdateOfSupportedInterfaceOrientations()
        // Close all the same if the system never turns the page.
        Task {
            try? await Task.sleep(for: .seconds(1))
            finishTurn()
        }
    }

    private func finishTurn() {
        let run = whenUpright
        whenUpright = nil
        run?()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        guard whenUpright != nil, size.height > size.width else { return }
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in self?.finishTurn() }
    }

    /// Landscape with the home indicator on the right, unless the phone is already held the other way.
    override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation {
        guard orientations.contains(.landscapeRight) || orientations.contains(.landscapeLeft) else { return .portrait }
        // The device and the interface name sideways the opposite way round.
        if UIDevice.current.orientation == .landscapeRight, orientations.contains(.landscapeLeft) { return .landscapeLeft }
        return orientations.contains(.landscapeRight) ? .landscapeRight : .landscapeLeft
    }
}
