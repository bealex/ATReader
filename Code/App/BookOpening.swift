//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import DesignSystem
import UIKit

/// How a screen presented from a book's cover comes and goes: the cover opens onto the page, and shuts
/// over it again. A drag down the screen shuts it by hand.
@MainActor
final class BookOpening: NSObject {
    private let source: @MainActor @Sendable (BookZoom) -> UIView?
    private let paper: @MainActor () -> UIColor
    private let read: Double
    private weak var screen: UIViewController?
    /// Brings the book's cover into view before a shutting looks for it.
    var reveal: (@MainActor () -> Void)?
    private var dragging: Run?
    private var beganAtTopEdge = false

    /// An opening out of `source` onto a page of `paper`, asked for afresh each run, `read` of the way into
    /// the book; nothing where what it stands for is not a cover in full view.
    convenience init?(
        from source: @escaping @MainActor @Sendable (BookZoom) -> UIView?,
        paper: @escaping @MainActor () -> UIColor,
        read: Double
    ) {
        guard !UIAccessibility.isReduceMotionEnabled, let face = source(.running) else { return nil }
        guard let window = face.window, Self.cover(in: face, seenFrom: window) != nil else { return nil }

        self.init(awaiting: source, paper: paper, read: read)
    }

    /// The same, for a book already open before `source` has anything to show: until it has, the page
    /// shuts away from the screen rather than onto its cover.
    init(
        awaiting source: @escaping @MainActor @Sendable (BookZoom) -> UIView?,
        paper: @escaping @MainActor () -> UIColor,
        read: Double
    ) {
        self.source = source
        self.paper = paper
        self.read = read
    }

    /// Lets a drag straight down `screen` shut the book.
    func shuts(_ screen: UIViewController) {
        let drag = DownwardPan(target: self, action: #selector(dragged))

        drag.delegate = self
        drag.maximumNumberOfTouches = 1
        screen.view.addGestureRecognizer(drag)
        self.screen = screen
    }

    /// The cover a face shows and where it stands in `space`, where it is a cover standing wholly on the screen.
    fileprivate static func cover(in face: UIView?, seenFrom space: UIView) -> Cover? {
        guard
            let standIn = face as? BookStandIn,
            standIn.isCover,
            let picture = standIn.image,
            let window = standIn.window,
            standIn.bounds.width > 0
        else { return nil }

        let frame = standIn.convert(standIn.bounds, to: space)

        guard window.bounds.contains(standIn.convert(standIn.bounds, to: window)) else { return nil }

        return Cover(picture: picture, frame: frame, isSeeThrough: standIn.isSeeThrough)
    }

    fileprivate struct Cover {
        let picture: UIImage
        let frame: CGRect
        let isSeeThrough: Bool
    }

    @objc
    private func dragged(_ drag: UIPanGestureRecognizer) {
        // The window's space rather than the screen's, which the shutting scales.
        guard let view = drag.view?.window else { return }

        let moved = drag.translation(in: view)
        let travel = moved.y / (view.bounds.height * Self.fullDrag)
        let velocity = drag.velocity(in: view)

        switch drag.state {
            case .began:
                drag.setTranslation(.zero, in: view)
                dragging = Run(source: source, paper: paper(), read: read, opens: false, reveal: reveal)
                screen?.dismiss(animated: true)
            case .changed:
                dragging?.follow(grown: 1 - travel, moved: CGVector(dx: moved.x, dy: moved.y))
            case .ended:
                let speed = velocity.y / view.bounds.height
                let shut = speed > Self.flick || (speed > -Self.flick && travel > Self.halfway)

                dragging?.letGo(shut: shut, velocity: CGVector(dx: velocity.x, dy: velocity.y))
                dragging = nil
            case .cancelled, .failed:
                dragging?.letGo(shut: false, velocity: .zero)
                dragging = nil
            default:
                break
        }
    }

    /// How far down the screen, as a share of its height, a drag takes the book down to its cover's size.
    private static let fullDrag: CGFloat = 0.6

    /// Past this share of that the book shuts when let go; before it, it opens again.
    private static let halfway: CGFloat = 0.25

    /// How fast a drag let go has to be, in screen heights a second, to decide by its direction instead.
    private static let flick: CGFloat = 0.5
}

extension BookOpening: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if let window = touch.window { beganAtTopEdge = touch.location(in: window).y < window.safeAreaInsets.top }

        return true
    }

    /// Never a drag from the top edge, which is the system's.
    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool { !beganAtTopEdge }

    func gestureRecognizer(
        _ recognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        true
    }
}

extension BookOpening: UIViewControllerTransitioningDelegate {
    func animationController(
        forPresented presented: UIViewController,
        presenting: UIViewController,
        source: UIViewController
    ) -> UIViewControllerAnimatedTransitioning? {
        Run(source: self.source, paper: paper(), read: read, opens: true)
    }

    func animationController(forDismissed dismissed: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        dragging ?? Run(source: source, paper: paper(), read: read, opens: false, reveal: reveal)
    }

    func interactionControllerForDismissal(
        using animator: UIViewControllerAnimatedTransitioning
    ) -> UIViewControllerInteractiveTransitioning? {
        dragging
    }
}

/// A screen a book opens onto: how far into the book it stands, and the page before its own.
@MainActor
protocol OpensOntoPage: AnyObject {
    /// How much of the book lies before the page, once the screen knows.
    var readShare: Double? { get }

    /// Whether the page before the one shown is set; never at the book's first page.
    var isPageBeforeReady: Bool { get }

    /// The drawn layer contents that hold the whole page before and where they stand on the screen,
    /// where one layer does.
    func facePageBefore() -> (contents: Any, frame: CGRect)?

    /// Draws the page before the one shown into `context`, at the screen's size.
    func drawPageBefore(in context: CGContext)

    /// Where the binding stands across the screen while two pages are open, which the book opens about;
    /// nothing for a screen of one page.
    var spine: CGFloat? { get }
}

/// One opening or shutting, run against a clock or by a finger.
@MainActor
private final class Run: NSObject {
    private let reveal: (@MainActor () -> Void)?
    private let source: @MainActor @Sendable (BookZoom) -> UIView?
    private let paper: UIColor
    private let read: Double
    private let opens: Bool
    private var context: UIViewControllerContextTransitioning?
    private var book: OpeningBook?
    private var open: CGFloat
    /// How far off its own path a finger has moved the book.
    private var shift = CGVector.zero
    private var followed: (grown: CGFloat, moved: CGVector)?
    /// A finger let go before the transition had begun.
    private var lateLetGo: (shut: Bool, velocity: CGVector)?
    private var clock: Clock?
    #if DEBUG
        private lazy var probe = OpeningProbe(opens: opens)
    #endif

    private struct Clock {
        let link: UIUpdateLink
        let from: CGFloat
        let target: CGFloat
        let seconds: Double
        /// Time the run has spent moving, which a stalled frame adds no more than one frame's worth to.
        var elapsed: Double = 0
        var lastTick: CFTimeInterval?
        /// Where a finger let the book go off its own path, and how fast it was moving it, in points a
        /// second; nothing for a run from rest.
        let letGo: (shift: CGVector, velocity: CGVector)?

        /// How far along the run is at `ran` of its time. A run from rest keeps to time, since the book
        /// eases itself; one a finger let go of only slows into place.
        func share(_ ran: Double) -> Double { letGo == nil ? ran : 1 - pow(1 - ran, 3) }

        /// How far off its path the book stands at `ran`: it carries on as the finger left it and settles
        /// onto the path, along a cubic Hermite from the shift and the finger's speed to rest.
        func shift(_ ran: Double) -> CGVector {
            guard let letGo else { return .zero }

            let run = CGFloat(ran)
            let leaving = 2 * run * run * run - 3 * run * run + 1
            let carrying = (run * run * run - 2 * run * run + run) * CGFloat(seconds)

            return CGVector(
                dx: letGo.shift.dx * leaving + letGo.velocity.dx * carrying,
                dy: letGo.shift.dy * leaving + letGo.velocity.dy * carrying
            )
        }
    }

    init(
        source: @escaping @MainActor @Sendable (BookZoom) -> UIView?,
        paper: UIColor,
        read: Double,
        opens: Bool,
        reveal: (@MainActor () -> Void)? = nil
    ) {
        self.source = source
        self.reveal = reveal
        self.paper = paper
        self.read = read
        self.opens = opens
        open = opens ? 0 : 1
    }

    /// Where the finger has taken the book: grown `grown` of the way to the screen's size, its middle
    /// moved by `moved` from the screen's.
    func follow(grown: CGFloat, moved: CGVector) {
        followed = (min(max(grown, 0), 1), moved)

        guard let context, let book, let followed else { return }

        open = OpeningBook.open(grown: followed.grown)
        shift = book.shift(following: followed.moved, at: open)
        book.draw(open: open, shift: shift)
        context.updateInteractiveTransition(1 - open)
    }

    /// The finger has let go at `velocity`: the book runs on to shut, or back to open.
    func letGo(shut: Bool, velocity: CGVector) {
        guard let context else { return lateLetGo = (shut, velocity) }

        if shut { context.finishInteractiveTransition() } else { context.cancelInteractiveTransition() }

        let carried = CGVector(dx: velocity.dx * Self.flickCarry, dy: velocity.dy * Self.flickCarry)

        run(to: shut ? 0 : 1, letGo: (shift, carried))
    }

    /// Lays the book out and hides the cover it stands for, in the one frame.
    private func begin(_ context: UIViewControllerContextTransitioning) {
        #if DEBUG
            let started = CACurrentMediaTime()
            defer { probe?.laidOut(since: started) }
        #endif

        self.context = context

        let container = context.containerView
        let key: UITransitionContextViewKey = opens ? .to : .from

        guard let page = context.view(forKey: key) else { return }

        if opens, let screen = context.viewController(forKey: .to) {
            container.addSubview(page)
            page.frame = context.finalFrame(for: screen)
        }

        // The shelf may have been laid out again under the book, a folding screen opening or shutting.
        if !opens { reveal?() }

        let face = source(.running)
        let cover = BookOpening.cover(in: face, seenFrom: container)
        let frame = cover?.frame ?? face.map { $0.convert($0.bounds, to: container) } ?? Self.away(in: container)
        let ground = context.viewController(forKey: opens ? .from : .to)?.view

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        _ = source(.covered)

        // Only a board with nothing printed on it needs what stands behind it drawn in.
        let picture = cover.map { cover in
            guard cover.isSeeThrough, let ground else { return cover.picture }

            return Self.backed(cover.picture, by: ground, at: container.convert(cover.frame, to: ground))
        }

        let reader = context.viewController(forKey: opens ? .to : .from) as? OpensOntoPage

        book = OpeningBook(
            page: page,
            in: container,
            cover: frame,
            picture: picture,
            paper: paper,
            read: CGFloat(reader?.readShare ?? read),
            pageBefore: OpeningBook.PageBefore(
                isReady: { [weak reader] in reader?.isPageBeforeReady ?? false },
                face: { [weak reader] in reader?.facePageBefore() },
                draw: { [weak reader] context in reader?.drawPageBefore(in: context) }
            ),
            spine: { [weak reader] in reader?.spine }
        )
        // Shut from the screen as it stands, before anything of it moves.
        if !opens { book?.takeLeafBackFromScreen() }
        book?.draw(open: open)
        CATransaction.commit()
    }

    /// The cover laid over what stands behind it, since a board with no artwork yet is see-through.
    private static func backed(_ picture: UIImage, by ground: UIView, at frame: CGRect) -> UIImage {
        let format = UIGraphicsImageRendererFormat()

        format.scale = picture.scale

        return UIGraphicsImageRenderer(size: frame.size, format: format).image { drawn in
            let bounds = CGRect(origin: .zero, size: frame.size)

            drawn.cgContext.addPath(CoverPrint.board(in: bounds))
            drawn.cgContext.clip()
            drawn.cgContext.saveGState()
            drawn.cgContext.translateBy(x: -frame.minX, y: -frame.minY)
            ground.layer.render(in: drawn.cgContext)
            drawn.cgContext.restoreGState()
            picture.draw(in: bounds)
        }
    }

    private func run(to target: CGFloat, letGo: (shift: CGVector, velocity: CGVector)? = nil) {
        clock?.link.isEnabled = false

        guard let view = context?.containerView else { return }

        // UIKit's own update link: a display link added during a frame misses the next one.
        let link = UIUpdateLink(view: view)
        // A book let go near where it will settle still has the finger's shift to lose.
        let distance = letGo == nil ? abs(target - open) : max(abs(target - open), Self.leastLetGoRun)
        let seconds = OpeningMotion.seconds * Double(distance)

        clock = Clock(link: link, from: open, target: target, seconds: seconds, letGo: letGo)
        link.addAction { [weak self] _, info in self?.ticked(at: info.modelTime) }
        link.requiresContinuousUpdates = true
        link.preferredFrameRateRange = Self.frameRates
        link.isEnabled = true
    }

    private func ticked(at now: TimeInterval) {
        #if DEBUG
            let tickStarted = CACurrentMediaTime()
            defer { probe?.ticked(at: tickStarted, open: open) }
        #endif

        guard var clock else { return }

        // Counted from the first frame drawn, and a frame that ran long adds only a frame: the reader
        // lays itself out as it arrives, and a clock that counted that stall would skip the first steps.
        clock.elapsed += clock.lastTick.map { min(now - $0, Self.longestStep) } ?? 0
        clock.lastTick = now
        self.clock = clock

        let ran = clock.seconds > 0 ? min(clock.elapsed / clock.seconds, 1) : 1

        open = clock.from + (clock.target - clock.from) * CGFloat(clock.share(ran))
        shift = clock.shift(ran)
        book?.draw(open: open, shift: shift)

        guard ran >= 1 else { return }

        clock.link.isEnabled = false
        self.clock = nil
        end()
    }

    /// The screen's own rate where it has one to spare; a motion this large shows every frame dropped.
    private static let frameRates = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)

    /// How much of a flick's speed the book carries on with once let go.
    private static let flickCarry: CGFloat = 0.6

    /// The most one frame may move the run on, however long it took to draw.
    private static let longestStep: CFTimeInterval = 1.0 / 30

    /// The least share of a whole run a book let go by a finger takes to settle.
    private static let leastLetGoRun: CGFloat = 0.4

    /// Where a book with no cover on the shelf shuts to: low in the middle of the screen, a fraction of its
    /// size, or nowhere at all for a reader who wants nothing moving, which leaves the page to fade.
    private static func away(in container: UIView) -> CGRect? {
        guard !UIAccessibility.isReduceMotionEnabled else { return nil }

        let bounds = container.bounds
        let size = CGSize(width: bounds.width * awaySize, height: bounds.height * awaySize)

        return CGRect(
            x: bounds.midX - size.width / 2,
            y: bounds.maxY * awayDepth - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    /// How large a book shut away from the screen ends, as a share of the screen.
    private static let awaySize: CGFloat = 0.3

    /// How far down the screen it ends, as a share of its height.
    private static let awayDepth: CGFloat = 0.8

    /// Puts everything back as the run left it: the screen in place, or the cover on the shelf again.
    private func end() {
        guard let context else { return }

        let finished = !context.transitionWasCancelled

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if !opens, finished { _ = source(.done) }

        book?.remove(withPage: !opens && finished)
        book = nil
        CATransaction.commit()
        context.completeTransition(finished)
        #if DEBUG
            probe?.ended()
        #endif
        self.context = nil
    }
}

extension Run: UIViewControllerAnimatedTransitioning {
    func transitionDuration(using context: UIViewControllerContextTransitioning?) -> TimeInterval {
        OpeningMotion.seconds
    }

    func animateTransition(using context: UIViewControllerContextTransitioning) {
        begin(context)
        run(to: opens ? 1 : 0)
    }
}

extension Run: UIViewControllerInteractiveTransitioning {
    func startInteractiveTransition(_ context: UIViewControllerContextTransitioning) {
        begin(context)

        if let followed { follow(grown: followed.grown, moved: followed.moved) }
        if let lateLetGo { letGo(shut: lateLetGo.shut, velocity: lateLetGo.velocity) }
    }
}
