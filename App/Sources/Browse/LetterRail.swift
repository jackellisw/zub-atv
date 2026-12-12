import UIKit
import ZenCore

/// The poster grid with an A–Z rail in the margin to its right, shown while the grid is sorted by
/// name. Right from the grid's last column focuses the rail at the focused title's letter; moving
/// up or down the rail scrolls the grid to the first title of each letter as focus lands on it;
/// Select or Left puts focus back on that title. A jump only scrolls: nothing reloads.
final class IndexedGridController: UIViewController {
    let grid: PosterGridController
    private let rail = UIStackView()
    /// Sits between the grid and the rail and hands focus across: to the rail at the focused
    /// title's letter, and back to the title the rail jumped to.
    private let bridge = UIFocusGuide()
    private var index: LetterIndex?
    private var indexedNames: [String]?
    private var buttonsByLetter: [Character: RailLetter] = [:]
    private var lastBridgeLetter: Character?
    /// The title focus goes back to from the rail.
    private var returnTo: Int?
    private var focusOverride: UIFocusEnvironment?
    private var fullWidth: NSLayoutConstraint!
    private var besideRail: NSLayoutConstraint!

    init(grid: PosterGridController) {
        self.grid = grid
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used from a storyboard") }

    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(grid)
        view.addSubview(grid.view)
        grid.didMove(toParent: self)
        rail.axis = .vertical
        rail.alignment = .center
        rail.isHidden = true
        view.addSubview(rail)
        view.addLayoutGuide(bridge)
        bridge.isEnabled = false
        for subview in [grid.view!, rail] { subview.translatesAutoresizingMaskIntoConstraints = false }
        // With the rail, the view reaches into the screen's margin (LibraryGridView lets it): the
        // grid keeps to the safe area and the rail sits in the margin beyond it.
        let safe = view.safeAreaLayoutGuide
        fullWidth = grid.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        besideRail = grid.view.trailingAnchor.constraint(equalTo: safe.trailingAnchor)
        NSLayoutConstraint.activate([
            grid.view.topAnchor.constraint(equalTo: view.topAnchor),
            grid.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            grid.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            fullWidth,
            rail.centerXAnchor.constraint(equalTo: safe.trailingAnchor, constant: 32),
            rail.centerYAnchor.constraint(equalTo: grid.view.centerYAnchor, constant: -20),
            bridge.topAnchor.constraint(equalTo: view.topAnchor),
            bridge.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            bridge.leadingAnchor.constraint(equalTo: grid.view.trailingAnchor),
            bridge.widthAnchor.constraint(equalToConstant: 8),
        ])
    }

    /// Whether the rail is currently showing an index.
    var isIndexed: Bool { indexedNames != nil }

    /// Shows the rail for titles with these sort names, in the grid's order, or hides it for nil.
    func index(_ sortNames: [String]?) {
        guard sortNames != indexedNames else { return }
        loadViewIfNeeded()
        indexedNames = sortNames
        index = sortNames.map(LetterIndex.init(sortNames:))
        returnTo = nil
        lastBridgeLetter = nil
        let letters = index?.letters ?? []
        if letters != rail.arrangedSubviews.compactMap({ ($0 as? RailLetter)?.letter }) {
            for view in rail.arrangedSubviews { view.removeFromSuperview() }
            buttonsByLetter.removeAll(keepingCapacity: true)
            for letter in letters {
                let button = RailLetter(letter)
                button.addAction(UIAction { [weak self] _ in self?.returnToGrid() }, for: .primaryActionTriggered)
                rail.addArrangedSubview(button)
                buttonsByLetter[letter] = button
            }
        }
        rail.isHidden = letters.isEmpty
        bridge.isEnabled = !letters.isEmpty
        fullWidth.isActive = letters.isEmpty
        besideRail.isActive = !letters.isEmpty
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        focusOverride.map { [$0] } ?? [grid.collectionView]
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        guard let index else { return }
        if let letter = context.nextFocusedItem as? RailLetter {
            if context.previouslyFocusedItem is RailLetter {
                jump(to: letter.letter)
            } else if let cell = context.previouslyFocusedItem as? UICollectionViewCell {
                returnTo = grid.collectionView.indexPath(for: cell)?.item
            }
            bridge.preferredFocusEnvironments = returnTo.flatMap(cell(at:)).map { [$0] } ?? [grid.collectionView]
        } else if let cell = context.nextFocusedItem as? UICollectionViewCell,
                  let item = grid.collectionView.indexPath(for: cell)?.item {
            if context.previouslyFocusedItem is RailLetter, let target = returnTo, item != target {
                // The grid can hand the bridge's cell to another title before Left; go on to the right one.
                DispatchQueue.main.async { [weak self] in self?.returnToGrid(target) }
                return
            }
            returnTo = nil
            let letter = index.letter(at: item)
            if letter != lastBridgeLetter {
                lastBridgeLetter = letter
                bridge.preferredFocusEnvironments = letter.flatMap { buttonsByLetter[$0] }.map { [$0] } ?? []
            }
        }
    }

    /// Scrolls the grid so the first title under `letter` heads it.
    private func jump(to letter: Character) {
        guard let first = index?.firstIndex(of: letter) else { return }
        grid.collectionView.scrollToItem(at: IndexPath(item: first, section: 0), at: .top, animated: false)
        returnTo = first
    }

    /// Focuses the title at `item`, by default the one the rail jumped to.
    private func returnToGrid(_ item: Int? = nil) {
        guard let item = item ?? returnTo else { return }
        var target = cell(at: item)
        if target == nil {
            grid.collectionView.layoutIfNeeded()
            target = cell(at: item)
        }
        guard let target else { return }
        focusOverride = target
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
        focusOverride = nil
    }

    private func cell(at item: Int) -> UICollectionViewCell? {
        grid.collectionView.cellForItem(at: IndexPath(item: item, section: 0))
    }
}

/// One letter on the rail: dim at rest, a white pill under focus.
private final class RailLetter: UIButton {
    let letter: Character

    init(_ letter: Character) {
        self.letter = letter
        super.init(frame: .zero)
        setTitle(String(letter), for: .normal)
        titleLabel?.font = .systemFont(ofSize: 22, weight: .semibold)
        layer.cornerRadius = 16
        layer.cornerCurve = .continuous
        accessibilityIdentifier = "rail.\(letter)"
        restyle(focused: false)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 48),
            heightAnchor.constraint(equalToConstant: 32),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used from a storyboard") }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        let focused = isFocused
        coordinator.addCoordinatedAnimations { self.restyle(focused: focused) }
    }

    private func restyle(focused: Bool) {
        setTitleColor(focused ? .black : UIColor.white.withAlphaComponent(0.6), for: .normal)
        backgroundColor = focused ? .white : .clear
        transform = focused ? CGAffineTransform(scaleX: 1.25, y: 1.25) : .identity
    }
}
