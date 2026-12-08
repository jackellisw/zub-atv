import SwiftUI
import UIKit
import ZenCache
import ZenCore

/// A library's posters in a UICollectionView. On the simulator, SwiftUI's LazyVGrid
/// was late on about one frame in eight while focus scrolled 425 posters, even with
/// plain coloured cells; this grid is late on about one in a thousand (scripts/perf-ui.sh).
struct PosterGrid: UIViewControllerRepresentable {
    let items: [MediaItem]
    let artwork: ArtworkCache
    let accessibilityID: String
    let select: (MediaItem) -> Void

    func makeUIViewController(context: Context) -> PosterGridController {
        PosterGridController(artwork: artwork, accessibilityID: accessibilityID)
    }

    func updateUIViewController(_ controller: PosterGridController, context: Context) {
        controller.select = select
        controller.show(items)
    }
}

final class PosterGridController: UICollectionViewController, UICollectionViewDataSourcePrefetching {
    static let cardWidth: CGFloat = 240
    static let columns = 6
    static let cornerRadius: CGFloat = 12

    var select: (MediaItem) -> Void = { _ in }
    private let artwork: ArtworkCache
    private var items: [ItemID: MediaItem] = [:]
    private var order: [ItemID] = []
    private var dataSource: UICollectionViewDiffableDataSource<Int, ItemID>!
    private var settle: DispatchWorkItem?

    private var rendition: PosterCell.Rendition {
        let scale = traitCollection.displayScale
        return PosterCell.Rendition(width: Int(Self.cardWidth * scale), cornerRadius: Int(Self.cornerRadius * scale))
    }

    init(artwork: ArtworkCache, accessibilityID: String) {
        self.artwork = artwork
        let card = NSCollectionLayoutItem(layoutSize: .init(
            widthDimension: .absolute(Self.cardWidth), heightDimension: .absolute(PosterCell.height)
        ))
        let row = NSCollectionLayoutGroup.horizontal(
            layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(PosterCell.height)),
            repeatingSubitem: card, count: Self.columns
        )
        row.interItemSpacing = .fixed(56)
        let section = NSCollectionLayoutSection(group: row)
        section.interGroupSpacing = 48
        section.contentInsets = .init(top: 36, leading: 0, bottom: 80, trailing: 0)
        super.init(collectionViewLayout: UICollectionViewCompositionalLayout(section: section))
        collectionView.accessibilityIdentifier = accessibilityID
    }

    required init?(coder: NSCoder) { fatalError("not used from a storyboard") }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.backgroundColor = .clear
        collectionView.prefetchDataSource = self
        collectionView.remembersLastFocusedIndexPath = true
        let registration = UICollectionView.CellRegistration<PosterCell, ItemID> { [weak self] cell, _, id in
            guard let self, let item = items[id] else { return }
            cell.show(item, artwork: artwork, rendition: rendition)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, id in
            collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: id)
        }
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

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let id = dataSource.itemIdentifier(for: indexPath), let item = items[id] else { return }
        select(item)
    }

    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        let refs = indexPaths.compactMap { dataSource.itemIdentifier(for: $0).flatMap { items[$0]?.posterRef } }
        artwork.prefetch(refs, width: rendition.width, cornerRadius: rendition.cornerRadius)
    }

    override func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard let monitor = FrameMonitor.shared else { return }
        monitor.scrolling = true
        monitor.scrolled(to: scrollView.contentOffset.y)
        settle?.cancel()
        let done = DispatchWorkItem { monitor.scrolling = false }
        settle = done
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: done)
    }
}

/// tvOS's standard poster: the image lifts and tilts with the cell's focus, and the
/// title, pinned under the image's focused frame, moves out of its way. The corners
/// are cut into the pixels by ArtworkCache, because clipping the view would clip the lift.
/// Measured on the simulator: TVPosterView, or masksFocusEffectToContents on these
/// rounded images, each made scrolling late on several times more frames.
final class PosterCell: UICollectionViewCell {
    struct Rendition {
        var width: Int
        var cornerRadius: Int
    }

    static let height: CGFloat = PosterGridController.cardWidth * 1.5 + 50

    private let image = UIImageView()
    private let title = UILabel()
    private let watched = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
    private let progress = UIProgressView(progressViewStyle: .default)
    private var ref: ImageRef?
    private var loading: Task<Void, Never>?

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
        progress.progressTintColor = UIColor(red: 0.45, green: 0.74, blue: 0.96, alpha: 1)
        progress.trackTintColor = UIColor.black.withAlphaComponent(0.45)

        let overlay = image.overlayContentView
        for view in [image, title, watched, progress] { view.translatesAutoresizingMaskIntoConstraints = false }
        contentView.addSubview(image)
        contentView.addSubview(title)
        overlay.addSubview(watched)
        overlay.addSubview(progress)
        NSLayoutConstraint.activate([
            image.topAnchor.constraint(equalTo: contentView.topAnchor),
            image.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            image.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            image.heightAnchor.constraint(equalTo: image.widthAnchor, multiplier: 1.5),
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

    func show(_ item: MediaItem, artwork: ArtworkCache, rendition: Rendition) {
        title.text = item.name
        accessibilityLabel = item.name
        watched.isHidden = !item.userData.played
        progress.isHidden = item.progress == nil
        progress.progress = Float(item.progress ?? 0)

        let ref = item.posterRef
        guard ref != self.ref else { return }
        self.ref = ref
        loading?.cancel()
        image.image = ref.flatMap { artwork.cachedImage($0, width: rendition.width, cornerRadius: rendition.cornerRadius) }
            .map { UIImage(cgImage: $0) } ?? Self.placeholder
        guard let ref, image.image === Self.placeholder else { return }
        loading = Task { [weak self] in
            guard let decoded = try? await artwork.image(ref, width: rendition.width, cornerRadius: rendition.cornerRadius),
                  self?.ref == ref
            else { return }
            self?.image.image = UIImage(cgImage: decoded)
        }
    }

    /// A rounded, faint card while the poster loads, the same shape as the poster.
    private static let placeholder: UIImage = {
        let size = CGSize(width: PosterGridController.cardWidth, height: PosterGridController.cardWidth * 1.5)
        return UIGraphicsImageRenderer(size: size).image { _ in
            UIColor.white.withAlphaComponent(0.08).setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: PosterGridController.cornerRadius).fill()
        }
    }()
}
