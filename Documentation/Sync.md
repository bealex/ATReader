# Reading across devices

The books being read, where the reader is in each, what they marked and what they've said about a
book (read to the end, filed as finished, taken down, put away) are kept in iCloud, so picking up the
tablet opens the page the phone stopped on.

`CloudSync` runs a `CKSyncEngine` over one zone, `Reading`, in the private database. The store stays
the app's first source: the sync only writes into it and reads out of it.

## What goes up

A book joins the first time the reader moves in it, which is the first `ReadingChange.position` the
store announces for it. The first start on a device also offers every book with a position that isn't
read to the end or moved in the last week. A finished book stays, so a reread resumes and its
bookmarks survive. A book removed from one device is left in the cloud.

| Record | Name | Holds |
| --- | --- | --- |
| `Book` | `book.<workId>` | Where the book comes from. A local book carries its kept file as an asset. |
| `Position` | `position.<workId>` | Chapter, character offset, when. |
| `State` | `state.<workId>` | Read to the end, filed finished, the three shelf dates, when any of them changed. |
| `Bookmark` | `mark.<workId>.<chapterId>.<start>` | Everything a `Bookmark` holds. Removing one deletes the record. |

## One book, one number

A local book's id is worked out from its fingerprint (`BookNumbering.workId(fingerprint:)`, FNV-1a
into a range of eight billion blocks), so every device that imports the same file, or receives it from
the cloud, files it under the same id, and its chapter ids follow. Records name books by that id and
nothing translates between devices.

The ids stop short of 2⁵³ because SQLite hands a column back as a double where it's read as a number.
A fingerprint whose id another book already holds takes the next one along; two devices meeting that
collision in different orders would number the book differently, which the logs report and the sync
doesn't repair.

Books imported before the ids were shared are renumbered when the store opens: rows in one
transaction, then the kept file, cover and pictures. `renumbered_book` remembers each move until its
files have followed. Prepared chapters are dropped and made again, and a launch that was going to
reopen a book under its old number opens on the shelf instead.

## When two devices disagree

- **Position and state:** the newer one wins, by the time it was written. `takeRemote` refuses an
  older one, and a save the server turned down as stale goes again only where this device's copy is
  newer.
- **Bookmarks:** a mark is named by where it starts, so two devices marking the same page write one
  record.

What arrives is written through `takeRemote…`, which the store doesn't announce. Otherwise every
device would send back what it had just been sent.

## A book arriving

`Book` records are taken before the rest of a fetch, so a position lands on a shelf that has its book.
A service book is fetched and put on the reader's Reading shelf, here and on the service; that needs a
signed-in session. A local book's asset is copied to its kept-file place and installed from there under
the sender's id. Either way, what's needed is kept under `arrival.<workId>` until it works, and every
launch tries again.

## When it talks to iCloud

The engine sends shortly after a change and fetches on a push. The app also fetches whenever it comes
to the front and sends as it leaves, inside a background task, a second after the reader has written
its last position.

Signing out of iCloud forgets everything the sync kept. Switching accounts or losing the zone offers
every book again.

## Signing

Nothing syncs until `.env` names `AT_ICLOUD_CONTAINER`. `Scripts/gen-signing.sh` then points
`CODE_SIGN_ENTITLEMENTS` at `Bookhold.entitlements` and writes the container into the Info.plist as
`BookholdCloudContainer`, which is what `CloudSync` reads. Without it the build carries no
entitlements, and a profile without iCloud still signs it.

Both profiles have to carry iCloud with that container and Push Notifications before it's named. An
archive sets `aps-environment` to production. A TestFlight build talks to the production environment,
so the record types have to be deployed there from the CloudKit console after a development build has
created them.
