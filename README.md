# Bookhold

> **This is not a real project.** It's a test app, built for the fun of working through it with a
> coding agent. It's for personal use only and isn't ready for publishing. Treat it as an experiment
> rather than as software anyone should depend on.

An iOS reader for [author.today](https://author.today): sign in, browse your library, search the
catalogue, follow the charts, and read.

## Configuration

Browsing, search and the charts work out of the box. Reading chapters needs two values this repository
doesn't ship.

```sh
cp .env.example .env      # then fill in the two values
```

author.today encrypts chapter bodies, and the decryption key comes from two constants its own Android
client is built with:

| Variable | What it is |
| --- | --- |
| `AT_CERTIFICATE` | The client certificate string. Sent as `X-AT-Certificate` (SHA-1, uppercase hex), and used unhashed in the key derivation. |
| `AT_CHAPTER_SALT` | A fixed 16-character salt, the third field of that derivation. |

Where to get them:

1. From author.today's Android APK, where they originate. Unpack it and read the two strings out of
   the client.
2. From [Elib2Ebook](https://github.com/OnlyFart/Elib2Ebook) (GPL-3.0), which extracted them already.
   Its author.today chapter decoding holds the certificate constant and the salt.

See [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) for licence details.

`.env` is gitignored. `Scripts/gen-secrets.sh` reads it during the build and writes a gitignored Swift
file. Without it the app still builds and runs, and says plainly that it can't open chapters.

## Documentation

`Documentation/` holds what was learned building this: the API reference, the chapter-encryption
scheme, the architecture, the reader, books opened from a file, and the testing setup. It describes how
the app works now. What happened on the way, with the dead ends and the measurements, is a dated
journal under [Documentation/History/](Documentation/History). Start at
[Documentation/README.md](Documentation/README.md). Working rules for changing this codebase are in
[CLAUDE.md](CLAUDE.md).

## Layout

```
Bookhold/
├── Code/                     # the app (SwiftUI, iOS 26)
│   ├── App/                  # entry point, root screen, routing
│   ├── Components/           # shared row/cover views, the drawn page, the page turn
│   ├── Screens/              # one folder per screen: <Name>.Model.swift + <Name>.Component.swift
│   ├── Services/             # session, keychain, local store, covers, reader engine
│   │   └── FB2/              # books opened from a file: the archive, the parser, the import
│   └── Resources/            # Localizable.xcstrings (en source, ru translation)
├── Frameworks/
│   └── AuthorToday/          # the API client, as a standalone SwiftPM package
├── Tests/BookholdTests/      # the app's own suites: typesetting, import, images
├── Tests/BookholdUITests/    # XCUITest suites
├── Fixtures/                 # book text kept out of git; see Fixtures/README.md
├── Documentation/            # how the app works now, plus a dated journal under History/
├── Scripts/                  # format / lint / check wrappers
└── project.yml               # XcodeGen. The project file is generated, never edited by hand
```

Regenerate the Xcode project after changing `project.yml` or adding files:

```sh
xcodegen generate
```

## Building and testing

`Scripts/app.sh` covers all of it and regenerates the project when `project.yml` is newer, so none of
these need an `xcodegen` step first. `Scripts/app.sh --help` lists the rest.

```sh
Scripts/app.sh build                # simulator, Debug
Scripts/app.sh deploy               # build, install and launch on the device .env names
Scripts/app.sh deploy --simulator   # or on a simulator, which is also where it goes with no device named
Scripts/app.sh test --unit          # package unit tests

# UI tests (the catalogue suite runs against the live service with a guest token)
Scripts/app.sh test --only BookholdUITests/CatalogUITests
```

Every run prints a line per phase and keeps the full log under `$TMPDIR/bookhold-logs`.

The signed-in suites read credentials from the environment so none are committed:
`AT_TEST_LOGIN`, `AT_TEST_PASSWORD`, `AT_TEST_CODE` (two-factor), `AT_TEST_TOKEN`.

Style is enforced by `Scripts/check.sh` (`--fix` to apply).

## Signing

Signing is manual everywhere; nothing is automatic. Simulator builds need no setup, because Xcode signs
those ad-hoc regardless of the configured identity.

To build for a device, fill in your own team and profile in `.env`:

```sh
cp .env.example .env
# then set AT_DEVELOPMENT_TEAM and AT_PROVISIONING_PROFILE_DEV
```

`.env` carries every local value this project needs, the service constants included, and is gitignored.
`Scripts/gen-signing.sh` turns the two signing ones into `Local.xcconfig` before each build, which it
must do there rather than in a build phase: a project-level xcconfig is read before any phase runs.

`Bookhold.xcconfig` is committed, defaults both to empty and includes `Local.xcconfig` if it is there,
so a fresh clone builds for the Simulator with no local setup. Neither the team ID nor the profile name
is committed, and neither is the file they are written to.

| Configuration | Identity | Profile |
| --- | --- | --- |
| Debug | `Apple Development` (`iPhone Developer` on device) | `$(AT_PROVISIONING_PROFILE_DEV)` |
| Release | `$(AT_RELEASE_IDENTITY)`, `iPhone Developer` by default | `$(AT_RELEASE_PROFILE)`, the development one by default |

Release signs for development, so an optimised build installs on a device. `Scripts/app.sh archive`
sets the two variables to `Apple Distribution` and the profile `.env` names as
`AT_PROVISIONING_PROFILE_STORE`. It passes them on the command line, where they reach only the app:
signing settings passed there would reach the package targets too, which reject a profile.

### iCloud

Reading syncs across devices through CloudKit once `.env` names `AT_ICLOUD_CONTAINER`. Before you set
it, add iCloud (CloudKit, that container) and Push Notifications to the app id and regenerate both
profiles. Until then the build carries no entitlements and doesn't sync. See
[Documentation/Sync.md](Documentation/Sync.md#signing).

### Shipping to TestFlight

`Scripts/app.sh testflight` raises the build number, archives into the folder Xcode's Organizer reads
and uploads the result. Uploading needs an App Store Connect API key: `.env` names it as `ASC_KEY_ID`,
`ASC_ISSUER_ID` and `ASC_KEY_PATH`, and the `.p8` file goes in the gitignored `Keys/`. It writes the
export options into `build/` from `.env`, so the team ID stays out of the repository.

## The AuthorToday package

The API has no published specification, but the service ships an OpenAPI document at
`https://api.author.today/swagger/docs/v1`, with a human-readable index at
`https://api.author.today/help`. That document is the source of truth for the request and response
shapes modelled here.

Only `X-AT-Certificate` is load-bearing: the server binds each chapter's encryption key to the
certificate the request claims, so without it a chapter arrives intact but undecryptable. The
`User-Agent` names this app and the service ignores it.

| Header | Value | Required? |
| --- | --- | --- |
| `Authorization` | `Bearer <token>`, or `Bearer guest` when signed out | yes |
| `X-AT-Certificate` | uppercase hex SHA-1 of the app certificate | yes, to read chapters |
| `User-Agent` | `Bookhold/<version> (build <n>; iOS <n>)` | no |

Endpoints in use: `account/login-by-password`, `account/current-user`, `account/refresh-token`,
`account/user-library`, `account/update-library-state`, `catalog/search`, `work/tile-views`, `work/genres`,
`work/{id}/details`, `work/{id}/content`, `work/{workId}/chapter/{chapterId}/text`,
`reader/start/{workId}/{chapterId}` and `reader/update-progress`. Search by text goes to the website's
`/search` page instead, since the API has none.

### Signing in

`login-by-password` answers with a token. When the account has a second factor it answers instead with
no token and a `twoFactorType` of `Email` or `Code`; repeat the call with `code` set to what the reader
received. A successful sign-in may also return a `trustedCode`, and storing it lets the same device
skip the challenge next time.

Tokens last a day and live in the keychain, never in user defaults. The client renews one before it
expires, and again behind any request the service rejects, so the app stays signed in the way the web
site does. Only a token the service actually rejects returns the reader to the sign-in screen.

### Chapter bodies

Chapter text arrives encrypted. Each response carries `text` (base64) and a per-chapter `key`, and the
decryption key is derived from both of those plus the reader's account id. A chapter fetched as a guest
and the same chapter fetched while signed in therefore don't share a key:

```
secret  = reverse(key) + ":" + (userId ?? "Guest") + ":" + <fixed salt> + ":" + <certificate>
aesKey  = first 16 bytes of uppercase-hex MD5(secret)
plain   = AES-128-CBC-decrypt(base64Decode(text), key: aesKey, iv: aesKey)   // PKCS#7
```

`ChapterDecryptor` implements this and `ChapterHTML` flattens the resulting markup into paragraphs.
The unit tests round-trip generated text through the real derivation, so they cover the algorithm
without storing anything belonging to the service.

## Reading

The reader paginates rather than scrolls, breaks its own lines, and gives the page the whole screen:
the book's title and how far into the book the page stands are drawn on the page itself, and a tap in
the middle brings the controls back. Every arrangement of a paragraph's breaks is costed by how hard
its lines have to be pushed to reach the measure, and the cheapest wins, so a line is neither pulled
apart nor left holding too little. Pages break the way a compositor would, with no widows, orphans or hyphens left at the foot
of a page, and a chapter starts on the page the one before it ended on when there's room for a decent
piece of it. Hyphenation comes from the system dictionaries, in English and Russian, and a chapter's
pictures are set in the column beside its text.

[Documentation/Reader.md](Documentation/Reader.md) explains how, and why neither TextKit nor CoreText
could do it.

## Books from a file

An FB2 file opened from anywhere, zipped or not, an EPUB or a Markdown file is parsed on the device and
read beside the books from the service: its text, its cover and every picture in it. Tables sit small
on the page and open full screen on a tap. An imported book is numbered below zero from
its fingerprint, so it never collides with a work id and has the same number on every device, and its own file is kept beside it so the book screen can read it
again in place when the parser learns something new.

[Documentation/LocalBooks.md](Documentation/LocalBooks.md) covers the numbering, the cache and what a
re-import does and doesn't touch.

## Offline and background refresh

Everything the app shows comes from one SQLite file under Application Support before the service is
asked: books and their shelves, tables of contents, chapter bodies and reading positions. Screens paint
what the device has and replace it when the network answers, so the app opens and reads with no network
at all. Reading positions live there, since the service keeps only a percentage of the chapter, which
doesn't say which page.

Once a day a `BGAppRefresh` task walks the library, counts the chapters this device has never seen,
downloads them and then backfills whatever else is still missing, within a budget per sweep, and puts
the count on the app icon. The same sweep runs in the foreground when the library opens and a day has
passed, so the badge stays current even if the system never grants a background window. Each book that
gained chapters gets an alert, and opening it clears both its alert and its share of the badge.

The same daily pass looks through every author.today series in the library. A book published in one
since the device last looked goes onto the reader's Saved shelf on author.today, lands beside its series
and gets an alert of its own.

Covers are kept in Application Support too, downsampled on the way in, capped at 2000 with the least
recently used dropped.

## Localization

English is the source language; Russian is a full secondary translation. Strings live in String
Catalogs: `Code/Resources/Localizable.xcstrings` for the app, and one inside the package for the
strings it owns. `Scripts/loc-check.sh` reports anything missing or needing review.

## Licence

MIT. See [LICENSE](LICENSE). Copyright © 2026–2027 Alexander Babaev.

Third-party terms, and a note on where the chapter-decryption scheme came from, are recorded in
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
