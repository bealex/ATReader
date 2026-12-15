# Bookhold

An iOS reader client for [author.today](https://author.today): sign in, read your library, search the
catalogue, follow the charts.

Nine modules. Eight packages under `Frameworks/` hold everything that isn't a screen, and `Code/` holds
the screens, the session and the wiring between them.

```
BookKit            what a book is, and every protocol the others meet at. Foundation only.
DesignSystem       the lattice, five colours, nine roles. Knows nothing about books.
BookFormats        reading a book out of a file: FB2, EPUB or Markdown. → BookKit
BookStorage        one SQLite file, covers, keychain.   → BookKit
BookRenderer       typography, pagination, the page.    → BookKit
AuthorTodayBooks   the service's shapes as one Book.    → BookKit, AuthorToday
AuthorToday        HTTP, models, decryption.
Litres             signing in, the reader's own shelf, downloads. Foundation only.
OPDS               searching a catalogue, and the file behind a hit. Foundation only.
Code/              screens, session, sweep, composition.
```

`Scripts/check-modules.sh` holds the rules the compiler can't: nothing that models a book or meets a
service draws one, only `AuthorTodayBooks` meets `AuthorToday`, and `BookRenderer` never sees
`DesignSystem`, because the reader page is set by whoever is reading.

## Before you change anything

- The Xcode project is generated. Edit `project.yml`, then run `xcodegen generate`. Never hand-edit
  `Bookhold.xcodeproj`, because the next generate erases your changes.
- New files need no project edit, since `Code/` and `Tests/` are directory-globbed. A new *directory*
  outside those roots does.
- Signing is manual everywhere and must stay that way. The team ID lives in the gitignored
  `Local.xcconfig`, never in `project.yml`. Debug and Release both sign for development, so a Release
  build installs on a device; only `app.sh archive` signs for the App Store. See the README's Signing
  section.

## Building, running and testing

`Scripts/app.sh` is the only way to build, install or test this project. Never call `xcodebuild`,
`swift test`, `simctl` or `devicectl` to do any of those. Driving a simulator that's already
running is separate: `simctl io … screenshot` is still how you watch a gesture mid-flight.

It regenerates the Xcode project when `project.yml` is newer, so a build needs no `xcodegen` step of
its own.

- `Scripts/app.sh build` compiles. Add `-d` for hardware and `--release` for the Release configuration;
  both default to a simulator in Debug.
- `Scripts/app.sh deploy` builds, installs and launches. With no target it goes to the device `.env`
  names as `AT_DEVICE_ID`, or to a simulator when it names none; `-s` and `-d` still choose.
- `Scripts/app.sh test` runs the package unit tests and everything in the Xcode project. `--unit` and
  `--ui` pick one, `--only SPEC` runs a single target or suite, and `--build-only` with `--no-build`
  splits building the tests from running them. **`--unit` is the packages alone.** The app's own unit
  tests are a target in the project, so `BookholdTests` runs under `--ui`, and `--only BookholdTests`
  is how to run them without waiting out the UI suite. The UI tests always run on a simulator, `-d`
  or not.
- `Scripts/app.sh testflight` raises the build number in `project.yml`, archives for the App Store and
  uploads to TestFlight; `archive` and `upload` do the two halves. Commit the raised build number
  afterwards, since App Store Connect refuses one it has seen.
- `Scripts/app.sh clean` removes `build/`.

In a CodingUI session the devtools' `device_deploy` and `signing_doctor` are MCP tools of the `devtools`
server; the Duo is "Nano iPhone Duo".

**Timing something on the phone** can't go through Instruments from here: `xctrace` sees the phone as
offline while `devicectl` reaches it. A temporary probe that writes to the app's Documents, a `deploy
--release`, real taps, and `xcrun devicectl device copy from --domain-type appDataContainer` to fetch
the file is what worked. The simulator runs at 60 Hz on the Mac's GPU, so its frame timings don't
carry over.

**Run the tests in the background and keep working.** A suite takes minutes, so start it in the
background and spend the wait on documentation, a deslop pass, a commit, or the next piece of the
task.

What may not fill that wait is another build against the same derived data: `build`, `deploy` and a
second `test` all use `build/dd`, and one building under another fails it in ways that read as real
failures. There are two ways round it, and editing files rather than compiling them is always safe.

- `DD=build/dd-something` gives a run derived data of its own, which is what lets two invocations
  overlap. A build from nothing takes about half a minute, so a second path costs little.
- `--parallel` runs a suite's classes at once on simulator clones. **It does not work here**: the
  tests that import a book (`BookFileTests`, `BookmarkUITests`) share that state and fail under it,
  and cloning cost ten minutes against one for the same suites run in order. Making them safe to run
  at once is a job of its own.

**Where the time actually goes**, measured rather than guessed: a build from empty derived data is
26 seconds, the 227 unit tests run in 15, and the four reader UI tests take 75 because each launches
the app and waits for the library. Nothing is slow about compiling. A run that takes minutes is
booting a simulator or cloning one, so the thing to keep warm is the simulator, and the thing to
avoid is cloning it.

Every run prints one line per phase and a final `RESULT` line, and writes the full log under
`$TMPDIR/bookhold-logs`. When the summary isn't enough, read that log instead of reaching for the
underlying tool.

`deploy -d` with no `AT_DEVICE_ID` refuses to choose between several connected devices, so pass
`--device-id` when more than one is plugged in. Release signs with the development profile, there
being no distribution one yet, so it installs on hardware like Debug does.

## Style

Follow `~/Programming/_Scripts/Instructions/CLAUDE.CodeStyle.md` and `CLAUDE.SwiftUIStyle.md`. The parts
this codebase leans on hardest:

- Screens are namespace enums with `Model` and `Component` inside, split across
  `<Screen>.Model.swift` and `<Screen>.Component.swift`. The reader is a UIKit `Controller` instead,
  so a book opens without building a SwiftUI graph; see `Documentation/Reader.md`.
- `@Observable @MainActor final class Model` with `private(set)` state. Never `ObservableObject`.
- `Mutex` (from `Synchronization`) for shared mutable state. No `@unchecked Sendable`, no
  `nonisolated(unsafe)`.
- Every interactive element gets an `.accessibilityLabel()`; decorative views get
  `.accessibilityHidden(true)`.
- Log through Memoirs, never `OSLog`'s `Logger`: a `TracedMemoir(label:)` per type over
  `AppMemoir.root` in the app, or the package's own `rootMemoir`. The label becomes the os_log
  category. Interpolate with `\(safe: …)`; a bare interpolation is marked sensitive.

- **A component goes in `DesignSystem`, and if one is there already you use it.** Never draw a second
  capsule, ring or circular mark. What may not go there is knowledge of what a book is: that package
  cannot see `BookKit`, so book-shaped views live in `Code/Components` and are built from the generic
  ones. See `Documentation/DesignSystem.md`.
- **Every length and text style in the app has a name.** `Design.Space`, `Radius`, `Size` and `Style`,
  never a literal. `Scripts/check-design.sh` fails the build on a number written into a view. The
  reader page is exempt, since its type and margins belong to whoever is reading.

Run `Scripts/check.sh` before you call a change done (`--fix` applies formatting). It gates
swift-format, SwiftLint, shell scripts and the String Catalogs in one pass. Never invoke
`swift-format` or `swiftlint` directly. The style scripts, `check.sh` and `land.sh` are wrappers of
the shared devtools, github.com/bealex/devtools in `~/Programming/_Scripts`, whose rules every project
shares; `.devtools` holds this project's folders and steps, and a change to a rule goes there.

## Writing

**Every piece of prose a human will read gets a deslop pass before it counts as done.** That means the
README, everything under `Documentation/`, `TODO.md`, this file, commit messages and PR descriptions.
Run the `deslop` skill and apply what it finds instead of eyeballing it.

The patterns this repository keeps producing, worst first:

- **Em-dashes bolted onto sentences.** The first draft of the docs had 112 of them. Use a full stop when
  the aside is its own claim, a colon when it explains the clause before it, a comma when it is genuinely
  parenthetical.
- **Mid-sentence bold** used to sell a phrase. Bold belongs on list-item leaders and headings. Let
  sentence position carry the emphasis instead.
- **Filler openers**: "it's worth noting", "worth knowing", "worth recording". Say the thing.
- **"Not X, it is Y"** where the negation adds nothing. Keep the positive half.
- **Prose with no contractions**, which reads like a specification rather than a person.
- **The same point restated across sections.** Say it once, in the strongest place, and link to it from
  the others.

## Localization

English is the source language; Russian is a full second locale. Every user-facing string must be
localized and translated, and `Scripts/check.sh` fails the build if any string is missing or needs
review.

- App strings live in `Code/Resources/Localizable.xcstrings`.
- Strings the package owns (enum titles, error messages) live in its own catalog and are read with
  `String(localized: "…", bundle: .module)`.
- String extraction happens when the project is opened or built in the Xcode GUI, not on a `xcodebuild`
  command-line build, so a headless workflow never sees new keys appear. Either open the project in
  Xcode to let it extract and then fill in the `ru` values, or add the entry and its translation to the
  catalog by hand. Run `Scripts/check.sh` afterwards either way; it fails on any untranslated string,
  which is what catches keys that appeared without a translation.
- Interpolated keys use the non-positional form Swift generates (`"Rank %lld. %@, %@"`); the Russian
  value may reorder with `%1$@`-style positions.

Book content is Russian; the chrome around it isn't. Don't "fix" Russian titles coming back from the
service.

## Configuration

The two author.today service constants aren't in the repository. They live in a gitignored `.env`
(template: `.env.example`), and `Scripts/gen-secrets.sh` turns them into a gitignored Swift file during
the build. Never inline them into source. That's the whole point of the arrangement, and the reason is
licensing rather than secrecy. An unconfigured build must keep working for everything except chapters.

## Never commit

- **Service content.** No captured API responses, no real book text, titles, covers or author names,
  in fixtures, tests, previews or docs. Tests use generated nonsense; see `ChapterDecryptorTests`.
  A page reported off a device goes in the gitignored `Fixtures/Reports/`, and nothing quotes it.
- **Credentials.** Test account details reach the tests through the environment only
  (`AT_TEST_LOGIN`, `AT_TEST_PASSWORD`, `AT_TEST_CODE`, `AT_TEST_TOKEN`), never through source.

## Things that will bite you

- **The library's books are drawn, not composed.** The shelf is a `UICollectionView` whose cells draw
  their own books: `ShelfLayout` says where each stands, `SpinePrint` prints a spine into a picture and
  `Hinge` turns it. A book that lands in a different row when a run refolds has to keep its own view or
  it cannot turn, which is the whole reason it isn't SwiftUI. Menus are `Deed` values so the shelf and
  the rows set out the same one, and the zoom into a book needs the stand-in described in
  `Documentation/Architecture.md`.
- **A collection view will not carry a card from one height to another.** Whichever way the change is
  made, a compositional layout recomputes and lands every card in one frame. The card owns its height,
  the layout is told it as `.absolute`, and the turn's clock invalidates the layout each frame. Asking
  the cell instead, through self-sizing, crashes: the answer comes from a running clock, so it differs
  every time the layout asks, and the collection view recurses until it trips its own assertion.
- **A collection view puts its layout attributes back on every pass.** A transform or an alpha set on a
  cell or a supplementary view is wiped the next time the layout runs, and a card changing height runs
  it every frame. Anything moved on a clock has to be moved inside the cell's own view.
- **`LENGTH` over a SQLite text column counts characters.** A library of Russian books measured that way
  comes out at half its size, Cyrillic being two bytes a character in UTF-8. `LENGTH(CAST(x AS BLOB))`
  counts bytes, and `DiskSpace.taken(by:)` is what answers how much room anything takes.
- **A model a view holds compares every field.** SwiftUI decides whether to redraw a row by comparing
  the values its view stores, so an id-only `==` on `WorkSummary` or `WorkMetaInfo` tells it a book is
  unchanged when its progress, badges and dates have all moved, and the row keeps yesterday's copy for
  as long as it lives.
- **The service's JSON is loosely typed.** `twoFactorType` is the string `"Email"` when a challenge is
  pending and the *number* `0` when it isn't. Enums that mirror service values conform to
  `DefaultingDecodable` so unknown members fall back instead of throwing. When you add a model, assume
  the field can be absent, null, or a type you didn't expect.
- **Chapter text is encrypted, and the key includes the signed-in account id.** A chapter fetched as a
  guest and the same chapter fetched signed-in don't share a key. See
  `Documentation/ChapterEncryption.md`.
- **The reader breaks its own lines.** `ColumnComposer` marks the break points, costs every arrangement
  of a paragraph's breaks and settles how each line is filled; CoreText only measures and draws, from
  the same text either way, so what is costed is what is shown. SwiftUI can't justify text, and letting
  CoreText pick the breaks would split a word at a soft hyphen without drawing the hyphen. Drawn text
  is invisible to VoiceOver, so `ChapterPageView` publishes the page's text as its own accessibility
  label. Keep that in step with any drawing change.
- **The service hands a device's own reading position back to it.** `/v1/reader/update-progress` is
  kept, as a percentage dated a moment after the device's own write, and adopting it puts the reader a
  page back. The position a device shows comes from `LocalStore`; `LibraryScreen.Model.adopts` takes
  the service's only for reading done elsewhere. See the note in `Documentation/API.md`.
- **A book from a file is numbered below zero, from its fingerprint.** The service counts works up
  from one, so an imported book takes a block below zero worked out from its fingerprint, the same on
  every device, and its chapter ids come from inside that block. Ask
  `LocalBooks.isLocal` before calling the service about a book: its text is on the device and nowhere
  else, and there's nothing on the other end to answer.
- **A path through the app's container is worthless in the next run.** The container's UUID changes
  with every install, so nothing that outlives the process may be filed under a path to a local book's
  file, cover or pictures. File it under the book's id instead. See the container section in
  `Documentation/LocalBooks.md` for what this already cost.
- **What arrives from iCloud is written through `takeRemote…`.** Those are the store's only writes
  that don't announce a `ReadingChange`; anything else that writes another device's change sends it
  straight back. See `Documentation/Sync.md`.
- **`LocalStore` is one SQLite file and the app's first source for everything.** Books, contents,
  chapter bodies and reading positions live there, and screens draw from it before the service answers.
  A change that only writes to the service leaves the app wrong offline.
- **The reader's page is sized from the window, never from the layout.** Its size and the device insets
  come from the window; a size that follows the safe area moves the text every time a toolbar appears.
- **The reader's position is a character offset, not a page number.** Changing the font re-paginates,
  and a page index means nothing across a restyle.
- **A page's colours are laid on when it is drawn, never when it is set.** The system turns the app
  to the other appearance and photographs it as it leaves the screen, waiting for nothing, so a theme
  has to be a redraw. Set pages with `ReaderSettings.layoutStyle(on:)` and hand the palette to
  `ChapterLayout.draw(_:palette:)`; a colour written into the lines brings back a page half changed.
- **A prepared chapter is kept as bytes in a layout of our own.** Adding a field to `Paragraph`,
  `BookTable` or `ChapterContent` means writing and reading it in `ChapterContent+Packed.swift` and
  raising that file's version, or the field is silently lost the next time a book opens.
- **`ChapterTextStyle.font` builds a font every time it's asked.** So does `pageLine`, which asks
  it. Take them once before a loop over paragraphs: a long chapter has thousands, and the phone runs
  the Debug build, where a per-character or per-paragraph call costs several times what it should.
- **A layer that has only ever stood at no opacity lends out empty contents.** Its `contents` are
  there, and another layer given them shows nothing. Mark it for display and draw it again before
  borrowing, as `PageSlot.drawnText` does for the page on the back of an opening book's cover.
- **A `.task` on the window group's content runs once a window.** So does everything else hung there,
  and each window's models are copies of the one store. Gate launch work by hand, write only what a
  window changed, and say so through `BookInbox.libraryChanged(by:)`. See "Several windows" in
  `Documentation/Architecture.md`.
- **SwiftUI ignores a `UIImage`'s cap insets.** `Image(uiImage:).resizable()` scales a stretchable
  picture whole, corners and all. Pass the insets to `resizable(capInsets:resizingMode:)`, as
  `CoverImage` does for `CoverPrint.blank`. A `UIImageView` respects them on its own.
- **A view at no opacity is still there.** Hiding chrome with `.opacity(0)` leaves every button of it
  in the accessibility tree: VoiceOver reads them out and a UI test finds them by name.
  `.accessibilityHidden()` does not reach through `GlassRow`, whose buttons sit under `.glassEffect`.
  Build the thing only while it is shown and keep the fade as a transition.
- **An iPhone runs this app at 60 Hz unless asked for more.** `CADisableMinimumFrameDurationOnPhone` in
  the Info.plist lifts the cap, and a frame clock still has to ask for 120 with `preferredFrameRateRange`.
  Without either, the book opened at 48 fps on a 120 Hz screen.
- **UI-test environment variables need a `TEST_RUNNER_` prefix** to reach the test process;
  `xcodebuild` strips it.
- **A `didSet` that assigns to its own property recurses forever on an `@Observable` class.** The macro
  rewrites the property as a computed pair, so the assignment runs the observer again. It builds clean
  and every unit test passes; it dies on the stack guard the first time a view sets it. Clamp the value
  where it is handed over instead.
- **The tabs are only a `tabBar` to a UI test on a phone.** Given room to spare they stand in a pill at
  the top, which `app.tabBars` does not match at all. `app.tab(_:)` in `TabFinding.swift` looks in both
  places; the rest of the UI suite is still written for a phone-shaped screen.
- **`UserDefaults` reads `-key value` launch arguments,** which is the easy way to drive reader
  settings from `simctl` without touching the UI. It only works if the default is read with a coercing
  accessor like `double(forKey:)` rather than `object(forKey:) as? Double`. The typesetting ones are
  laid over every screen's values at launch, so the appearance form still moves them afterwards.
- **Form cells aren't instantiated offscreen.** A UI test looking for a control below the fold has to
  scroll first; `waitForExistence` alone won't find it.

## Documentation

`Documentation/` describes how the app works **now**: the API reference, the encryption scheme, the
architecture, the reader, books opened from a file, the testing setup. Read `Documentation/API.md`
before touching the client, since the service has no official spec and those notes were expensive to
get. Read `Documentation/Reader.md` before touching layout, pagination or the page turn.

These documents are rewritten when the code changes, never appended to. Anything historical or
append-only goes in `Documentation/History/<YYYY-MM>/<YYYY-MM-DD>.md` instead, one file per day in a
directory per month: what happened that day, findings, measurements, approaches that failed. Keep the
main documents short enough that someone will read them.
