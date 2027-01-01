//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import BookKit
import BookStorage
import DesignSystem
import SwiftUI
import UIKit

/// The library, as one collection view with a card for each author.
///
/// A card's height is worked out from the books on it before the card is built, so the list never has to
/// ask a cell how big it is, and cells are reused, so a library of five hundred books costs whatever is
/// on screen.
struct LibraryList: UIViewControllerRepresentable {
    /// What the list holds besides the cards.
    struct Chrome {
        /// What to say where there is nothing to show. Nothing while the library is still loading.
        let empty: Empty?

        /// The shelf with nothing on it, and why.
        struct Empty {
            let title: String
            let message: String
            let systemImage: String
        }
    }

    let cards: [AuthorCardView.Contents]
    let chrome: Chrome
    let onOpen: (Book, @escaping @MainActor @Sendable (BookZoom) -> UIView?) -> Void
    /// A tap on the author's name, which turns their shelf round or picks every book of theirs out.
    let onName: (String) -> Void
    /// A tap on a book standing on its edge, which turns the shelf it is on.
    let onTurn: (String) -> Void
    let bookMenu: (Book, BookInHand) -> UIMenu?
    let runMenu: (String) -> UIMenu?
    let authorMenu: (String) -> UIMenu?
    let onRefresh: () async -> Void

    /// The book open over the shelf since launch, which the shelf brings into view once it holds it so
    /// the book has its cover to shut onto.
    static var awaited: Int?

    /// Brings a book's cover into view on the shelf showing, for a book about to shut onto it after the
    /// shelf was laid out again under it.
    @MainActor
    static func reveal(_ workId: Int) {
        awaited = workId
        showing?.bringAwaitedIntoView()
    }

    @MainActor
    private static weak var showing: Coordinator?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UICollectionViewController {
        context.coordinator.make()
    }

    func updateUIViewController(_ controller: UICollectionViewController, context: Context) {
        context.coordinator.show(self)
    }

    /// What the list is made of, in the order it stands in.
    enum Section: Hashable {
        case empty
        case author(String)
    }

    @MainActor
    final class Coordinator: NSObject, UICollectionViewDelegate, UICollectionViewDataSourcePrefetching {
        private var list: LibraryList
        private var controller: UICollectionViewController?
        private var source: UICollectionViewDiffableDataSource<Section, Section>?
        /// Which way round each card's books last stood, so a card whose books turned is turned rather
        /// than rebuilt.
        private var shown: [String: [String: Bool]] = [:]
        /// The card in the middle of a turn, and the two heights it is travelling between.
        private var carrying: Carrying?
        /// The cards on their way off the list, which stand where they stood until they have gone.
        private var leaving: [Leaving] = []
        private var link: CADisplayLink?
        /// The pass that lays the cards out again once the covers have stopped arriving.
        private var relaying: Task<Void, Never>?
        /// A refresh that finished while the finger was still pulling, left to end once it lets go.
        private var endsRefreshingOnRelease = false
        /// How far the cards stand in from either side of the room the layout gives them.
        private var sides = Sides.usual
        /// How tall each card stands across the width it was measured at, and the shape of the shelf it
        /// was measured for. A layout asks for every card on every pass, and on every frame of a turn.
        private var measured: [String: (shape: Int, height: CGFloat)] = [:]
        private var measuredAcross: CGFloat = 0

        /// A card on its way from one height to another. It holds the card itself rather than looking
        /// it up: the height is asked for in the middle of a layout, and a collection view hands out no
        /// cells while it is laying out.
        private struct Carrying {
            let id: String
            let from: CGFloat
            let onto: CGFloat
            weak var card: AuthorCardView?

            @MainActor
            var reached: CGFloat { card?.reached ?? 1 }
        }

        /// A card on its way off the list: which card, where it stood, how tall it stood, and when it
        /// set off.
        ///
        /// Its bookcase shuts over its books first, and the shut case then goes off the trailing side
        /// while the cards around it close up over the room it had.
        private struct Leaving {
            let card: AuthorCardView.Contents
            let at: Int
            let from: CGFloat
            let started: CFTimeInterval

            var id: String { card.id }

            /// How far through leaving it is.
            var ran: CGFloat { min(1, max(0, CGFloat((CACurrentMediaTime() - started) / LeaveMotion.seconds))) }

            /// How far the bookcase has shut.
            var shut: CGFloat { Easing.settling(min(1, ran / LeaveMotion.shutting)) }

            /// How far the shut case has gone, which is nowhere until it is shut.
            var gone: CGFloat {
                guard ran > LeaveMotion.shutting else { return 0 }

                return Easing.settling((ran - LeaveMotion.shutting) / (1 - LeaveMotion.shutting))
            }

            /// How far the books have gone, which is done before the case is shut over them.
            var emptied: CGFloat { min(1, shut / LeaveMotion.emptying) }

            /// How tall the card stands at this point: the case shutting onto its own board, then that
            /// board going with it.
            var height: CGFloat { (from + (Self.closed - from) * shut) * (1 - gone) }

            /// A shut bookcase, which is the board across its top standing on the plank at its foot.
            private static var closed: CGFloat { ShelfLayout.lid + ShelfLayout.plank }
        }

        /// How many books the shelf makes before anyone scrolls: a few screens' worth of cards.
        private static let preparedBooks = 150

        init(_ list: LibraryList) {
            self.list = list
        }

        func make() -> UICollectionViewController {
            let controller = ListController(collectionViewLayout: layout())

            controller.laidOut = { [weak self] in self?.alignWithSearch() }

            LibraryList.showing = self

            controller.collectionView.backgroundColor = UIColor(Design.Surface.screen)
            controller.collectionView.delegate = self
            controller.collectionView.prefetchDataSource = self
            controller.collectionView.accessibilityIdentifier = "library.list"
            controller.collectionView.keyboardDismissMode = .interactive
            controller.collectionView.refreshControl = UIRefreshControl(
                frame: .zero,
                primaryAction: UIAction { [weak self] _ in self?.refresh() }
            )
            source = make(controller.collectionView)
            self.controller = controller

            // A book whose cover nobody had measured stands in the slot the shelf guessed at, and its
            // picture is cut to fill it. The picture is what says what shape the book is, so the cards
            // are measured again once it is here.
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(coverShapeLearned),
                name: CoverShapes.learned,
                object: nil
            )

            // The stand-ins every book shows until its own pictures arrive, printed before any is asked for.
            for isDark in [ false, true ] {
                _ = CoverPrint.blank(isDark: isDark)
                _ = SpinePrint.blank(isDark: isDark)
                _ = BookcasePrint.lid(isDark: isDark)
                _ = BookcasePrint.corner(isDark: isDark)
            }

            apply(animated: false)
            press()
            ShelfView.prepare(upTo: Self.preparedBooks)

            return controller
        }

        func show(_ list: LibraryList) {
            let turned = self.list.cards.count == list.cards.count
            // How tall each card stands now, read before the new contents replace the old: a card
            // carried to another height has to set out from the one it actually has, and asking
            // afterwards asks about the height it is going to.
            let standing = heights(across: cardWidth)

            let stances = list.cards.reduce(into: [String: [String: Bool]]()) {
                $0[$1.id] = ShelfView.stance(of: $1.shelf)
            }

            // Set off before the list forgets the card, since where it stood and how tall it stood are
            // both about to be replaced.
            leaving += departures(to: list.cards, standing: standing)

            self.list = list

            // A card that has come back is not leaving, and the list may hold no card twice.
            leaving.removeAll { departure in list.cards.contains { $0.id == departure.id } }
            measure(across: cardWidth)

            // Started before the snapshot is applied. Applying lays the list out, and a card with
            // nothing yet carrying it lands at its new height in that one pass, whatever the turn does
            // afterwards.
            let turning = turned ? startTurns(to: stances, from: standing) : []

            for (id, stance) in stances { shown[id] = stance }

            apply(animated: false)
            press()
            follow()

            guard let source else { return }

            for card in list.cards {
                guard let index = source.indexPath(for: .author(card.id)) else { continue }
                guard let cell = controller?.collectionView.cellForItem(at: index) as? AuthorCardCell else { continue }

                dress(cell, with: card)

                // Only a card whose books have turned is animated. Everything else is a redraw, and a
                // redraw that springs would move every book on screen whenever one cover loaded.
                if !turning.contains(card.id) { cell.card.show(card) }
            }

            guard let collection = controller?.collectionView else { return }

            let kind = UICollectionView.elementKindSectionHeader

            for index in collection.indexPathsForVisibleSupplementaryElements(ofKind: kind) {
                guard
                    case let .author(id) = source.sectionIdentifier(for: index.section),
                    let card = list.cards.first(where: { $0.id == id }),
                    let header = collection.supplementaryView(forElementKind: kind, at: index) as? AuthorHeaderView
                else { continue }

                dress(header, with: card, animated: turned)
            }

            markFloatingHeaders()
            bringAwaitedIntoView()
        }

        /// Stands the awaited book in the middle of the screen, once its card is on the list.
        fileprivate func bringAwaitedIntoView() {
            guard
                let workId = LibraryList.awaited,
                let collection = controller?.collectionView,
                let card = list.cards.first(where: { $0.shelf.holds(workId) }),
                let index = source?.indexPath(for: .author(card.id))
            else { return }

            LibraryList.awaited = nil
            collection.layoutIfNeeded()
            // The card first, which builds the book's view; then the book itself, which a tall card may not show.
            collection.scrollToItem(at: index, at: .centeredVertically, animated: false)
            collection.layoutIfNeeded()

            guard let book = ShelfView.view(ofBook: workId) else { return }

            let frame = book.convert(book.bounds, to: collection)
            let inset = collection.adjustedContentInset
            let lowest = -inset.top
            let highest = max(lowest, collection.contentSize.height + inset.bottom - collection.bounds.height)
            let middle = frame.midY - (collection.bounds.height + inset.top - inset.bottom) / 2

            collection.contentOffset.y = min(max(middle, lowest), highest)
            collection.layoutIfNeeded()
        }

        /// Turns every card whose books have changed which way they stand, and says which those were.
        private func startTurns(to stances: [String: [String: Bool]], from standing: [String: CGFloat]) -> Set<String> {
            guard let source else { return [] }

            var started: Set<String> = []

            for card in list.cards {
                guard let was = shown[card.id], was != stances[card.id] else { continue }
                guard let index = source.indexPath(for: .author(card.id)) else { continue }
                guard let cell = controller?.collectionView.cellForItem(at: index) as? AuthorCardCell else { continue }

                turn(cell, to: card, from: standing[card.id])
                started.insert(card.id)
            }

            return started
        }

        /// The card leaving the list, where one has gone and nothing else has changed.
        ///
        /// A search or a filter that replaces the whole list is not a departure: a card animated off one
        /// list stands over the list that took its place.
        private func departures(to cards: [AuthorCardView.Contents], standing: [String: CGFloat]) -> [Leaving] {
            let staying = Set(cards.map(\.id))
            let gone = list.cards.enumerated().filter { !staying.contains($0.element.id) }

            guard gone.count == 1, cards.count == list.cards.count - 1 else { return [] }

            return gone.map {
                Leaving(
                    card: $0.element,
                    at: $0.offset,
                    from: standing[$0.element.id] ?? 0,
                    started: CACurrentMediaTime()
                )
            }
        }

        /// Runs the clock a departure is read off, which is its own: the height of a card leaving is
        /// asked for in the middle of a layout, the same as the height of one turning. Stops it once
        /// there is nothing left to carry off.
        private func follow() {
            guard !leaving.isEmpty else { return land() }
            guard link == nil else { return }

            link = CADisplayLink(target: self, selector: #selector(stepped))
            link?.add(to: .main, forMode: .common)
        }

        private func land() {
            link?.invalidate()
            link = nil
        }

        @objc
        private func stepped() {
            controller?.collectionView.collectionViewLayout.invalidateLayout()

            for departure in leaving { leave(departure) }

            leaving.removeAll { $0.ran >= 1 }

            guard leaving.isEmpty else { return }

            land()
            // Only now is the card taken out of the list, the room it stood in having already closed.
            apply(animated: false)
        }

        /// A card and the name over it, as far through leaving as the clock says. Neither is there to
        /// be moved once it has shrunk out of sight, which is no reason to stop the clock.
        private func leave(_ departure: Leaving) {
            guard
                let collection = controller?.collectionView,
                let index = source?.indexPath(for: .author(departure.id))
            else { return }

            if let cell = collection.cellForItem(at: index) as? AuthorCardCell {
                cell.card.emptied = departure.emptied
                cell.card.aside = departure.gone
            }

            let header = collection.supplementaryView(
                forElementKind: UICollectionView.elementKindSectionHeader,
                at: IndexPath(item: 0, section: index.section)
            )

            (header as? AuthorHeaderView)?.aside = departure.gone
        }

        /// Carries one card to the height its books are turning towards, and everything below it along
        /// with it, on the turn's own clock.
        ///
        /// The height is asked for again on every frame of the turn rather than animated. A collection
        /// view will not carry a compositional layout from one set of heights to another: whichever way
        /// the change is made it recomputes them and puts every card where it is going in one frame.
        private func turn(_ cell: AuthorCardCell, to card: AuthorCardView.Contents, from standing: CGFloat?) {
            let across = cardWidth

            carrying = Carrying(
                id: card.id,
                from: standing ?? height(of: card.id, across: across) ?? 0,
                onto: measured[card.id]?.height ?? AuthorCardView.height(card, across: across),
                card: cell.card
            )
            cell.card.onFrame = { [weak self] in
                guard let self else { return }

                controller?.collectionView.collectionViewLayout.invalidateLayout()

                if cell.card.reached >= 1 { carrying = nil }
            }
            cell.card.turn(to: card, animated: true)
        }

        /// The width a card is laid out across, which is the list's own less the insets either side.
        private var cardWidth: CGFloat {
            guard let collection = controller?.collectionView else { return 0 }

            let room = collection.bounds.width - collection.safeAreaInsets.left - collection.safeAreaInsets.right

            return room - sides.leading - sides.trailing
        }

        /// Stands the cards' edges under the search field's where it runs across the list.
        private func alignWithSearch() {
            guard let collection = controller?.collectionView else { return }

            let found = Sides(under: Self.searchField(over: collection), in: collection) ?? .usual

            guard found != sides else { return }

            sides = found
            measure(across: cardWidth)
            collection.collectionViewLayout.invalidateLayout()
        }

        /// The search field in the navigation bar over the list, while it isn't being typed into: an
        /// active one makes room for its cancel button.
        private static func searchField(over collection: UICollectionView) -> UISearchTextField? {
            var responder: UIResponder? = collection

            while let next = responder?.next, !(next is UINavigationController) { responder = next }

            guard let navigation = responder?.next as? UINavigationController else { return nil }

            func find(in view: UIView) -> UISearchTextField? {
                if let field = view as? UISearchTextField, field.window != nil, !field.isHidden { return field }

                return view.subviews.lazy.compactMap(find).first
            }

            return find(in: navigation.navigationBar).flatMap { $0.isEditing ? nil : $0 }
        }

        /// Every card the list draws: the ones it holds, and the ones still leaving it, each standing
        /// where it stood.
        private var showing: [AuthorCardView.Contents] {
            guard !leaving.isEmpty else { return list.cards }

            return leaving.reduce(into: list.cards) { cards, leaving in
                cards.insert(leaving.card, at: min(leaving.at, cards.count))
            }
        }

        private func contents(of id: String) -> AuthorCardView.Contents? { showing.first { $0.id == id } }

        /// What every card on the list stands at, for whoever needs them before they change.
        private func heights(across: CGFloat) -> [String: CGFloat] {
            list.cards.reduce(into: [:]) { heights, card in
                heights[card.id] = height(of: card.id, across: across)
            }
        }

        /// What a card stands at across the width it is given, which is its own height except while it
        /// is turning, when it is somewhere between the two.
        private func height(of id: String, across: CGFloat) -> CGFloat? {
            if let leaving = leaving.first(where: { $0.id == id }) { return leaving.height }

            if let carrying, carrying.id == id {
                return carrying.from + (carrying.onto - carrying.from) * carrying.reached
            }

            if measuredAcross != across { measure(across: across) }

            return measured[id]?.height
        }

        /// Works out every card's height, keeping the ones whose shelves still stand the way they did.
        /// Run when the cards change, which is also when the filter or a search changes them.
        private func measure(across: CGFloat) {
            if measuredAcross != across {
                measured.removeAll(keepingCapacity: true)
                measuredAcross = across
            }

            let typeSize = controller?.collectionView.traitCollection.preferredContentSizeCategory
            var kept: [String: (shape: Int, height: CGFloat)] = [:]

            for card in list.cards {
                var hasher = Hasher()

                hasher.combine(typeSize)
                ShelfView.shape(of: card.shelf, into: &hasher)

                let shape = hasher.finalize()

                if let held = measured[card.id], held.shape == shape {
                    kept[card.id] = held
                } else {
                    kept[card.id] = (shape, AuthorCardView.height(card, across: across))
                }
            }

            measured = kept
        }

        /// Shapes arrive in a burst as a screenful of covers lands, so the pass waits for the burst to
        /// finish rather than laying every card out once per cover.
        @objc
        private func coverShapeLearned() {
            relaying?.cancel()
            relaying = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.settling))

                guard !Task.isCancelled, let self else { return }

                measure(across: cardWidth)
                controller?.collectionView.collectionViewLayout.invalidateLayout()
            }
        }

        /// How long the shelf waits for the covers to stop arriving before it lays itself out again.
        private static let settling: Double = 0.2

        private func refresh() {
            Task {
                await list.onRefresh()
                endRefreshing()
            }
        }

        /// Puts the spinner away, but never under a finger: ending a refresh mid-pull jumps the list.
        private func endRefreshing() {
            guard let collection = controller?.collectionView else { return }

            if collection.isDragging {
                endsRefreshingOnRelease = true
            } else {
                collection.refreshControl?.endRefreshing()
            }
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) { markFloatingHeaders() }

        /// Tells each header on screen whether it is pinned, which is whether the layout has moved it
        /// down from where its section starts.
        private func markFloatingHeaders() {
            guard let collection = controller?.collectionView else { return }

            let kind = UICollectionView.elementKindSectionHeader

            for index in collection.indexPathsForVisibleSupplementaryElements(ofKind: kind) {
                guard
                    let header = collection.supplementaryView(forElementKind: kind, at: index) as? AuthorHeaderView,
                    let first = collection.layoutAttributesForItem(at: IndexPath(item: 0, section: index.section))
                else { continue }

                header.isFloating = header.frame.maxY > first.frame.minY + Design.Stroke.hairline
            }
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            guard endsRefreshingOnRelease else { return }

            endsRefreshingOnRelease = false
            scrollView.refreshControl?.endRefreshing()
        }

        // MARK: - Ahead of the reader

        /// Prints the whole library's spines before it is scrolled, so a card coming into view blits
        /// pictures rather than running a blur for every book on it.
        private func press() {
            guard let collection = controller?.collectionView else { return }

            SpinePress.press(
                list.cards.flatMap { ShelfView.spines(in: $0.shelf) },
                isDark: collection.traitCollection.userInterfaceStyle == .dark
            )
        }

        func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
            let coming = cards(at: indexPaths)
            let isDark = collectionView.traitCollection.userInterfaceStyle == .dark

            SpinePress.warm(coming.flatMap { ShelfView.covers(in: $0.shelf) })
            CoverPrint.warm(coming.flatMap { ShelfView.faces(in: $0.shelf, isDark: isDark) })
        }

        /// A card coming into view asks again for whatever it gave up while it was away.
        func collectionView(
            _ collectionView: UICollectionView,
            willDisplay cell: UICollectionViewCell,
            forItemAt indexPath: IndexPath
        ) {
            (cell as? AuthorCardCell)?.card.shelf.resumeLoading()
        }

        /// A card that has left the screen stops decoding and printing for books nobody can see.
        func collectionView(
            _ collectionView: UICollectionView,
            didEndDisplaying cell: UICollectionViewCell,
            forItemAt indexPath: IndexPath
        ) {
            (cell as? AuthorCardCell)?.card.shelf.pauseLoading()
        }

        private func cards(at paths: [IndexPath]) -> [AuthorCardView.Contents] {
            paths.compactMap { path in
                guard case let .author(id) = source?.sectionIdentifier(for: path.section) else { return nil }

                return contents(of: id)
            }
        }

        // MARK: - What stands where

        private func layout() -> UICollectionViewLayout {
            UICollectionViewCompositionalLayout { [weak self] index, environment in
                self?.section(index, across: environment.container.effectiveContentSize.width)
                    ?? Self.section(height: .estimated(Design.Size.touch))
            }
        }

        private func section(_ index: Int, across available: CGFloat) -> NSCollectionLayoutSection {
            guard
                let section = source?.sectionIdentifier(for: index)
            else { return Self.section(height: .estimated(Design.Size.touch)) }

            switch section {
                case .empty:
                    return Self.section(height: .estimated(Design.Size.avatar * 4))
                case let .author(id):
                    let across = available - sides.leading - sides.trailing

                    guard
                        let deep = height(of: id, across: across)
                    else { return Self.section(height: .estimated(Design.Size.touch)) }

                    // A card going takes the name over it and the room under it along, so what closes
                    // up over it is everything it had rather than the card alone.
                    let going = leaving.first { $0.id == id }?.gone ?? 0
                    // Given rather than measured. A cell that answers with its own height sends the
                    // layout round again to ask, and a height that is moving never gives the same
                    // answer twice: the collection view goes round until it trips over itself.
                    let section = Self.section(
                        height: .absolute(max(1, deep)),
                        under: Design.Space.extraLarge * (1 - going),
                        sides: sides
                    )

                    // A card with no name, the one shelf, stands under the screen's own title.
                    guard list.cards.first(where: { $0.id == id })?.name.isEmpty == false else { return section }

                    let header = NSCollectionLayoutBoundarySupplementaryItem(
                        layoutSize: NSCollectionLayoutSize(
                            widthDimension: .fractionalWidth(1),
                            heightDimension: .absolute(max(1, AuthorHeaderView.height * (1 - going)))
                        ),
                        elementKind: UICollectionView.elementKindSectionHeader,
                        alignment: .top
                    )

                    header.pinToVisibleBounds = true
                    header.zIndex = 1
                    section.boundarySupplementaryItems = [ header ]

                    return section
            }
        }

        /// A section of one item, inset from the list's sides by the item rather than the section, so a
        /// pinned header can run the whole width and cover the books passing under it.
        private static func section(
            height: NSCollectionLayoutDimension,
            under: CGFloat = Design.Space.extraLarge,
            sides: Sides = .usual
        ) -> NSCollectionLayoutSection {
            let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: height)
            let item = NSCollectionLayoutItem(layoutSize: size)

            item.contentInsets = NSDirectionalEdgeInsets(
                top: 0,
                leading: sides.leading,
                bottom: 0,
                trailing: sides.trailing
            )

            let section = NSCollectionLayoutSection(
                group: NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [ item ])
            )

            section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: under, trailing: 0)

            return section
        }

        // MARK: - What is in it

        private func make(_ view: UICollectionView) -> UICollectionViewDiffableDataSource<Section, Section> {
            let nothing = UICollectionView.CellRegistration<UICollectionViewCell, Section> { [weak self] cell, _, _ in
                guard let empty = self?.list.chrome.empty else { return cell.contentConfiguration = nil }

                var shown = UIContentUnavailableConfiguration.empty()

                shown.image = UIImage(systemName: empty.systemImage)
                shown.text = empty.title
                shown.secondaryText = empty.message
                cell.contentConfiguration = shown
            }

            let card = UICollectionView.CellRegistration<AuthorCardCell, String> { [weak self] cell, _, id in
                guard let self, let contents = contents(of: id) else { return }

                dress(cell, with: contents)
                cell.card.show(contents)
                shown[id] = ShelfView.stance(of: contents.shelf)
            }

            let header = UICollectionView.SupplementaryRegistration<AuthorHeaderView>(
                elementKind: UICollectionView.elementKindSectionHeader
            ) { [weak self] header, _, index in
                guard
                    let self,
                    case let .author(id) = source?.sectionIdentifier(for: index.section),
                    let contents = contents(of: id)
                else { return }

                dress(header, with: contents, animated: false)
            }

            typealias Cells = UICollectionViewDiffableDataSource<Section, Section>

            let made = Cells(collectionView: view) { view, index, section in
                switch section {
                    case let .author(id):
                        view.dequeueConfiguredReusableCell(using: card, for: index, item: id)
                    case .empty:
                        view.dequeueConfiguredReusableCell(using: nothing, for: index, item: section)
                }
            }

            made.supplementaryViewProvider = { view, _, index in
                view.dequeueConfiguredReusableSupplementary(using: header, for: index)
            }

            return made
        }

        /// The face a book stands on, asked of the book rather than of the shelf it was tapped on.
        ///
        /// Opening a book writes where the reader got to, and that re-orders the shelves under the zoom
        /// that is still running. The cell the tap knew has been reused for another author by then, and
        /// a cover that is never told to stand aside goes on drawing behind the open book.
        private func face(of work: Book, during zoom: BookZoom) -> UIView? {
            ShelfView.face(of: work, during: zoom)
        }

        /// Everything a card does when it is touched, which the cell forgets whenever it is reused.
        private func dress(_ cell: AuthorCardCell, with contents: AuthorCardView.Contents) {
            cell.card.shelf.onToggle = { [weak self] in self?.list.onTurn(contents.id) }
            cell.card.shelf.onOpen = { [weak self] work, _ in
                self?.list.onOpen(work) { [weak self] zoom in self?.face(of: work, during: zoom) }
            }
            cell.card.shelf.bookMenu = { [weak self] work, hand in
                self?.list.bookMenu(
                    work,
                    BookInHand(face: { [weak self] zoom in self?.face(of: work, during: zoom) }, settled: hand.settled)
                )
            }
            cell.card.shelf.runMenu = { [weak self] run in self?.list.runMenu(run) }
        }

        private func dress(_ header: AuthorHeaderView, with contents: AuthorCardView.Contents, animated: Bool) {
            header.onToggle = { [weak self] in self?.list.onName(contents.id) }
            header.menu = { [weak self] in self?.list.authorMenu(contents.id) }
            header.show(
                name: contents.name,
                isOpen: contents.shelf.showsEveryCover,
                turns: contents.shelf.turns,
                animated: animated
            )
        }

        private func apply(animated: Bool) {
            guard let source else { return }

            var snapshot = NSDiffableDataSourceSnapshot<Section, Section>()
            let cards = showing

            if cards.isEmpty {
                snapshot.appendSections([ .empty ])
                snapshot.appendItems([ .empty ], toSection: .empty)
            } else {
                for card in cards {
                    snapshot.appendSections([ .author(card.id) ])
                    snapshot.appendItems([ .author(card.id) ], toSection: .author(card.id))
                }
            }

            source.apply(snapshot, animatingDifferences: animated)
        }
    }
}

/// One author's card, in a cell that can be handed to the next author when this one scrolls away.
final class AuthorCardCell: UICollectionViewCell {
    let card = AuthorCardView()

    override init(frame: CGRect) {
        super.init(frame: frame)

        card.frame = contentView.bounds
        card.autoresizingMask = [ .flexibleWidth, .flexibleHeight ]
        contentView.addSubview(card)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()

        card.emptied = 0
        card.aside = 0
    }
}

/// How far the cards stand in from either side of the room the list's layout gives them.
private struct Sides: Equatable {
    let leading: CGFloat
    let trailing: CGFloat

    static let usual = Sides(leading: Design.Space.extraLarge, trailing: Design.Space.extraLarge)

    private init(leading: CGFloat, trailing: CGFloat) {
        self.leading = leading
        self.trailing = trailing
    }

    /// In line with `field`, where it runs across most of the list; nothing for one standing aside.
    @MainActor
    init?(under field: UISearchTextField?, in collection: UICollectionView) {
        guard let field else { return nil }

        let frame = field.convert(field.bounds, to: collection)
        let safe = collection.safeAreaInsets
        let left = frame.minX - safe.left
        let right = collection.bounds.width - safe.right - frame.maxX

        guard frame.width > collection.bounds.width / 2, left >= 0, right >= 0 else { return nil }

        let isRightToLeft = collection.effectiveUserInterfaceLayoutDirection == .rightToLeft

        self.init(leading: (isRightToLeft ? right : left).rounded(), trailing: (isRightToLeft ? left : right).rounded())
    }
}

/// The list's controller, which says when it has been laid out, the navigation bar over it included.
private final class ListController: UICollectionViewController {
    var laidOut: (() -> Void)?

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        laidOut?()
    }
}
