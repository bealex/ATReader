//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import BookKit
import BookStorage
import DesignSystem
import SwiftUI

/// The half of the catalogue that only exists while it is moving.
///
/// Nothing here can be read off a drawing or off the code: what is written is a spring, and what matters
/// is what it does. Every specimen runs on the device, at the speed it runs in the app, and each carries
/// the control that starts it. The books are the library's own views rather than drawings of them, so a
/// specimen that looks right is the shelf looking right.
extension DesignSystemScreen.Component {
    var motionSpecimens: some View {
        VStack(alignment: .leading, spacing: Design.Space.extraLarge) {
            card(
                "Fold",
                "A book turning between the edge it stands on and the face it's taken down for. "
                    + "The hinge is the spine's outer edge, and the cover is folded in behind it."
            ) {
                VStack(alignment: .leading, spacing: Design.Space.extraLarge) {
                    specimen(
                        "Turning, \(Self.seconds(FoldMotion.turningSeconds)) on the shelf, "
                            + "\(Self.seconds(TurningBook.watching)) here"
                    ) {
                        TurningBook()
                    }

                    specimen("The turn, held still") {
                        HStack(alignment: .bottom, spacing: Design.Space.medium) {
                            ForEach([ 0.0, 0.25, 0.5, 0.75, 1.0 ], id: \.self) { turned in
                                DrawnBook(turned: turned, width: Design.Size.cover)
                            }
                        }
                        .accessibilityIdentifier("catalog.fold.strip")
                    }

                    specimen("A whole card, which is what the library is made of") {
                        DrawnCard()
                    }

                    specimen("The library's own list, cards and all") {
                        DrawnLibrary()
                    }

                    specimen("One book put away, which moves every book after it") {
                        PutAwayCard()
                    }
                }
            }

            card(
                "Aside",
                "How a note arrives and leaves. Out of the point it hangs on and back into it, with a "
                    + "bounce on the way out and none on the way back."
            ) {
                specimen(
                    "Showing \(Self.seconds(CalloutMotion.showingSeconds)), "
                        + "hiding \(Self.seconds(CalloutMotion.hidingSeconds))"
                ) {
                    AsideSpecimen()
                }
            }
        }
    }

    private static func seconds(_ value: Double) -> String {
        "\(value.formatted(.number.precision(.fractionLength(0 ... 2))))s"
    }
}

/// A book turning between its edge and its face, with the turn under the reader's own finger.
private struct TurningBook: View {
    /// Four times the shelf's own turn, so every step of it can be watched.
    static var watching: Double { FoldMotion.turningSeconds * 4 }

    @State
    private var turned: CGFloat = 0

    private var width: CGFloat { Design.Size.coverLarge }

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.large) {
            TurnedBook(turned: turned, width: width)
                .frame(height: Design.Size.coverHeight(width: width), alignment: .bottom)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("catalog.fold.book")

            controls
        }
    }

    private var controls: some View {
        HStack(spacing: Design.Space.large) {
            Button {
                withAnimation(.smooth(duration: Self.watching)) { turned = turned > 0.5 ? 0 : 1 }
            } label: {
                Text(verbatim: turned > 0.5 ? "Shelve" : "Take down")
                    .frame(width: Design.Size.avatar * 2)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("catalog.fold.turn")

            Slider(value: $turned, in: 0 ... 1)
                .accessibilityLabel(Text(verbatim: "How far the book has turned"))
                .accessibilityIdentifier("catalog.fold.turned")
        }
    }
}

/// The book as it turns: every step of an animation handed to the book in turn.
///
/// A view of its own, because SwiftUI steps an animation through a view's body but hands a UIKit view
/// only the value it ends on.
private struct TurnedBook: View, Animatable {
    var turned: CGFloat
    let width: CGFloat

    nonisolated var animatableData: CGFloat {
        get { turned }
        set { turned = newValue }
    }

    var body: some View { DrawnBook(turned: turned, width: width) }
}

/// One moment of the turn, drawn by the library's own book rather than by a stand-in for it.
private struct DrawnBook: UIViewRepresentable {
    let turned: CGFloat
    let width: CGFloat

    private var standing: CGFloat { Design.Size.coverHeight(width: width) }

    private var edge: CGFloat { Shelf.spineWidth(of: Specimen.book, cover: width) }

    func makeUIView(context: Context) -> BookView { BookView() }

    func updateUIView(_ view: BookView, context: Context) {
        view.show(BookView.Contents(
            stands: .book(
                Specimen.book,
                number: 3,
                title: "Second Winter",
                marks: CoverView.Marks(reading: ReadingMark(Specimen.book))
            ),
            edge: edge,
            face: width,
            standing: standing,
            box: standing
        ))
        view.turned = turned
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: BookView, context: Context) -> CGSize? {
        CGSize(width: Hinge(edge: edge, face: width, turned: turned).width, height: standing)
    }
}

/// One author's card, drawn by the library's own views, with a control to turn the shelf round.
private struct DrawnCard: View {
    @State
    private var showsEveryCover = false

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.large) {
            Card(showsEveryCover: showsEveryCover)
                .frame(height: AuthorCardView.height(Specimen.card(showsEveryCover), across: Card.width))
                .frame(width: Card.width)

            Button {
                withAnimation(FoldMotion.turning) { showsEveryCover.toggle() }
            } label: {
                Text(verbatim: showsEveryCover ? "Shelve the read ones" : "Take them all down")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("catalog.shelf.turn")
        }
    }

    /// The card itself, which is the library's own view rather than a drawing of it.
    private struct Card: UIViewRepresentable {
        let showsEveryCover: Bool

        /// What the catalogue gives a card, which is about what the library gives one on a phone.
        static let width = Design.Space.unit * 106

        func makeUIView(context: Context) -> AuthorCardView { AuthorCardView() }

        func updateUIView(_ view: AuthorCardView, context: Context) {
            view.turn(to: Specimen.card(showsEveryCover), animated: context.transaction.animation != nil)
        }
    }
}

/// The library's list itself, with invented authors on it, so the one screen that needs a signed-in
/// account to reach can be looked at without one.
private struct DrawnLibrary: View {
    @State
    private var open: Set<String> = []

    var body: some View {
        LibraryList(
            cards: Specimen.shelves.map { Specimen.card($0, showsEveryCover: open.contains($0)) },
            chrome: LibraryList.Chrome(empty: nil),
            onOpen: { _, _ in },
            onName: { turn($0) },
            onTurn: { turn($0) },
            bookMenu: { _, _ in nil },
            runMenu: { _ in nil },
            authorMenu: { _ in nil },
            onRefresh: {}
        )
        .frame(height: Design.Space.unit * 150)
        .accessibilityIdentifier("catalog.library")
    }

    private func turn(_ author: String) {
        withAnimation(FoldMotion.turning) {
            if open.contains(author) { open.remove(author) } else { open.insert(author) }
        }
    }
}

/// A run long enough to wrap, with its last book standing out, and the menu that puts that one away.
///
/// What the library does when a reader is done with a book: the cover turns onto its edge, everything
/// after it closes up, and whatever no longer fits a row moves to the row above.
private struct PutAwayCard: View {
    @State
    private var away: Set<Int> = []

    private static let width = Design.Space.unit * 106

    var body: some View {
        Card(away: away) { id, isAway in
            if isAway { away.insert(id) } else { away.remove(id) }
        }
        .frame(height: AuthorCardView.height(Specimen.longCard(away: away), across: Self.width))
        .frame(width: Self.width)
        .accessibilityIdentifier("catalog.putaway")
    }

    /// The card itself, turned the way the list turns one: whenever a book changes which way it stands.
    private struct Card: UIViewRepresentable {
        let away: Set<Int>
        let put: (Int, Bool) -> Void

        func makeUIView(context: Context) -> AuthorCardView { AuthorCardView() }

        func updateUIView(_ view: AuthorCardView, context: Context) {
            let contents = Specimen.longCard(away: away)

            view.shelf.bookMenu = { work, hand in Self.menu(for: work, hand: hand, put: put) }

            if context.coordinator.away == away {
                view.show(contents)
            } else {
                view.turn(to: contents, animated: true)
            }

            context.coordinator.away = away
        }

        func makeCoordinator() -> Holder { Holder() }

        /// Which books were away when this card was last given any, so an update that changed none of
        /// them redraws rather than starting a turn.
        @MainActor
        final class Holder {
            var away: Set<Int>?
        }

        private static func menu(for work: Book, hand: BookInHand, put: @escaping (Int, Bool) -> Void) -> UIMenu {
            UIMenu(children: [
                UIAction(title: "Put the book away", image: UIImage(systemName: "books.vertical")) { _ in
                    hand.settled { put(work.id, true) }
                },
                UIAction(title: "Take it back down", image: UIImage(systemName: "book")) { _ in
                    hand.settled { put(work.id, false) }
                },
            ])
        }
    }
}

/// Everything the catalogue's books are. Invented, and obviously so: nothing the service returned ever
/// goes in the repository.
@MainActor
enum Specimen {
    /// A cover invented on the spot, so a spine has something to be a blur of and a cover something to
    /// be a picture of. Nothing the service returned ever goes in the repository, this included.
    static let artwork = URL(filePath: "/specimen/cover")

    /// Painted into the shared cache the first time anything asks, since everything that draws a book
    /// reads that cache rather than the network.
    static func paint() {
        guard CoverImages.image(for: artwork) == nil else { return }

        let size = CGSize(width: Design.Space.unit * 100, height: Design.Space.unit * 150)
        let painted = UIGraphicsImageRenderer(size: size).image { context in
            let colours = [ UIColor.systemIndigo.cgColor, UIColor.systemOrange.cgColor ]

            guard
                let gradient = CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: colours as CFArray,
                    locations: [ 0, 1 ]
                )
            else { return }

            context.cgContext.drawLinearGradient(
                gradient,
                start: .zero,
                end: CGPoint(x: size.width, y: size.height),
                options: []
            )
            UIColor.black.withAlphaComponent(0.7).setFill()
            context.fill(CGRect(x: 0, y: size.height * 0.55, width: size.width, height: size.height * 0.12))
            UIColor.white.withAlphaComponent(0.8).setFill()
            context.fill(CGRect(x: size.width * 0.15, y: size.height * 0.2, width: size.width * 0.5, height: 12))
        }

        CoverImages.remember(painted, for: artwork)
    }

    static let book = Book(
        id: 2,
        title: "Second Winter",
        authorLine: "Author Name",
        coverURL: artwork,
        annotation: nil,
        seriesTitle: "Name of the series",
        textLength: 700_000,
        readingProgress: 0.47
    )

    /// Two authors, so a list of them has something to lay out.
    static let shelves = [ "one", "two" ]

    static func card(_ showsEveryCover: Bool) -> AuthorCardView.Contents {
        card("catalogue", showsEveryCover: showsEveryCover)
    }

    static func card(_ id: String, showsEveryCover: Bool) -> AuthorCardView.Contents {
        paint()

        return AuthorCardView.Contents(
            id: id,
            name: "Author Name",
            shelf: ShelfView.Contents(
                runs: [
                    ShelfRun(
                        id: "one",
                        title: "Name of the series",
                        slots: [
                            .book(volume(1, length: 300_000), number: 1, title: "First Winter", isShelved: true),
                            .book(volume(2, length: 700_000), number: 2, title: "Second Winter", isShelved: true),
                            .missing(3),
                            .book(volume(4, length: 1_200_000), number: 4, title: "Fourth Winter", isShelved: false),
                        ]
                    )
                ],
                alone: [ .book(volume(5, length: 500_000), number: nil, title: "On Its Own", isShelved: true) ],
                coverWidth: Design.Size.gridCover,
                showsEveryCover: showsEveryCover
            )
        )
    }

    /// A run of fourteen, which wraps onto a second row, with one in the middle standing out.
    ///
    /// The middle rather than the end, because that is where putting a book away costs something: every
    /// book after it closes up, and whatever no longer fits a row moves to the row above.
    static let standingOut = 6

    static func longCard(away: Set<Int>) -> AuthorCardView.Contents {
        paint()

        let volumes = (1 ... 14).map { number -> SeriesSlot in
            let book = volume(number, length: 300_000 + number * 60_000)

            return .book(
                book,
                number: number,
                title: "Winter \(number)",
                isShelved: number != standingOut || away.contains(number)
            )
        }

        return AuthorCardView.Contents(
            id: "putaway",
            name: "Author Name",
            shelf: ShelfView.Contents(
                runs: [ ShelfRun(id: "one", title: "Name of the series", slots: volumes) ],
                alone: [],
                coverWidth: Design.Size.gridCover,
                showsEveryCover: false
            )
        )
    }

    private static func volume(_ id: Int, length: Int) -> Book {
        Book(
            id: id,
            title: "Title of the book",
            authorLine: "Author Name",
            coverURL: artwork,
            annotation: nil,
            seriesTitle: "Name of the series",
            textLength: length,
            readingProgress: 0.47
        )
    }
}

/// An aside called up off a point and put away again.
private struct AsideSpecimen: View {
    private struct Note: Identifiable {
        let id = 0
    }

    @State
    private var note: Note?

    /// A whole aside's depth above the button at the foot of the panel.
    private static let depth = Design.Size.calloutDepth + Design.Size.touch

    /// Just above that button, so the aside opens upwards into the room there.
    private var point: CGRect {
        CGRect(origin: CGPoint(x: Design.Size.callout / 2, y: Self.depth - Design.Size.touch), size: .zero)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Design.Surface.fill

            Button {
                withAnimation(note == nil ? CalloutMotion.showing : CalloutMotion.hiding) {
                    note = note == nil ? Note() : nil
                }
            } label: {
                Text(verbatim: note == nil ? "Show" : "Hide")
            }
            .buttonStyle(.bordered)
            .padding(.bottom, Design.Space.large)
            .accessibilityIdentifier("catalog.motion.aside")
        }
        .frame(width: Design.Size.callout, height: Self.depth)
        .callout(over: point, item: $note, ground: Self.ground) { _ in
            Callout(text: Self.prose, onClose: { note = nil })
                .accessibilityIdentifier("catalog.motion.aside.presented")
        }
    }

    private static var ground: Color {
        Callout<EmptyView>.surface(over: Design.Surface.card, with: .primary)
    }

    private static let prose = """
        An aside grows out of the point it hangs on and goes back into it, so it reads as that point \
        opening rather than as a card arriving from nowhere.
        """
}
