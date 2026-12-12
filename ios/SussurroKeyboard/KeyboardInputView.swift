import UIKit

/// Transparent keyboard root so iOS 26/27 renders the native Liquid Glass platter behind the keys.
/// Adopting `UIInputViewAudioFeedback` lets `UIDevice.current.playInputClick()` honor the
/// system "Keyboard Clicks" setting when Full Access is allowed.
/// Tracks Sussurro-owned subviews weakly so `unmountMountedViews()` removes only our subviews
/// and never touches internal views UIKit places inside `UIInputView`.
final class KeyboardInputView: UIInputView, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }

    var onAppearanceChange: (() -> Void)?

    private struct WeakView {
        weak var view: UIView?
    }

    private var mountedViews: [WeakView] = []

    override init(frame: CGRect, inputViewStyle: UIInputView.Style) {
        super.init(frame: frame, inputViewStyle: inputViewStyle)
        backgroundColor = .clear
        isOpaque = false
        registerForTraitChanges(
            [UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self,
             UITraitLegibilityWeight.self, UITraitPreferredContentSizeCategory.self]
        ) { (input: KeyboardInputView, _) in
            input.onAppearanceChange?()
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(transparencyChanged),
            name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil
        )
    }

    @objc private func transparencyChanged() {
        onAppearanceChange?()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func noteMountedSubview(_ subview: UIView) {
        mountedViews.removeAll { $0.view == nil || $0.view === subview }
        mountedViews.append(WeakView(view: subview))
    }

    func unmountMountedViews() {
        for entry in mountedViews {
            entry.view?.removeFromSuperview()
        }
        mountedViews.removeAll()
    }
}
