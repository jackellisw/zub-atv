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
    /// Monotonic token incremented when `items` changes so `updateUIViewController` skips O(N) diffing on unrelated updates.
    var itemsVersion: Int = -1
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
        let changed = grid.show(items, version: itemsVersion)
        if changed || controller.isIndexed != indexed {
            controller.index(indexed ? items.map(\.sortName) : nil)
        }
    }
}

/// What a preset decides about one library's grid, and the sizes that follow from it.
/// The grid is 1720 points wide inside tvOS's safe area.
struct GridLook: Equatable {
    var style: GridStyle
    var size: PosterSize
    var captions: Captions
    var focus: FocusEffect
    var cornerRadius: CGFloat
    var spacing: Spacing
    var palette: Palette
    var accent: Accent

    init(_ look: Preset, library: Library) {
        style = look.grids.style(for: library)
        size = look.posterSize
        captions = look.captions
        focus = look.focus
        cornerRadius = look.corners.radius
        spacing = look.spacing
        palette = look.palette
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
        baseColumnSpacing * spacing.gridScale
    }

    /// Close to the rows' gap on Home, and clear of a focused neighbour's lift (21 points a side).
    private var baseColumnSpacing: CGFloat {
        switch (style, size) {
        case (.poster, .small), (.landscape, .small): 28
        case (.poster, .medium), (.landscape, .medium): 32
        case (.poster, .large), (.landscape, .large): 36
        case (.list, _): 0
        }
    }

    var rowSpacing: CGFloat { style == .list ? 20 : 40 }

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

    /// How much bigger focus draws a cell's artwork: tvOS's lift, or the border's growth.
    /// A list row brightens and does not grow.
    var focusScale: CGFloat {
        guard style != .list else { return 1 }
        return switch focus {
        case .lift: liftScale(CGSize(width: artworkWidth, height: artworkWidth * aspect))
        case .border: 1.08
        case .outline: 1
        }
    }

    /// Height over width of the artwork.
    var aspect: CGFloat { style == .landscape ? 9 / 16 : 1.5 }

    var cellHeight: CGFloat {
        let artwork = artworkWidth * aspect
        switch style {
        case .poster, .landscape: return artwork + (captions == .under ? 50 : 0)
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
    var select: (MediaItem) -> Void = { _ in }
    var isFocusable = true
    private let artwork: ArtworkCache
    private var look: GridLook
    private var items: [ItemID: MediaItem] = [:]
    private var order: [ItemID] = []
    private var lastItemsVersion: Int = -1
    private var dataSource: UICollectionViewDiffableDataSource<Int, ItemID>!
    private var settle: DispatchWorkItem?
    /// Artwork fetched ahead of the cells that will show it, until they have been on
    /// screen and left, or the grid calls the prefetch off.
    private var prefetching: [ItemID: (token: UInt64, task: Task<Void, Never>)] = [:]
    private var prefetchSequence: UInt64 = 0
    private var cachedRendition: (scale: CGFloat, look: GridLook, value: ArtworkRendition)?
    private var cachedColors: (look: GridLook, focused: UIColor, unfocused: UIColor)?

    private var rendition: ArtworkRendition {
        let scale = traitCollection.displayScale
        if let cached = cachedRendition, cached.scale == scale, cached.look == look {
            return cached.value
        }
        // Decoded for the size focus grows the artwork to, with the corners cut to match.
        let pixels = scale * look.focusScale
        let value = ArtworkRendition(
            width: Int((look.artworkWidth * pixels).rounded(.up)), cornerRadius: Int(look.cornerRadius * pixels),
            size: CGSize(width: look.artworkWidth, height: look.artworkWidth * look.aspect),
            pointRadius: look.cornerRadius, placeholder: look.palette.surface.uiColor
        )
        cachedRendition = (scale, look, value)
        return value
    }

    private var titleColors: (focused: UIColor, unfocused: UIColor) {
        if let cached = cachedColors, cached.look == look {
            return (cached.focused, cached.unfocused)
        }
        let pair = (look.palette.text.uiColor, look.palette.secondaryText.uiColor)
        cachedColors = (look, pair.0, pair.1)
        return pair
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
            cell.show(item, ref: look.artwork(for: item), artwork: artwork, rendition: rendition, look: look, colors: titleColors)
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

    deinit {
        for entry in prefetching.values { entry.task.cancel() }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        cancelAllPrefetches()
    }

    private func cancelAllPrefetches() {
        for entry in prefetching.values { entry.task.cancel() }
        prefetching.removeAll(keepingCapacity: true)
    }

    /// Lays the same items out again for a new look; nothing is fetched.
    func apply(_ newLook: GridLook) {
        guard newLook != look else { return }
        let styleChanged = newLook.style != look.style
        look = newLook
        cancelAllPrefetches()
        collectionView.setCollectionViewLayout(newLook.layout, animated: false)
        var snapshot = dataSource.snapshot()
        if styleChanged {
            snapshot.reloadItems(snapshot.itemIdentifiers)
        } else {
            snapshot.reconfigureItems(snapshot.itemIdentifiers)
        }
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    /// Shows `newItems` in their order. Cells whose item changed (watched state,
    /// artwork) are refilled in place; a new order starts again from the top.
    /// Returns true when the order or contents changed.
    @discardableResult
    func show(_ newItems: [MediaItem], version: Int = -1) -> Bool {
        if version >= 0 && version == lastItemsVersion { return false }
        var sameOrder = newItems.count == order.count
        var changed: [ItemID] = []
        for (idx, item) in newItems.enumerated() {
            if sameOrder && order[idx] != item.id { sameOrder = false }
            if let existing = items[item.id], existing != item {
                changed.append(item.id)
            }
        }
        lastItemsVersion = version
        guard !sameOrder || !changed.isEmpty else { return false }
        let newOrder = sameOrder ? order : newItems.map(\.id)
        let reordered = !order.isEmpty && !sameOrder && newOrder.count == order.count && Set(newOrder) == Set(order)
        if sameOrder {
            for item in newItems where items[item.id] != item { items[item.id] = item }
        } else {
            items = Dictionary(uniqueKeysWithValues: newItems.map { ($0.id, $0) })
            order = newOrder
        }
        var snapshot = NSDiffableDataSourceSnapshot<Int, ItemID>()
        snapshot.appendSections([0])
        snapshot.appendItems(newOrder)
        if !changed.isEmpty { snapshot.reconfigureItems(changed) }
        dataSource.apply(snapshot, animatingDifferences: false)
        if reordered, !newOrder.isEmpty {
            collectionView.scrollToItem(at: IndexPath(item: 0, section: 0), at: .top, animated: false)
        }
        return true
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
            prefetchSequence &+= 1
            let token = prefetchSequence
            let task = Task { [weak self, artwork] in
                _ = try? await artwork.image(ref, width: rendition.width, cornerRadius: rendition.cornerRadius, priority: .prefetch)
                if self?.prefetching[id]?.token == token { self?.prefetching[id] = nil }
            }
            prefetching[id] = (token, task)
        }
    }

    func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        for id in indexPaths.compactMap(dataSource.itemIdentifier(for:)) {
            prefetching.removeValue(forKey: id)?.task.cancel()
        }
    }

    override func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        (cell as? ArtworkCell)?.loader.resume()
    }

    /// A cell that scrolled away stops loading, so what is on screen loads first.
    override func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        (cell as? ArtworkCell)?.loader.pause()
        if let id = dataSource.itemIdentifier(for: indexPath) { prefetching.removeValue(forKey: id)?.task.cancel() }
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
    /// The corner radius in points, and the colour, of the card drawn until the artwork lands.
    var pointRadius: CGFloat
    var placeholder: UIColor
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
        let placeholder = Self.placeholder(rendition)
        view.image = ref.flatMap { artwork.cachedImage($0, width: rendition.width, cornerRadius: rendition.cornerRadius) }
            .map { UIImage(cgImage: $0) } ?? placeholder
        showsArtwork = view.image !== placeholder || ref == nil
        check()
        // Only start `.visible` loads immediately if the cell is already onscreen (e.g. reconfigured);
        // pre-dequeued offscreen cells wait for `willDisplay` so they don't compete with visible cells.
        if view.window != nil { resume() }
    }

    /// Debug builds: checks the artwork on show against the size it is drawn at, grown by `growth`.
    func check(growth: CGFloat = 1) {
        #if DEBUG
        guard ImageCheck.shows, showsArtwork, let ref, let rendition, let image = view.image?.cgImage else { return }
        ImageCheck.check(
            ref.checkID, decoded: CGSize(width: image.width, height: image.height), requestedWidth: rendition.width,
            points: rendition.size, scale: view.traitCollection.displayScale, growth: growth
        )
        #endif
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
            check()
            ArtworkClock.shared?.cellShowedImage()
        }
    }

    /// Stops a load in flight; `resume` starts it again.
    func pause() {
        loading?.cancel()
        loading = nil
    }

    private static var lastPlaceholder: (radius: CGFloat, color: UIColor, image: UIImage)?
    private static var placeholders: [String: UIImage] = [:]

    /// A tiny 9-slice rounded card stretched to any cell size, avoiding multi-MB full-size
    /// placeholder rasterizations on the main thread.
    private static func placeholder(_ rendition: ArtworkRendition) -> UIImage {
        let radius = rendition.pointRadius
        if let last = lastPlaceholder, last.radius == radius, last.color == rendition.placeholder {
            return last.image
        }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        rendition.placeholder.getRed(&r, green: &g, blue: &b, alpha: &a)
        let key = "\(radius)_\(Int((r * 255).rounded()))_\(Int((g * 255).rounded()))_\(Int((b * 255).rounded()))_\(Int((a * 255).rounded()))"
        if let image = placeholders[key] {
            lastPlaceholder = (radius, rendition.placeholder, image)
            return image
        }
        let cap = ceil(radius) + 1
        let dim = cap * 2 + 2
        let size = CGSize(width: dim, height: dim)
        let base = UIGraphicsImageRenderer(size: size).image { _ in
            rendition.placeholder.setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: radius).fill()
        }
        let image = base.resizableImage(withCapInsets: UIEdgeInsets(top: cap, left: cap, bottom: cap, right: cap))
        if placeholders.count >= 24 { placeholders.removeAll(keepingCapacity: true) }
        placeholders[key] = image
        lastPlaceholder = (radius, rendition.placeholder, image)
        return image
    }
}

/// tvOS's standard poster, or a 16:9 card, marked on focus as the look says. With the lift the
/// image lifts and tilts with the cell's focus, and the title, pinned under the image's focused
/// frame, moves out of its way; with a border the image grows inside a bright border; with an
/// outline a ring appears round it. The corners are cut into the pixels by ArtworkCache, because
/// clipping the view would clip the lift. Measured on the simulator: TVPosterView, or
/// masksFocusEffectToContents on these rounded images, each made scrolling late on several
/// times more frames.
final class PosterCell: UICollectionViewCell, ArtworkCell {
    private let image = UIImageView()
    private let title = UILabel()
    /// The title over a fade at the foot of the artwork, and the ring an outline focus shows:
    /// built the first time a look asks for them, so a cell that never needs them costs nothing more.
    private var inside: (fade: UIImageView, title: UILabel)?
    private var ring: UIView?
    private let watched = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
    private let progress = UIProgressView(progressViewStyle: .default)
    fileprivate lazy var loader = ArtworkLoader(image)
    private var aspect: NSLayoutConstraint!
    private var look: GridLook?
    private var focusedColor: UIColor = .white
    private var unfocusedColor: UIColor = .lightGray

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button

        image.contentMode = .scaleAspectFill
        title.font = .systemFont(ofSize: 24, weight: .medium)
        image.layer.cornerCurve = .continuous
        image.layer.borderColor = UIColor.white.cgColor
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

    private func makeInside() -> (fade: UIImageView, title: UILabel) {
        let fade = UIImageView(image: Self.fadeImage)
        fade.contentMode = .scaleToFill
        let label = UILabel()
        label.font = .systemFont(ofSize: 25, weight: .bold)
        label.textColor = .white
        label.numberOfLines = 2
        let overlay = image.overlayContentView
        for view in [fade, label] {
            view.translatesAutoresizingMaskIntoConstraints = false
            overlay.insertSubview(view, belowSubview: watched)
        }
        NSLayoutConstraint.activate([
            fade.leadingAnchor.constraint(equalTo: overlay.leadingAnchor),
            fade.trailingAnchor.constraint(equalTo: overlay.trailingAnchor),
            fade.bottomAnchor.constraint(equalTo: overlay.bottomAnchor),
            fade.heightAnchor.constraint(equalTo: overlay.heightAnchor, multiplier: 0.55),
            label.leadingAnchor.constraint(equalTo: overlay.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: overlay.trailingAnchor, constant: -16),
            label.bottomAnchor.constraint(equalTo: overlay.bottomAnchor, constant: -14),
        ])
        return (fade, label)
    }

    private func makeRing() -> UIView {
        let ring = UIView()
        ring.isHidden = true
        ring.layer.borderWidth = 4
        ring.layer.borderColor = UIColor.white.cgColor
        ring.layer.cornerCurve = .continuous
        ring.translatesAutoresizingMaskIntoConstraints = false
        contentView.insertSubview(ring, belowSubview: image)
        NSLayoutConstraint.activate([
            ring.topAnchor.constraint(equalTo: image.topAnchor, constant: -9),
            ring.bottomAnchor.constraint(equalTo: image.bottomAnchor, constant: 9),
            ring.leadingAnchor.constraint(equalTo: image.leadingAnchor, constant: -9),
            ring.trailingAnchor.constraint(equalTo: image.trailingAnchor, constant: 9),
        ])
        return ring
    }

    /// Clear to black, drawn once and stretched under every inside caption.
    private static let fadeImage = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 64)).image { context in
        let colors = [UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.8).cgColor] as CFArray
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
        context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 64), options: [])
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        guard let look else { return }
        let focused = isFocused
        let needsTitleColor = look.captions == .under
        let needsFocusAnim = look.focus != .lift || needsTitleColor
        if needsFocusAnim {
            let color = focused ? focusedColor : unfocusedColor
            coordinator.addCoordinatedAnimations({
                if needsTitleColor { self.title.textColor = color }
                switch look.focus {
                case .lift:
                    break
                case .border:
                    let growth = look.focusScale
                    self.image.transform = focused ? CGAffineTransform(scaleX: growth, y: growth) : .identity
                    self.image.layer.borderWidth = focused ? 4 : 0
                    let push = self.image.bounds.height * (growth - 1) / 2
                    self.title.transform = focused ? CGAffineTransform(translationX: 0, y: push) : .identity
                case .outline:
                    self.ring?.isHidden = !focused
                }
            }, completion: { [weak self] in
                #if DEBUG
                if ImageCheck.shows { self?.checkFocused() }
                #endif
            })
        } else {
            #if DEBUG
            if ImageCheck.shows {
                coordinator.addCoordinatedAnimations(nil, completion: { [weak self] in self?.checkFocused() })
            }
            #endif
        }
    }

    #if DEBUG
    /// Debug builds: checks the artwork at the size focus grew it to, as measured on screen.
    private func checkFocused() {
        guard isFocused, let look, image.bounds.width > 0 else { return }
        let focused = look.focus == .lift ? image.focusedFrameGuide.layoutFrame.width : image.frame.width
        loader.check(growth: focused / image.bounds.width)
    }
    #endif

    func show(
        _ item: MediaItem, ref: ImageRef?, artwork: ArtworkCache, rendition: ArtworkRendition, look: GridLook,
        colors: (focused: UIColor, unfocused: UIColor)
    ) {
        if self.look != look {
            self.look = look
            focusedColor = colors.focused
            unfocusedColor = colors.unfocused
            title.isHidden = look.captions != .under
            if look.captions == .inside, inside == nil { inside = makeInside() }
            inside?.fade.isHidden = look.captions != .inside
            inside?.title.isHidden = look.captions != .inside
            if look.focus == .outline, ring == nil { ring = makeRing() }
            ring?.layer.cornerRadius = look.cornerRadius + 7
            ring?.isHidden = true
            image.adjustsImageWhenAncestorFocused = look.focus == .lift
            // Shapes the border; the lift and the outline leave the image's layer alone.
            image.layer.cornerRadius = look.focus == .border ? look.cornerRadius : 0
            progress.progressTintColor = look.accent.uiColor
            image.transform = .identity
            title.transform = .identity
            image.layer.borderWidth = 0
        }
        let targetColor = isFocused ? focusedColor : unfocusedColor
        if title.textColor !== targetColor { title.textColor = targetColor }
        if title.text != item.name { title.text = item.name }
        if inside?.title.text != item.name { inside?.title.text = item.name }
        accessibilityLabel = item.name
        let hideWatched = !item.userData.played
        if watched.isHidden != hideWatched { watched.isHidden = hideWatched }
        let hideProgress = item.progress == nil
        if progress.isHidden != hideProgress { progress.isHidden = hideProgress }
        if !hideProgress { progress.progress = Float(item.progress ?? 0) }
        if aspect.multiplier != look.aspect {
            aspect.isActive = false
            aspect = image.heightAnchor.constraint(equalTo: image.widthAnchor, multiplier: look.aspect)
            aspect.isActive = true
        }
        // A landscape card falls back to a poster when the item has no wide artwork;
        // only then is the view clipped, since the poster is taller than the card.
        let clip = look.style == .landscape && ref?.kind == .primary && item.kind != .episode
        if image.clipsToBounds != clip { image.clipsToBounds = clip }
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
    private var look: GridLook?
    private var lastItem: MediaItem?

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
        if self.look != look {
            self.look = look
            card.layer.cornerRadius = look.cornerRadius + 4
            facts.textColor = look.palette.secondaryText.uiColor
            if thumbWidth.constant != look.artworkWidth { thumbWidth.constant = look.artworkWidth }
        }
        if lastItem != item {
            lastItem = item
            if title.text != item.name { title.text = item.name }
            accessibilityLabel = item.name
            var parts: [String] = []
            parts.reserveCapacity(3)
            if let year = item.year { parts.append(String(year)) }
            if let rating = item.communityRating { parts.append(String(format: "★ %.1f", rating)) }
            if let unplayed = item.userData.unplayedCount, unplayed > 0 { parts.append("\(unplayed) unwatched") }
            else if let runtime = item.runtime { parts.append(Format.runtime(runtime)) }
            let joined = parts.joined(separator: "  ·  ")
            if facts.text != joined { facts.text = joined }
            if overview.text != item.overview { overview.text = item.overview }
            let hideOverview = item.overview?.isEmpty ?? true
            if overview.isHidden != hideOverview { overview.isHidden = hideOverview }
            let hideWatched = !item.userData.played
            if watched.isHidden != hideWatched { watched.isHidden = hideWatched }
        }
        loader.load(item.posterRef, artwork: artwork, rendition: rendition)
    }
}
