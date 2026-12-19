import Foundation
import SussurroCore
import UIKit

private final class EmojiGridCell: UICollectionViewCell {
    static let reuseIdentifier = "EmojiCell"

    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.frame = contentView.bounds
        label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        label.textAlignment = .center
        label.font = .systemFont(ofSize: 30)
        isAccessibilityElement = true
        accessibilityTraits = .button
        contentView.addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(emoji: String) {
        label.text = emoji
        accessibilityLabel = emoji
    }
}

/// Manages the lazily constructed emoji collection grid, whole-row snapping,
/// category selection toolbar, and recent-emoji persistence for `KeyboardViewController`.
@MainActor
final class KeyboardEmojiController: NSObject, UICollectionViewDataSource, UICollectionViewDelegate {
    var containerView: UIView?
    private var collectionView: UICollectionView?
    private var toolbar: UIStackView?
    private var groupButtons: [UIButton] = []
    private var visibleEmojis: [String] = []
    private var currentPalette: SussurroKeyboardPalette?

    var onBackToLetters: (() -> Void)?
    var onDelete: (() -> Void)?
    var onSelectEmoji: ((String) -> Void)?
    var recentEmojisProvider: (() -> [String])?

    func ensureContainer(
        in hostView: UIView,
        below overlayHost: UIView,
        uiLanguage: AppUILanguage,
        globeTarget: AnyObject?,
        globeAction: Selector?,
        palette: SussurroKeyboardPalette,
        recentEmojis: [String],
        layoutCallback: () -> Void
    ) -> UIView {
        if let containerView {
            return containerView
        }
        currentPalette = palette
        let container = UIView()
        let flow = UICollectionViewFlowLayout()
        flow.minimumInteritemSpacing = 0
        flow.minimumLineSpacing = 0
        let collection = UICollectionView(frame: .zero, collectionViewLayout: flow)
        collection.backgroundColor = .clear
        collection.contentInsetAdjustmentBehavior = .never
        collection.topEdgeEffect.isHidden = true
        collection.bottomEdgeEffect.isHidden = true
        collection.showsVerticalScrollIndicator = false
        collection.dataSource = self
        collection.delegate = self
        collection.register(EmojiGridCell.self, forCellWithReuseIdentifier: EmojiGridCell.reuseIdentifier)
        container.addSubview(collection)

        let stack = UIStackView()
        stack.distribution = .fillEqually
        stack.tintColor = palette.textBase
        container.addSubview(stack)
        let pt = uiLanguage.resolvedIsPortuguese

        let abcButton = UIButton(type: .system)
        abcButton.setTitle("ABC", for: .normal)
        abcButton.titleLabel?.font = .systemFont(ofSize: 16, weight: .medium)
        abcButton.titleLabel?.adjustsFontSizeToFitWidth = true
        abcButton.accessibilityLabel = pt ? "Voltar às letras" : "Back to letters"
        abcButton.addAction(UIAction { [weak self] _ in
            self?.onBackToLetters?()
        }, for: .touchUpInside)
        stack.addArrangedSubview(abcButton)

        if let globeTarget, let globeAction {
            let globe = UIButton(type: .system)
            globe.setImage(UIImage(systemName: "globe"), for: .normal)
            globe.accessibilityLabel = pt ? "Mudar teclado" : "Switch keyboard"
            globe.addTarget(globeTarget, action: globeAction, for: .allTouchEvents)
            stack.addArrangedSubview(globe)
        }

        for group in KeyboardLayoutEngine.EmojiGroup.allCases {
            let (symbol, name) = switch group {
            case .all: ("clock", pt ? "Recentes e todos" : "Recents and all")
            case .faces: ("face.smiling", pt ? "Rostos" : "Faces")
            case .gestures: ("hand.wave", pt ? "Gestos" : "Gestures")
            case .symbols: ("heart", pt ? "Símbolos e objetos" : "Symbols and objects")
            }
            // System buttons invert selected images on top of our selection fill.
            let button = UIButton(type: .custom)
            button.setImage(UIImage(systemName: symbol)?.withRenderingMode(.alwaysTemplate), for: .normal)
            button.accessibilityLabel = name
            button.layer.cornerRadius = 9
            button.addAction(UIAction { [weak self, weak button] _ in
                guard let self else { return }
                self.selectGroup(
                    group,
                    button: button,
                    palette: self.currentPalette ?? palette,
                    recentEmojis: self.recentEmojisProvider?() ?? recentEmojis
                )
            }, for: .touchUpInside)
            groupButtons.append(button)
            stack.addArrangedSubview(button)
        }

        let deleteButton = UIButton(type: .system)
        deleteButton.setImage(UIImage(systemName: "delete.left"), for: .normal)
        deleteButton.accessibilityIdentifier = "emoji.delete"
        deleteButton.addAction(UIAction { [weak self] _ in
            self?.onDelete?()
        }, for: .touchUpInside)
        deleteButton.accessibilityLabel = pt ? "Apagar" : "Delete"
        stack.addArrangedSubview(deleteButton)

        container.isHidden = true
        hostView.insertSubview(container, belowSubview: overlayHost)
        (hostView as? KeyboardInputView)?.noteMountedSubview(container)

        containerView = container
        collectionView = collection
        toolbar = stack
        selectGroup(.all, button: groupButtons.first, palette: palette, recentEmojis: recentEmojis)
        layoutCallback()
        return container
    }

    func selectGroup(
        _ group: KeyboardLayoutEngine.EmojiGroup,
        button: UIButton?,
        palette: SussurroKeyboardPalette,
        recentEmojis: [String]
    ) {
        for item in groupButtons {
            item.isSelected = item === button
            item.backgroundColor = item.isSelected ? palette.selectionFill : .clear
        }
        // Freeze the order while typing so repeated taps insert the same emoji.
        visibleEmojis = group.orderedItems(recents: recentEmojis)
        collectionView?.reloadData()
        collectionView?.setContentOffset(.zero, animated: false)
    }

    func layout(in keyArea: CGRect, metrics: KeyboardMetrics) {
        guard let containerView, let collectionView, let toolbar else { return }
        containerView.frame = keyArea
        let bottom = max(0, keyArea.height - 44 - metrics.keysBottom)
        let width = max(0, keyArea.width - 2 * metrics.side)
        let grid = KeyboardLayoutEngine.emojiGrid(width: width, height: bottom, isPad: metrics.isPad)
        let frame = CGRect(
            x: metrics.side,
            y: floor((bottom - grid.height) / 2),
            width: width,
            height: grid.height
        )
        if let flow = collectionView.collectionViewLayout as? UICollectionViewFlowLayout,
           flow.itemSize != grid.cell || collectionView.frame != frame {
            collectionView.frame = frame
            flow.itemSize = grid.cell
            flow.invalidateLayout()
            collectionView.setContentOffset(.zero, animated: false)
        }
        toolbar.frame = CGRect(x: metrics.side, y: bottom, width: width, height: 44)
    }

    func apply(palette: SussurroKeyboardPalette) {
        currentPalette = palette
        toolbar?.tintColor = palette.textBase
        for button in groupButtons where button.isSelected {
            button.backgroundColor = palette.selectionFill
        }
    }

    func tearDown() {
        collectionView?.dataSource = nil
        collectionView?.delegate = nil
        containerView?.removeFromSuperview()
        containerView = nil
        collectionView = nil
        toolbar = nil
        groupButtons.removeAll()
        visibleEmojis.removeAll()
    }

    func scrollViewWillEndDragging(
        _ scrollView: UIScrollView,
        withVelocity velocity: CGPoint,
        targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        guard let flow = collectionView?.collectionViewLayout as? UICollectionViewFlowLayout else { return }
        let row = flow.itemSize.height
        let end = max(0, scrollView.contentSize.height - scrollView.bounds.height)
        targetContentOffset.pointee.y = min(end, max(0, (targetContentOffset.pointee.y / row).rounded() * row))
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        visibleEmojis.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: EmojiGridCell.reuseIdentifier,
            for: indexPath
        ) as? EmojiGridCell else {
            return collectionView.dequeueReusableCell(withReuseIdentifier: EmojiGridCell.reuseIdentifier, for: indexPath)
        }
        cell.configure(emoji: visibleEmojis[indexPath.item])
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard visibleEmojis.indices.contains(indexPath.item) else { return }
        let emoji = visibleEmojis[indexPath.item]
        collectionView.deselectItem(at: indexPath, animated: false)
        onSelectEmoji?(emoji)
    }
}
