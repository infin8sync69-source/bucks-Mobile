#if os(iOS)
import UIKit

// Swipe from the left edge to go back. Most screens draw their own top bar and hide the system one (bucksHideNavigationBar), and hiding it
// also switches off iOS's back swipe. This turns the swipe back on for every navigation stack in the app, old and new UI alike.
// It stays off on the root screen (nothing to go back to) and on screens that hide their back button on purpose
// (navigationBarBackButtonHidden: a ride that is searching, under way or being paid, and the Moments screens).
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === interactivePopGestureRecognizer else { return true }
        guard viewControllers.count > 1, transitionCoordinator == nil, let top = topViewController else { return false }
        return !top.navigationItem.hidesBackButton
    }
}
#endif
