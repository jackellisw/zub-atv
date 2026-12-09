import SwiftUI
import UIKit
import ZenCache
import ZenCore
import ZenLook

/// A library's items in a UICollectionView, as posters, landscape cards or a list.
/// On the simulator, SwiftUI's LazyVGrid was late on about one frame in eight while
/// focus scrolled 425 posters, even with plain coloured cells; this grid is late on
/// about one in a thousand (scripts/perf-ui.sh).
struct PosterGrid: UIViewControllerRepresentable {
    let items: [MediaItem]
    let artwork: ArtworkCache
    let look: GridLook
    let accessibilityID: String
    /// Shows the A–Z rail, for items sorted by name.
    var indexed = false
    let select: (MediaItem) -> Void

    func makeUIViewController(context: Context) -> IndexedGridController {
        IndexedGridController(grid: PosterGridController(artwork: artwork, look: look, accessibilityID: accessibilityID))
    }

    func updateUIViewController(_ controller: IndexedGridController, context: Context) {
        let grid = controller.grid
        grid.select = select
        // A disabled grid (the Look editor's preview) takes no focus.
        grid.isFocusable = context.environment.isEnabled
        grid.apply(look)
        grid.show(items)
        controller.index(indexed ? items.map(\.sortName) : nil)
    }
}

/// What a preset decides about one library's grid, and the sizes that follow from it.
/// The grid is 1720 points wide inside tvOS's safe area.
struct GridLook: Equatable {
    var style: GridStyle
    var size: PosterSize
    var showsTitles: Bool
    var accent: Accent

    init(_ look: Preset, library: Library) {
        style = look.grids.style(for: library)
        size = look.posterSize
        showsTitles = look.captions != .hidden
        accent = look.accent
    }

    var columns: Int {
        switch (style, size) {
        case (.poster, .small): 8
        case (.poster, .medium): 6
        case (.poster, .large): 5
        case (.landscape, .small): 5
        case (.landscape, .medium): 4
        case (.landscape, .large): 3
        case (.list, _): 1
        }
    }

    var columnSpacing: CGFloat {
        switch (style, size) {
        case (.poster, .small): 40
        case (.poster, .medium): 56
        case (.poster, .large): 60
        case (.landscape, .small): 40
        case (.landscape, .medium): 48
        case (.landscape, .large): 56
        case (.list, _): 0
        }
    }

    var rowSpacing: CGFloat { style == .list ? 20 : 48 }

    /// Points wide of the artwork in each cell.
    var artworkWidth: CGFloat {
        switch style {
        case .poster, .landscape: (1720 - columnSpacing * CGFloat(columns - 1)) / CGFloat(columns)
        case .list:
            switch size {
            case .small: 80
            case .medium: 110
            case .large: 140
            }
        }
    }

    /// Height over width of the artwork.
    var aspect: CGFloat { style == .landscape ? 9 / 16 : 1.5 }

    var cellHeight: CGFloat {
        let artwork = artworkWidth * aspect
        switch style {
        case .poster, .landscape: return artwork + (showsTitles ? 50 : 0)
        case .list: return artwork + 32
        }
    }

    func artwork(for item: MediaItem) -> ImageRef? {
        style == .landscape ? item.landscapeRef : item.posterRef
    }

    @MainActor var layout: UICollectionViewCompositionalLayout {
        let card = NSCollectionLayoutItem(layoutSize: .init(
            widthDimension: style == .list ? .fractionalWidth(1) : .absolute(artworkWidth),
            heightDimension: .absolute(cellHeight)
        ))
        let row = NSCollectionLayoutGroup.horizontal(
            layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(cellHeight)),
            repeatingSubitem: card, count: columns
        )
        row.interItemSpacing = .fixed(columnSpacing)
        let section = NSCollectionLayoutSection(group: row)
        section.interGroupSpacing = rowSpacing
        section.contentInsets = .init(top: 36, leading: 0, bottom: 80, trailing: 0)
        return UICollectionViewCompositionalLayout(section: section)
    }
}

final class PosterGridController: UICollectionViewController, UICollectionViewDataSourcePrefetching {
    static let cornerRadius: CGFloat = 12

    var select: (MediaItem) -> Void = { _ in }
    var isFocusable = true
    private let artwork: ArtworkCache
    private var look: GridLook
    private var items: [ItemID: MediaItem] = [:]
    private var order: [ItemID] = []
    private var dataSource: UICollectionViewDiffableDataSource<Int, ItemID>!
    private var settle: DispatchWorkItem?
    /// Artwork fetched ahead of the cells that will show it, until they have been on
    /// screen and left, or the grid calls the prefetch off.
    private var prefetching: [ItemID: Task<Void, Never>] = [:]

    private var rendition: ArtworkRendition {
        let scale = traitCollection.displayScale
        return ArtworkRendition(
            width: Int(look.artworkWidth * scale), cornerRadius: Int(Self.cornerRadius * scale),
            size: CGSize(width: look.artworkWidth, height: look.artworkWidth * look.aspect)
        )
    }

    init(artwork: ArtworkCache, look: GridLook, accessibilityID: String) {
        self.artwork = artwork
        self.look = look
        super.init(collectionViewLayout: look.layout)
        collectionView.accessibilityIdentifier = accessibilityID
    }

    required init?(coder: NSCoder) { fatalError("not used from a storyboard") }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.backgroundColor = .clear
        collectionView.prefetchDataSource = self
        collectionView.remembersLastFocusedIndexPath = true
        let card = UICollectionView.CellRegistration<PosterCell, ItemID> { [weak self] cell, _, id in
            guard let self, let item = items[id] else { return }
            cell.show(item, ref: look.artwork(for: item), artwork: artwork, rendition: rendition, look: look)
        }
        let row = UICollectionView.CellRegistration<ListCell, ItemID> { [weak self] cell, _, id in
            guard let self, let item = items[id] else { return }
            cell.show(item, artwork: artwork, rendition: rendition, look: look)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { [weak self] collectionView, indexPath, id in
            self?.look.style == .list
                ? collectionView.dequeueConfiguredReusableCell(using: row, for: indexPath, item: id)
                : collectionView.dequeueConfiguredReusableCell(using: card, for: indexPath, item: id)
        }
    }

    /// Lays the same items out again for a new look; nothing is fetched.
    func apply(_ newLook: GridLook) {
        guard newLook != look else { return }
        look = newLook
        collectionView.setCollectionViewLayout(newLook.layout, animated: false)
        var snapshot = dataSource.snapshot()
        snapshot.reloadItems(snapshot.itemIdentifiers)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    /// Shows `newItems` in their order. Cells whose item changed (watched state,
    /// artwork) are refilled in place; a new order starts again from the top.
    func show(_ newItems: [MediaItem]) {
        let newOrder = newItems.map(\.id)
        let changed = newItems.filter { item in items[item.id].map { $0 != item } ?? false }.map(\.id)
        guard newOrder != order || !changed.isEmpty else { return }
        let reordered = !order.isEmpty && newOrder != order && Set(newOrder) == Set(order)
        items = Dictionary(uniqueKeysWithValues: newItems.map { ($0.id, $0) })
        order = newOrder
        var snapshot = NSDiffableDataSourceSnapshot<Int, ItemID>()
        snapshot.appendSections([0])
        snapshot.appendItems(newOrder)
        snapshot.reconfigureItems(changed)
        dataSource.apply(snapshot, animatingDifferences: false)
        if reordered, !newOrder.isEmpty {
            collectionView.scrollToItem(at: IndexPath(item: 0, section: 0), at: .top, animated: false)
        }
    }

    override func collectionView(_ collectionView: UICollectionView, canFocusItemAt indexPath: IndexPath) -> Bool {
        isFocusable
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let id = dataSource.itemIdentifier(for: indexPath), let item = items[id] else { return }
        select(item)
    }

    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        let rendition = rendition
        for id in indexPaths.compactMap(dataSource.itemIdentifier(for:)) where prefetching[id] == nil {
            guard let ref = items[id].flatMap(look.artwork(for:)),
                  artwork.cachedImage(ref, width: rendition.width, cornerRadius: rendition.cornerRadius) == nil
            else { continue }
            prefetching[id] = Task { [artwork] in
                _ = try? await artwork.image(ref, width: rendition.width, cornerRadius: rendition.cornerRadius, priority: .prefetch)
            }
        }
    }

    func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        for id in indexPaths.compactMap(dataSource.itemIdentifier(for:)) {
            prefetching.removeValue(forKey: id)?.cancel()
        }
    }

    override func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        (cell as? ArtworkCell)?.loader.resume()
    }

    /// A cell that scrolled away stops loading, so what is on screen loads first.
    override func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        (cell as? ArtworkCell)?.loader.pause()
        if let id = dataSource.itemIdentifier(for: indexPath) { prefetching.removeValue(forKey: id)?.cancel() }
    }

    override func scrollViewDidScroll(_ scrollView: UIScrollView) {
        ArtworkClock.shared?.scrolled { [weak collectionView] in
            collectionView?.visibleCells.count { !(($0 as? ArtworkCell)?.loader.showsArtwork ?? true) } ?? 0
        }
        guard let monitor = FrameMonitor.shared else { return }
        monitor.scrolling = true
        monitor.scrolled(to: scrollView.contentOffset.y)
        settle?.cancel()
        let done = DispatchWorkItem { monitor.scrolling = false }
        settle = done
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: done)
    }
}

@MainActor
private protocol ArtworkCell {
    var loader: ArtworkLoader { get }
}

/// The pixel size a grid decodes artwork at, and the point size it draws it.
struct ArtworkRendition: Equatable {
    var width: Int
    var cornerRadius: Int
    var size: CGSize
}

/// Loads artwork into an image view: a memory hit at once, otherwise a rounded
/// placeholder the shape of the artwork until the decode lands.
@MainActor
private final class ArtworkLoader {
    private let view: UIImageView
    private var ref: ImageRef?
    private var rendition: ArtworkRendition?
    private var artwork: ArtworkCache?
    private var loading: Task<Void, Never>?
    /// The artwork is on screen, or there is none to show.
    private(set) var showsArtwork = false

    init(_ view: UIImageView) { self.view = view }

    func load(_ ref: ImageRef?, artwork: ArtworkCache, rendition: ArtworkRendition) {
        guard ref != self.ref || rendition != self.rendition else { return }
        self.ref = ref
        self.rendition = rendition
        self.artwork = artwork
        pause()
        let placeholder = Self.placeholder(rendition.size)
        view.image = ref.flatMap { artwork.cachedImage($0, width: rendition.width, cornerRadius: rendition.cornerRadius) }
            .map { UIImage(cgImage: $0) } ?? placeholder
        showsArtwork = view.image !== placeholder || ref == nil
        resume()
    }

    /// Fetches the artwork unless it is showing or on its way.
    func resume() {
        guard !showsArtwork, loading == nil, let ref, let rendition, let artwork else { return }
        loading = Task { [weak self] in
            guard let decoded = try? await artwork.image(ref, width: rendition.width, cornerRadius: rendition.cornerRadius),
                  let self, self.ref == ref
            else { return }
            view.image = UIImage(cgImage: decoded)
            showsArtwork = true
            ArtworkClock.shared?.cellShowedImage()
        }
    }

    /// Stops a load in flight; `resume` starts it again.
    func pause() {
        loading?.cancel()
        loading = nil
    }

    private static var placeholders: [String: UIImage] = [:]

    /// A rounded, faint card the size of the artwork.
    private static func placeholder(_ size: CGSize) -> UIImage {
        let key = "\(size.width)x\(size.height)"
        if let image = placeholders[key] { return image }
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            UIColor.white.withAlphaComponent(0.08).setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: PosterGridController.cornerRadius).fill()
        }
        placeholders[key] = image
        return image
    }
}

/// tvOS's standard poster, or a 16:9 card: the image lifts and tilts with the cell's
/// focus, and the title, pinned under the image's focused frame, moves out of its way.
/// The corners are cut into the pixels by ArtworkCache, because clipping the view would
/// clip the lift. Measured on the simulator: TVPosterView, or masksFocusEffectToContents
/// on these rounded images, each made scrolling late on several times more frames.
final class PosterCell: UICollectionViewCell, ArtworkCell {
    private let image = UIImageView()
    private let title = UILabel()
    private let watched = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
    private let progress = UIProgressView(progressViewStyle: .default)
    fileprivate lazy var loader = ArtworkLoader(image)
    private var aspect: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button

        image.adjustsImageWhenAncestorFocused = true
        image.contentMode = .scaleAspectFill
        title.font = .systemFont(ofSize: 24, weight: .medium)
        title.textColor = Self.titleColor(focused: false)
        watched.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 30)
            .applying(UIImage.SymbolConfiguration(paletteColors: [.black, .white]))
        progress.trackTintColor = UIColor.black.withAlphaComponent(0.45)

        let overlay = image.overlayContentView
        for view in [image, title, watched, progress] { view.translatesAutoresizingMaskIntoConstraints = false }
        contentView.addSubview(image)
        contentView.addSubview(title)
        overlay.addSubview(watched)
        overlay.addSubview(progress)
        aspect = image.heightAnchor.constraint(equalTo: image.widthAnchor, multiplier: 1.5)
        NSLayoutConstraint.activate([
            image.topAnchor.constraint(equalTo: contentView.topAnchor),
            image.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            image.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            aspect,
            title.topAnchor.constraint(equalTo: image.focusedFrameGuide.bottomAnchor, constant: 10),
            title.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            title.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            watched.topAnchor.constraint(equalTo: overlay.topAnchor, constant: 12),
            watched.trailingAnchor.constraint(equalTo: overlay.trailingAnchor, constant: -12),
            progress.leadingAnchor.constraint(equalTo: overlay.leadingAnchor, constant: 12),
            progress.trailingAnchor.constraint(equalTo: overlay.trailingAnchor, constant: -12),
            progress.bottomAnchor.constraint(equalTo: overlay.bottomAnchor, constant: -12),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used from a storyboard") }

    private static func titleColor(focused: Bool) -> UIColor {
        focused ? .white : UIColor.white.withAlphaComponent(0.6)
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        let color = Self.titleColor(focused: isFocused)
        coordinator.addCoordinatedAnimations { self.title.textColor = color }
    }

    func show(_ item: MediaItem, ref: ImageRef?, artwork: ArtworkCache, rendition: ArtworkRendition, look: GridLook) {
        title.text = item.name
        title.isHidden = !look.showsTitles
        accessibilityLabel = item.name
        watched.isHidden = !item.userData.played
        progress.isHidden = item.progress == nil
        progress.progress = Float(item.progress ?? 0)
        progress.progressTintColor = look.accent.uiColor
        if aspect.multiplier != look.aspect {
            aspect.isActive = false
            aspect = image.heightAnchor.constraint(equalTo: image.widthAnchor, multiplier: look.aspect)
            aspect.isActive = true
        }
        // A landscape card falls back to a poster when the item has no wide artwork;
        // only then is the view clipped, since the poster is taller than the card.
        image.clipsToBounds = look.style == .landscape && ref?.kind == .primary && item.kind != .episode
        loader.load(ref, artwork: artwork, rendition: rendition)
    }
}

/// A row in the list style: poster, title, facts and overview. Focus brightens the row; it does
/// not grow, because the grid clips at its edges and a full-width row would lose its sides.
final class ListCell: UICollectionViewCell, ArtworkCell {
    private let card = UIView()
    private let image = UIImageView()
    private let title = UILabel()
    private let facts = UILabel()
    private let overview = UILabel()
    private let watched = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
    fileprivate lazy var loader = ArtworkLoader(image)
    private var thumbWidth: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button

        card.backgroundColor = Self.cardColor(focused: false)
        card.layer.cornerRadius = 16
        card.layer.cornerCurve = .continuous
        image.contentMode = .scaleAspectFill
        title.font = .systemFont(ofSize: 30, weight: .semibold)
        title.textColor = .white
        facts.font = .systemFont(ofSize: 23, weight: .medium)
        facts.textColor = UIColor.white.withAlphaComponent(0.6)
        overview.font = .systemFont(ofSize: 23)
        overview.textColor = UIColor.white.withAlphaComponent(0.75)
        overview.numberOfLines = 2
        watched.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 30)
            .applying(UIImage.SymbolConfiguration(paletteColors: [.black, .white]))
        watched.setContentHuggingPriority(.required, for: .horizontal)

        let text = UIStackView(arrangedSubviews: [title, facts, overview])
        text.axis = .vertical
        text.spacing = 6
        for view in [card, image, text, watched] {
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        contentView.addSubview(card)
        card.addSubview(image)
        card.addSubview(text)
        card.addSubview(watched)
        thumbWidth = image.widthAnchor.constraint(equalToConstant: 110)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            image.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            image.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            thumbWidth,
            image.heightAnchor.constraint(equalTo: image.widthAnchor, multiplier: 1.5),
            text.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 32),
            text.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            text.trailingAnchor.constraint(lessThanOrEqualTo: watched.leadingAnchor, constant: -32),
            watched.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -32),
            watched.centerYAnchor.constraint(equalTo: card.centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used from a storyboard") }

    private static func cardColor(focused: Bool) -> UIColor {
        UIColor.white.withAlphaComponent(focused ? 0.24 : 0.06)
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        let focused = isFocused
        coordinator.addCoordinatedAnimations {
            self.card.backgroundColor = Self.cardColor(focused: focused)
        }
    }

    func show(_ item: MediaItem, artwork: ArtworkCache, rendition: ArtworkRendition, look: GridLook) {
        title.text = item.name
        accessibilityLabel = item.name
        var parts: [String] = []
        if let year = item.year { parts.append(String(year)) }
        if let rating = item.communityRating { parts.append("★ \(rating.formatted(.number.precision(.fractionLength(1))))") }
        if let unplayed = item.userData.unplayedCount, unplayed > 0 { parts.append("\(unplayed) unwatched") }
        else if let runtime = item.runtime { parts.append(Format.runtime(runtime)) }
        facts.text = parts.joined(separator: "  ·  ")
        overview.text = item.overview
        overview.isHidden = item.overview?.isEmpty ?? true
        watched.isHidden = !item.userData.played
        thumbWidth.constant = look.artworkWidth
        loader.load(item.posterRef, artwork: artwork, rendition: rendition)
    }
}
