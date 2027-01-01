//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import BookKit
import BookStorage
import DesignSystem
import UIKit

/// A book on a shelf, turning between the edge it stands on and the face it is taken down for.
///
/// The two panels are hinged along the spine's outer edge and projected from one eye, which `Hinge`
/// works out. Every frame of the turn is worked out from the number itself, since halfway between two
/// projections is not the projection of half a turn.
/// Where a zoom into a book has got to, so the book can show the right thing at each point.
enum BookZoom {
    /// The zoom is running, in either direction.
    case running
    /// It has arrived, and the reader is covering the shelf.
    case covered
    /// It has come back, and the book is the book again.
    case done
}

/// A book a menu is being built for: where a screen presented from it grows out of, and a way to hold
/// work back until that menu has closed.
@MainActor
struct BookInHand {
    /// The board a zoom grows out of, asked for again at each point of the zoom.
    let face: @MainActor @Sendable (BookZoom) -> UIView?
    /// Runs the work once the menu has finished closing, or at once where none is open. What changes
    /// how a book stands goes through this: UIKit puts a lifted book back where it lifted it from, over
    /// its own time, and a shelf moving the same book in the meantime is drawing it somewhere else.
    let settled: @MainActor @Sendable (@escaping @MainActor @Sendable () -> Void) -> Void
}

final class BookView: UIView {
    /// Everything about one place on the shelf this view has to be told.
    struct Contents {
        let stands: Stands
        /// How thick this book is, how wide its cover comes out, and how tall it stands.
        let edge: CGFloat
        let face: CGFloat
        let standing: CGFloat
        /// The slot it stands in, which is as tall as the tallest book beside it.
        let box: CGFloat

        /// What is in this place: a book the reader holds, or a volume they don't.
        ///
        /// A volume they don't hold turns with the run it belongs to rather than sitting still while
        /// the books either side of it move: it is one of the run, and a gap that held still would
        /// read as a hole in the shelf instead.
        enum Stands {
            case book(Book, number: Int?, title: String, marks: CoverView.Marks)
            case gap(Int)
        }
    }

    private let edgePanel = UIView()
    private let facePanel = UIView()
    private let spine = UIImageView()
    private let cover = CoverView()
    /// The two sides of a volume nobody holds, made the first time this view stands for one.
    private var gaps: (edge: GapView, face: GapView)?
    /// How far each panel has turned out of the light. Layers rather than views: every book carries a
    /// pair, and a card coming into view makes every one of them.
    private let edgeShade = CALayer()
    private let faceShade = CALayer()

    private var contents: Contents?
    private var held: CGFloat = 0
    private var printing: (order: SpinePrint.Order, task: Task<Void, Never>)?
    /// Which book the spine now hanging is of, so a view given a different one clears it first.
    private var shown: Int?

    var onTap: (() -> Void)?
    var menu: (() -> UIMenu?)?

    /// Work held back until the menu on this book has finished closing, and how far that menu has got.
    private var afterMenu: (() -> Void)?
    private var menuIsUp = false

    /// Puts work off until the menu on this book has gone, which is when the book is the shelf's again.
    func whenMenuCloses(_ work: @escaping () -> Void) {
        guard menuIsUp else { return work() }

        afterMenu = work
    }

    private func menuClosed() {
        menuIsUp = false

        let work = afterMenu

        afterMenu = nil
        work?()
    }

    /// The board a zoom grows out of, and what the book shows while that zoom runs.
    ///
    /// Not the panel itself. A panel is stood by its own top left corner and turned by a transform,
    /// which is what makes a frame meaningless, and a frame is the one thing a transition asks for: it
    /// grew the book out of somewhere the artwork was not and shrank it back there. The anchor carries
    /// no transform, stands at the face's own rectangle, and has the whole cover printed into it,
    /// since a zoom shrinks the screen into what its source view is showing.
    ///
    /// While the zoom runs the anchor stands in for the book and the panels are taken down; once the
    /// reader covers the shelf the book shows nothing at all; when the zoom has come back the panels
    /// take over again. Both swaps are invisible, each side showing the same cover in the same place,
    /// and the last one leaves no frame with neither on it.
    /// Where a zoom of this book has got to, and nothing where none is running.
    private(set) var zoom: BookZoom?

    /// True while the book draws its own cover, as against the stand-in that takes its place for a zoom.
    var showsItsOwnCover: Bool { facePanel.alpha > 0 || edgePanel.alpha > 0 }

    /// True while the stand-in is drawn in the cover's place.
    var showsTheStandIn: Bool { zoomAnchor.alpha > 0 }

    /// Taken off the shelf and laid with the spares. It stands for no book now, so it carries no zoom
    /// either: the next book to take this view would otherwise inherit one it was never in.
    func retire() {
        zoom = nil
        stopLoading()
    }

    /// Puts the book on whichever of its faces the zoom it is in calls for, or on its own panels where
    /// it is in none.
    ///
    /// Said again after anything that redraws the book, since a zoom outlives any number of layout
    /// passes and every one of them would otherwise stand the cover back up in the middle of it.
    func standAsTheZoomAsks() {
        switch zoom {
            case .none, .done: show(panels: true, anchor: false)
            case .running: show(panels: false, anchor: true)
            case .covered: show(panels: false, anchor: false)
        }
    }

    @discardableResult
    func face(during zoom: BookZoom) -> UIView {
        self.zoom = zoom

        switch zoom {
            case .running:
                // A book standing on its edge grows out of its spine. Its cover is neither decoded nor
                // drawn while it stands that way, so a picture of it would be the bare board.
                zoomAnchor.image = standsAsCover ? cover.picture() : spine.image
                zoomAnchor.isCover = standsAsCover
                zoomAnchor.isSeeThrough = !(standsAsCover && cover.isPrinted)
                show(panels: false, anchor: true)
            case .covered:
                show(panels: false, anchor: false)
            case .done:
                show(panels: true, anchor: false)
        }

        return zoomAnchor
    }

    /// Both sides at once and without animating either, so nothing is caught half way.
    private func show(panels: Bool, anchor: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        edgePanel.alpha = panels ? 1 : 0
        facePanel.alpha = panels ? 1 : 0
        zoomAnchor.alpha = anchor ? 1 : 0

        CATransaction.commit()
    }

    /// Which side a zoom grows out of. Halfway through a turn the book is already showing more of the
    /// side it is going to.
    private var standsAsCover: Bool { turned > 0.5 }

    /// True once the book stands all the way round on a printed cover, which an opening can grow out of.
    var standsOnItsCover: Bool { turned >= 1 && cover.isPrinted }

    /// The cover printed whole, or the spine, taken when a transition asks for it.
    private let zoomAnchor = BookStandIn()

    override init(frame: CGRect) {
        super.init(frame: frame)

        zoomAnchor.isUserInteractionEnabled = false
        zoomAnchor.alpha = 0
        zoomAnchor.contentMode = .scaleToFill
        addSubview(zoomAnchor)

        for panel in [ edgePanel, facePanel ] {
            panel.layer.anchorPoint = .zero
            // A layer standing at an angle is clipped to whole pixels unless it is told otherwise, and
            // a book is at an angle for the whole of its turn: without this both panels come out with
            // a stepped edge, and the joint between them a hair of nothing.
            panel.layer.allowsEdgeAntialiasing = true
            panel.isUserInteractionEnabled = false
            addSubview(panel)
        }

        edgePanel.addSubview(spine)
        facePanel.addSubview(cover)

        for content in [ spine, cover ] { content.layer.allowsEdgeAntialiasing = true }

        for (shade, panel) in [ (edgeShade, edgePanel), (faceShade, facePanel) ] {
            shade.backgroundColor = UIColor.black.cgColor
            shade.opacity = 0
            panel.layer.addSublayer(shade)
        }

        cover.onArtwork = { [weak self] in self?.reprint() }

        isAccessibilityElement = true
        accessibilityTraits = .button
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        addInteraction(UIContextMenuInteraction(delegate: self))
        registerForTraitChanges([ UITraitUserInterfaceStyle.self ]) { (self: Self, _) in self.reprint() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// What stands here, and how. Told again for the same one, it keeps its turn.
    func show(_ contents: Contents) {
        // A cell given a book to stand is showing the book, unless a zoom is holding it aside: that
        // outlives the dressing, and a book stood back up under its own zoom puts the cover on the
        // shelf behind the pages it grew into.
        standAsTheZoomAsks()
        self.contents = contents

        switch contents.stands {
            case let .book(work, _, _, marks):
                // Printed first: what a cover's marks are set against is what its spine turned out to be.
                reprint()
                cover.show(work, marks: marks)
            case let .gap(number):
                let gaps = madeGaps()

                gaps.edge.number = number
                gaps.face.number = number
        }

        for content in [ spine, cover ] { content.isHidden = !isBook }

        if let gaps { for content in [ gaps.edge, gaps.face ] { content.isHidden = isBook } }

        setNeedsLayout()
        layoutIfNeeded()
        place(held)
    }

    /// The gap's two sides, made now if this view has never stood for a gap.
    private func madeGaps() -> (edge: GapView, face: GapView) {
        if let gaps { return gaps }

        let made = (edge: GapView(frame: .zero), face: GapView(frame: .zero))

        made.edge.side = .edge
        made.face.side = .face

        for (gap, panel, over) in [ (made.edge, edgePanel, spine as UIView), (made.face, facePanel, cover) ] {
            gap.layer.allowsEdgeAntialiasing = true
            // Under the shade, which is a layer laid over everything the panel holds.
            panel.insertSubview(gap, aboveSubview: over)
        }

        gaps = made
        setNeedsLayout()

        return made
    }

    private var isBook: Bool {
        guard case .book = contents?.stands else { return false }

        return true
    }

    /// Gives up the pictures on their way, for a book that has left the screen or the shelf.
    func stopLoading() {
        cover.stopLoading()
        printing?.task.cancel()
        printing = nil
    }

    /// Asks again for whatever was given up while the book was off the screen.
    func resumeLoading() {
        reprint()
        cover.resumeLoading()
    }

    /// Turns the book, either at once or over the time a hinge takes.
    /// How far round this book has turned, which whatever is animating it sets every frame.
    var turned: CGFloat {
        get { held }
        set {
            held = newValue
            place(newValue)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        guard let contents else { return }

        let top = bounds.height - contents.standing

        stand(edgePanel, at: CGPoint(x: 0, y: top), size: CGSize(width: contents.edge, height: contents.standing))
        stand(facePanel, at: CGPoint(x: 0, y: top), size: CGSize(width: contents.face, height: contents.standing))
        zoomAnchor.frame = CGRect(
            x: 0,
            y: top,
            width: standsAsCover ? contents.face : contents.edge,
            height: contents.standing
        )
        spine.frame = edgePanel.bounds
        cover.frame = facePanel.bounds
        gaps?.edge.frame = edgePanel.bounds
        gaps?.face.frame = facePanel.bounds

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        edgeShade.frame = edgePanel.bounds
        faceShade.frame = facePanel.bounds
        CATransaction.commit()

        place(held)
    }

    /// A panel stands by its own top left, since that is the corner the turn holds still and a frame
    /// means nothing once a transform is on it.
    private func stand(_ panel: UIView, at origin: CGPoint, size: CGSize) {
        panel.layer.bounds = CGRect(origin: .zero, size: size)
        panel.layer.position = origin
    }

    /// Where the two panels stand at this point in the turn, and how far each has turned out of the
    /// light. Both are worked out here rather than animated, because neither can be interpolated.
    private func place(_ turned: CGFloat) {
        guard let contents else { return }

        let hinge = Hinge(edge: contents.edge, face: contents.face, turned: turned)
        // The eye is level with the middle of the slot, which is above the middle of a short book, so
        // every book on the shelf leans towards the same line.
        let eye = contents.standing - contents.box / 2

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        for (panel, which, shade) in [
            (edgePanel, Hinge.Panel.edge, edgeShade),
            (facePanel, Hinge.Panel.face, faceShade),
        ] {
            let light = hinge.light(of: which)

            panel.layer.transform = hinge.transform(of: which, eye: eye)
            shade.opacity = Float(Hinge.shading * (1 - light))
            // A panel edge-on to the reader is not drawn at all: standing both behind every book
            // would draw the shelf twice over and show one of them.
            panel.isHidden = light <= 0
        }

        CATransaction.commit()

        // Only the side that can be seen is printed: a shelf of spines never decodes its covers.
        cover.wantsArtwork = !facePanel.isHidden

        if !edgePanel.isHidden, printing == nil, spineIsBlank { reprint() }
    }

    /// True while the spine hanging is the bare stand-in rather than this book's own.
    private var spineIsBlank = true

    /// The spine is a picture, so it is hung again whenever what it is a picture of changes, and asked
    /// of the press when the one wanted has not been printed yet.
    private func reprint() {
        guard
            let contents,
            case let .book(work, number, title, _) = contents.stands,
            contents.edge > 0,
            contents.standing > 0
        else { return }

        let size = CGSize(width: contents.edge, height: contents.standing)
        let isDark = traitCollection.userInterfaceStyle == .dark
        let standing = SpinePrint.standing(of: work, number: number, title: title, size: size, isDark: isDark)

        if let image = standing.image {
            spine.image = image
            spineIsBlank = false
        } else if shown != work.id || spineIsBlank {
            // Never the book that stood here before this one: the bare board until this one's is printed.
            spine.image = SpinePrint.blank(isDark: isDark)
            spineIsBlank = true
        }

        shown = work.id

        let order = SpinePrint.Order(
            id: work.id,
            number: number,
            title: title,
            size: size,
            isDark: isDark,
            hasArtwork: work.coverURL.flatMap(CoverImages.image(for:)) != nil
        )

        // Nothing standing yet, or only the bare board: both are worth asking the press for, since the
        // press is what fetches the cover a spine is a blur of. A book on its edge never decodes its
        // own cover, so waiting for one to arrive by itself waits for ever.
        guard standing.image == nil || standing.isWanted, !edgePanel.isHidden else { return stopPrinting() }
        guard printing?.order != order else { return }

        stopPrinting()
        printing = (
            order,
            Task { [weak self] in
                let pulled = await SpinePress.printed(
                    of: work,
                    number: number,
                    title: title,
                    size: size,
                    isDark: isDark
                )

                guard let self, let pulled, !Task.isCancelled, self.printing?.order == order else { return }

                self.printing = nil
                self.spineIsBlank = false
                self.spine.arrive(pulled)
            }
        )
    }

    private func stopPrinting() {
        printing?.task.cancel()
        printing = nil
    }

    /// What a reader who cannot see the shelf is told, which is what this place is showing: a book
    /// standing on its edge gives its volume and whether it has been read, and one taken down names itself.
    override var accessibilityLabel: String? {
        get {
            switch contents?.stands {
                case let .book(work, number, _, _):
                    guard held < Hinge.facing else { return work.title }
                    guard
                        work.isReadToTheEnd
                    else {
                        return number.map { String(localized: "Volume \($0), \(work.title)") } ?? work.title
                    }

                    return number.map { String(localized: "Volume \($0), \(work.title), read") }
                        ?? String(localized: "\(work.title), read")
                case let .gap(number):
                    return String(localized: "Volume \(number), not in your library")
                case nil:
                    return nil
            }
        }
        set {}
    }

    override var accessibilityHint: String? {
        get {
            guard case .book = contents?.stands, held >= Hinge.facing else { return nil }

            return String(localized: "Opens the book")
        }
        set {}
    }

    @objc
    private func tapped() { onTap?() }
}

extension BookView: UIContextMenuInteractionDelegate {
    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let menu = menu?() else { return nil }

        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in menu }
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        previewForHighlightingMenuWithConfiguration configuration: UIContextMenuConfiguration
    ) -> UITargetedPreview? {
        lifted()
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        previewForDismissingMenuWithConfiguration configuration: UIContextMenuConfiguration
    ) -> UITargetedPreview? {
        lifted()
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willDisplayMenuFor configuration: UIContextMenuConfiguration,
        animator: UIContextMenuInteractionAnimating?
    ) {
        menuIsUp = true
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willEndFor configuration: UIContextMenuConfiguration,
        animator: UIContextMenuInteractionAnimating?
    ) {
        guard let animator else { return menuClosed() }

        animator.addCompletion { [weak self] in self?.menuClosed() }
    }

    /// The book lifted on its own shape rather than on the rounded box a menu lifts anything else on,
    /// which on a spine a few points wide comes out as a lozenge.
    private func lifted() -> UITargetedPreview? {
        guard let contents, window != nil else { return nil }

        let standing = held >= Hinge.facing
        let width = standing ? contents.face : contents.edge
        let box = CGRect(x: 0, y: bounds.height - contents.standing, width: width, height: contents.standing)
        let shape = standing
            ? CoverPrint.board(in: box)
            : CGPath(
                roundedRect: box,
                cornerWidth: Design.Radius.spine,
                cornerHeight: Design.Radius.spine,
                transform: nil
            )
        let parameters = UIPreviewParameters()

        parameters.backgroundColor = .clear
        parameters.visiblePath = UIBezierPath(cgPath: shape)

        return UITargetedPreview(view: self, parameters: parameters)
    }
}
