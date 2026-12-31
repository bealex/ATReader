# The reader

Chapters are paginated, not scrolled, the column breaks its own lines, and the page fills the screen.
Most of what follows exists because one of those three forced it.

## Why the breaking is ours

SwiftUI `Text` has no justified alignment, which ruled it out first.

TextKit can set a justified column, but it can't choose where a line ends and how that line is filled
as one decision. It breaks greedily, taking all it can each time and justifying whatever it took, so a
line standing before a long word is left holding too little and has to open wide, while the text that
would have filled it sits above it in lines already settled.

So `ColumnComposer` breaks each paragraph itself. Every arrangement of its breaks is costed by how hard
the lines it makes have to be pushed to reach the measure, and the cheapest wins. `ParagraphRuler`
measures the paragraph once beforehand, so the width of any piece of it is a subtraction rather than a
fresh measurement, which is what makes costing every arrangement affordable. CoreText measures and
draws, and chooses nothing.

CoreText on its own would be no better. It treats a soft hyphen as a place it may break a word and then
draws no hyphen there, which is worse than not breaking at all. That's an objection to letting
`CTTypesetter` pick the breaks. This column marks its own break points and draws its own hyphens, so
CoreText is left with the shaping of a line whose text is already settled.

Hyphenation matters more here than it would in an English-only reader. Russian words are long, the
column is narrow, and a justified line that can't break a word has to stretch instead.
`Typography.hyphenated` walks every word through the system's dictionary for the language the text is
in and marks every break that dictionary allows.

A chapter is set as text off the main actor, where a long one would hold up the frames of a book
being opened: `ChapterLayout.set` is `@concurrent` and hands its attributed string back as `sending`.

A paragraph's lines depend on nothing outside it, so the reader composes only the paragraphs around the
page being read, away from the main actor. An attributed string can't cross from one thread to another,
so each chapter's `ColumnComposer.Setter` sets its own copy of the chapter and hands back plain values:
where each line breaks and how it's filled. `ChapterLayout` builds a line's `CTLine` from those only
when a page draws it. Text laid out whole, a note in an aside, is composed on up to four workers at
once; a fifth adds no speed, because every change to an attributed string takes a lock UIFoundation
shares across the process.

## Setting the text

`ChapterContent` parses the chapter's HTML, works out which language it is in, and binds the words a
line must not be broken between. All of it happens in a detached task, since none of it is the main
actor's business.

`Typography` is that binding. A line may break at any space, and both traditions forbid some of those
breaks, though not the same ones:

- Russian will not let a line end on a one- or two-letter preposition, nor begin with a dash.
- English is easier on short words but keeps an abbreviation with the name that follows it.
- Both keep a number with its unit, and an initial with its surname.

An ordinary space followed by a word joiner says so before the text is laid out: one elastic space
that no line may break at. A plain no-break space would be simpler, but it's rigid, and a justified
line pushes the slack it can't take into the gaps between letters.

### Which dash is which

Files write dashes with whatever key was to hand, and one publisher's habit runs through every book it
sets. Both sample FB2 files carried no em dash at all: every dash between words and every dash opening
a line of speech was a spaced en dash, roughly 3,000 of them per book.

The traditions differ, so the rule is settled per language:

- **Russian** puts тире (—) between words and at the head of a line of speech, and a hyphen only inside
  a word. A spaced en dash or a spaced hyphen is the wrong mark outright.
- **English** keeps the spaced en dash as a convention of its own, so that one is left alone. Only a
  spaced hyphen is promoted to it.
- **Both** set a range between figures with an en dash.

A dash inside a word is never touched. Russian is full of them, and a book of `кто-то` rewritten with
тире would be unreadable.

Every replacement is one character for one, because a reading position is an offset into this text and
a substitution that changed its length would move the reader's place in every book already on the
device. That rules out folding `--` into an em dash, which is the one common repair this doesn't make.

Putting the dashes right comes before binding, since binding reads them, and so does the layout when it
decides which lines open on the dash of speech.

`ChapterPagination` then sets the chapter as one `NSAttributedString` from a `ChapterTextStyle`: face,
size, line spacing, letter spacing, justification. Margins are deliberately not part of that style,
because they shrink the frame rather than the text, and neither in effect is colour, which is laid on
when a page is drawn (see [What the reader can set](#what-the-reader-can-set)). The language the parser detected rides along
as `languageIdentifier`, which is what picks the hyphenation dictionary.

Justification is settled per language, and the style carries both answers because which language a
chapter is in isn't known until it has been parsed. Russian is justified by default: its hyphenation
dictionary is good and its words are long enough to fill a line. English is left-aligned by default,
since a justified narrow column of short words pulls them apart. The reader can set either.

### Hyphenating a justified column

The breaks are marked before anything is measured. `Typography.hyphenated` walks every word through
`CFStringGetHyphenationLocationBeforeIndex` and puts a soft hyphen at each position the language's own
dictionary allows, keeping two letters either side of a break. The column takes those as break points
of its own and draws a hyphen wherever it uses one. A soft hyphen has no width, so a line that breaks
on one is measured with the width of the hyphen that will stand in its place.

A hyphen the author wrote is a break point as well, `кто-` before `то`, with two letters wanted either
side and nothing added, since the hyphen is already there.

Two things follow from putting characters into the text:

- **Positions are counted without them.** A soft hyphen lands roughly every eight characters, and the
  marks are the typesetter's rather than the book's, so a position that counted them would not answer
  to the text as it was written. `ChapterLayout` converts both ways at its edge, and the rest of the
  app only ever sees offsets into the text as it arrived.
- **The work happens once.** Marking a chapter costs about as much as laying it out, so it runs in the
  same detached task that parses it, not on every re-pagination. `ChapterContent` carries the marked
  paragraphs beside the plain ones, and the layout sets from the marked ones whatever the alignment.

A line broken at a soft hyphen counts as a hyphenated line for the page rules, which is what keeps a
hyphen off the foot of a page. The page's accessibility label strips them.

### Whose heading the page shows

A chapter usually arrives with its number and title as the first paragraphs of the body, and the reader
sets a heading of its own above that, so both are on the page. Which one goes depends on what the body
wrote them as. Written as ordinary text, the body's copy is the one to lose: it is the same words in
the body's own face. Written as headings, the book is naming its own chapters, and the reader's heading
goes instead, since a book that sets out its divisions is left to set them out. A title standing in the
body is set in a face of its own for that reason.

### How a paragraph is told from the one before it

By an indent or by the air above it, and the two traditions never mix. Russian indents the first line
and leaves no gap between paragraphs; English parts its paragraphs with space and indents nothing.
`ChapterTextStyle.indents(_:)` settles it from the language the chapter was read as, the way
justification is already settled.

### Verse

A poem is set as the poet broke it, and the book says which blocks are poems rather than the reader
guessing it from how short the lines are. FB2 marks verse outright, `<v>` inside a `<poem>`, and the
parser carries that across as `data-verse="1"` on the block, which reaches the page as
`Paragraph.isVerse`. A short-line heuristic would catch dialogue, list items, addresses and signatures,
all of which are short for reasons of their own. The service's editor has no verse element, so its
authors centre each line and set it in italics; `BookHTML` takes a centred block wholly in italics as
verse.

A block of marks only, a row of stars or a lone ellipsis, stands in a line of air either side, and a
page leaves that air off at its head or foot (`Line.airAbove`, `airBelow`) so the marks never go over
to the next page for want of it. The air above marks closing a page is left off only as far as the
page needs the room (`Page.keptAir`), so marks ending a chapter still stand apart from its last line.

A poem stands in a line of air either side. The air above is laid under the block before it rather
than over the poem's first line, so a poem opening a page starts at the top like any other text.

Such a block is never justified and never hyphenated: a line of verse ends where it ends, and filling
it to the measure or breaking a word across it are both the page overruling the poem.

A line too long for the column runs over in as few pieces as it must, cut as evenly as the words
allow, so a line broken in two breaks near its middle. The runover stands against the far edge. Set at
the near edge it reads as the next line of the poem rather than as the rest of this one, which is the whole
complaint against wrapping verse like prose. A poem the book centred keeps its own axis, where a
runover already reads as a continuation. `ColumnComposer.origin(of:drawn:ruler:)` settles it, off
`ParagraphRuler.isVerse`, which the typesetter puts on the run as `.verseLine`.

A quotation is held off both edges, but not evenly: the air is laid four parts at the near edge to one
at the far, so it reads as a passage moved over rather than as text that was narrowed. The total is what
it was, which matters because a poem quoted as an epigraph keeps the measure it had and every line it
lost would be a line that had to run over. `ChapterPagination.insetBias` is the four.

The name under a quotation stands at the far edge of that quotation rather than of the page, since an
epigraph is held off both edges and its attribution belongs to the passage. The book says which block
is one by what it is, `<text-author>`, so nothing has to be read off how the line was set.

Verse keeps whatever else the block is. A poem quoted as an epigraph is both held off both edges and
broken into lines, and taking only the first of those set it as justified prose.

### Links

A stretch of words pointing somewhere else in the book is drawn underlined and carries where it points
on its own glyph run, which is how a finger finds it without counting characters back through the soft
hyphens the line was set with. Following one remembers where it was followed from, and the way back
stands in the bottom corner for half a minute before it fades: a reader who was going to take it has
taken it by then.

Which chapter holds a given place is worked out once, behind the reading, by walking the book's
chapters and noting every block that says what the book knows it by.

A chapter opens with its number and title above the body, and `ChapterHeading` leaves the number out
when the chapter's own title already carries one: "Chapter 4" over "Chapter 4. The Road" reads like a
bug. The first chapter of a book is preceded by a title page carrying the cover, title, author and
series.

Most chapters also arrive with their number and title as the opening paragraphs of the body, which put
the same words on the page twice, once in the heading's face and once in the body's. Those paragraphs
are dropped. They are read together rather than one at a time, since a title the contents give as one
line usually reaches the body as two, and each is given up only while everything read so far is still
the opening of the heading, so a chapter whose text merely starts on the same word keeps it. The
comparison is made on letters and digits alone, because by then the text carries the soft hyphens and
word joiners the typesetter put in.

### Filling a line

A line has three levers, and the first two move together rather than in turn:

- **The gaps between the words**, opened by up to 1.6 times the width the font gives a space.
- **The letters**, tracked apart by up to 3.5% of the type size.
- **The glyphs**, drawn up to 1.2% wider.

The first two reach their ceiling at the same moment, so the share each takes falls out of the line
instead of being settled in advance: a line of a few long words leans on its letters, a line of many
short ones leans on its gaps. Tracking spread down a line reads as colour where the same space gathered
into the gaps reads as holes, which is why the letters take a share from the start rather than only
what the gaps leave over.

Past that point the gaps go on alone, out to six times a space, and the tracking stops. Letters set
further apart than that stop reading as colour and start reading as a different face. The glyphs are
the last lever and by far the smallest, because widening one changes its weight, which shows sooner
than space does.

What a gap costs out there is counted in space widths, not as a share of the room it has left. The room
runs a long way, so a share of it says nothing about how wide the gap looks: half a space past the
comfortable point costs about what breaking a word costs, and a whole space past it costs more than
breaking two. So the breaker goes looking for something better first, and a line only stands wide open
where it has a single gap to fill itself from and nothing to rearrange.

The levers run the other way too. A line may close its gaps by three tenths of a space and its letters
by a fiftieth of the type size, which is what sets a paragraph a fraction too wide without breaking a
word, and what lets a line draw a word up from the one below it. Room to set a line tight is also what
makes the breaking a choice at all: if a line could only be opened, filling each one as full as it goes
would be the cheapest arrangement there is and no rearranging could beat it.

Three rules stand outside the arithmetic:

- **The dash opening a paragraph of speech keeps the gap the font gives it.** That dash stands at the
  column's left edge as much as the margin does, and stretching the gap after it lands the first letter
  somewhere different in every paragraph, bending the edge down the page. The rest of the line takes
  the slack.
- **A line ending in a hyphen or a comma sets that mark outside the measure.** Those marks are mostly
  the white space around them, so an edge that lines them up with the letters reads as notched wherever
  one falls. A fraction of the mark hangs rather than the whole character: hang a comma entirely and
  the edge bulges where the commas are.
- **A line none of the levers can fill stands short and records why.** A line under its measure reads;
  words pulled to pieces don't. The debug report prints the reason and the tests ask for it, since from
  outside the decision can only be guessed at.

### What the breaker weighs besides the fill

Filling is most of what a line costs, but four other things are priced against it:

- **A broken word**, so a hyphen is taken only where it buys more than it costs.
- **A second broken word directly under the first**, dearer again, which is what keeps hyphens from
  stacking down the page.
- **A broken tie.** The binder holds a short preposition to the word after it so that no line ends on
  one, and that pair can be wider than what a line has left. Where the gap it would leave reads worse
  than the broken rule, the breaker gives up the tie rather than the line.
- **A stub last line.** A paragraph's last line takes whatever is left, but one holding less than a
  sixth of the measure reads as a mistake, so the line above it gives a word down.

Ragged-right paragraphs go through the same breaker with the levers switched off, so the edge is as
even as the words allow and no line is stretched to make it so. They're hyphenated like any other
setting, a word that breaks shortening the rag.

## Pictures

A picture is a line of the column like any other. It has a depth, the page breaker treats it as one
tall line, and the slack around it is spread the way the slack around a paragraph is. So a plate never
runs off the foot of a page.

`BookHTML` reads an `<img>` as a block of its own and `ChapterPagination` sets it as a single
character carrying the picture on an attribute of that character. One character rather than none, so a
reading position counts a picture the way it counts a paragraph and stays put across a change of font.
Drawn art says nothing to VoiceOver, so the page names it in place of that character.

A picture takes the whole measure, but is never blown up past one of its own pixels to the point: a
small decoration stays small rather than becoming a blurred plate. One too deep for the page gives up
width until it fits.

It stands in a line of air above and below, `style.font.lineHeight` each way, and the page centres it
in that air. The air used to be counted in the reader's line spacing alone, which is a couple of points
at a tight setting: a picture then began about six points under the text, where two lines of that text
stand a good sixteen apart, and it read as though it were touching. A line of the face moves with the
type rather than with one setting of it.

### A plate that will not fit the room left

A picture is sized against the whole page, so one standing at two thirds of it can follow no text at
all: it lands on a page of its own, and the page before it ends wherever the text ran out. That's the
half-empty page a reader notices.

So a plate at the foot of a page may give up depth to finish it. `PageCutter` settles that inside the
break search rather than after it, because how much a plate gives up depends on which break falls, and
the search is what's choosing the break. A page ending on a plate that can shrink enough is costed as
full, so the run of breaks that closes the gap is the cheapest one and wins on its own merits.

`Rules.plateGivesUp` is the floor: a third of its own depth. Past that it reads as a different picture
rather than as the same one set smaller, so it keeps the page of its own and the page before it stays
short. The cutter doesn't charge that page for the room left above the plate. Charged like any other
shortfall, it would be shared out as a short foot on every page before the plate. It charges a
twentieth of a line for each line short, enough that lines leave the plate's page to fill the one
before, so the plate gives up less.

A plate standing alone is left as it is, since it's got the whole page already, and it fills its page
however few lines stand with it: neither the four-line minimum nor the thin-page cost counts it as a
line. Text gives up nothing at all, or a page would quietly set its own lines tighter than the column
did.

### A plate moved out of its place

Where the text before a plate too deep to join its page runs out a line or more short, the plate moves:

- **Down the text**, where the lines after it can fill the page: as many as fit and break no rule, up
  to the chapter's end. The plate opens the next page at its own size, followed by the rest.
- **Up the text**, where they can't: the plate ends the chapter, or a heading, a scene break or another
  picture follows it, or the lines that could come still leave the page short. The plate takes the
  short page itself, at its own size, and the lines it stood after follow it on the next page.

Cut backwards the same holds, mirrored: a page short of the plate standing just before it takes the
lines before the plate, and the plate moves up onto the page before. Two plates in a row read
backwards still leave the page after them short, there being no plain text on the far side to fill it.
`PlateCasesTests` pins every arrangement both ways.

A page records a moved plate three ways. `Page.heldPlate` is one in its lines that it leaves for the
next page; `Page.raisedPlate` one in its lines that the page before set; `Page.carriedPlate` one from
outside its lines that it sets, first where it came from before them and last where it came from after.
A forward cut hands a held plate to the next page to carry and a carried one from ahead to the next
page to leave out; a backward cut does the reverse. `Page.drawn` lists what a page sets, and everything
that draws, measures, hit-tests or reads a page out goes through it.

A page carrying a plate from before its lines starts where the plate does and ends no earlier than the
page that held it, so a position kept on it reopens on the plate. A plate carried from ahead stands for
none of the text: a page holding only that covers nothing, at the place the next page starts, so a
position kept on it reopens on the lines the plate was set before.

What the plate loses in depth it loses in width, so it keeps its shape, and it is drawn centred on the
measure rather than on where it was first set. Four things walk a page's lines: the drawing, a tap
looking for a note, a tap looking for a link, and the selection. They all read the depth through
`ChapterLayout.depth(of:on:)`, since a walk that disagreed with the drawing by a plate's worth would
put every tap below it on the wrong line.

### Which colours a picture takes

Setting a page asks a picture only how large it is, which `BookImages` reads off the file's header.
The pixels are decoded the first time a page showing the picture is made ready, away from the main
actor, or drawn. A chapter can carry dozens of plates, and reading them all first held the opening
page back by more than a second.

Nothing in a file says whether a picture is colour art or line work, so `BookImages` reads it off the
pixels. A picture counts as colour when more than a fiftieth of its solid pixels carry any.

- **Colour art is shown as it was drawn**, faded a little on a dark page so it doesn't glare beside the
  text.
- **Anything monochrome is redrawn in the page's own two colours.** Line art, a grey scan and a black
  plate on nothing all go this way.

On a light page a monochrome picture keeps its own light and dark. What is black in the file lands on
the deeper of the page's two colours and what is white lands on the paler one.

A dark page turns the picture over and keeps its subject the way round it was drawn. The paper around
the figures takes the page's colour and the ink there takes the text's, so the picture sits in the
page instead of standing on it as a pale block. The figures, creatures and machines stay pale paper
with dark ink. `PictureSubject` finds them with Vision's foreground model, shown a copy blurred by a pixel and a
half so hatching and open strokes read as the shapes they draw, puts back any paper the drawing shuts in
beside them (the model misses a face drawn in profile with open strokes), and cuts the mask's edge back
through the paper to the first ink, since the model's edge falls just outside the outline and the
paper it took in would show as a white rim. A picture where the model finds nothing is turned over
whole, and one it couldn't look at is drawn as a light page draws it. Either way the picture stays in
the theme's two colours.

The subject is looked for in the picture at its own size, read again from the file for just that,
and only the mask is scaled to the size the picture is kept at. A picture shrunk first would lose the
line the edge is cut back to. Past 4,096 pixels on its longest side even the original is shrunk.
Finding the subject takes 30 to 180 ms a picture on a Mac, so it happens once a picture as a page is
made ready, never in a draw. A picture drawn before that, such as the cover on the title page, is drawn
as a light page draws it. The model doesn't run in the simulator ("Could not create inference
context"), so there every picture takes that fallback.

What is kept is how dark each pixel is, alpha included, as a grey picture of its own. Whatever was
never drawn on counts as light, since the paper is what showed through there. The page lays its paler
colour down whole and paints the deeper one over it through that shading, which is what turns a grey
into a mixture of the two rather than one or the other.

Holding the shading rather than a tinted copy is what makes the reader's own setting cheap. "Follow the
page" in Appearance sends colour art down the same path for the cost of two fills, rather than a second
reading of the picture. Reading one means looking at every pixel, so it happens once, away from the
main actor, and what comes back is plain bytes that cost nothing to wrap as a `CGImage`.

A picture drawn at any size but its own is resampled on every draw of the page, which is several
milliseconds for a plate. So a page that's been cut has its pictures' shading resampled in the background to
the size it draws them before it's handed out, and each picture is drawn on whole
pixels with interpolation off. Every draw after that is a copy. A page's text for VoiceOver is gathered
when VoiceOver asks for it, since most pages are never read out.

### Where a picture sits on the page

A page's spare room is spread between its lines, and what no amount of leading can absorb goes around
the pictures instead of collecting at the foot of the page. Each picture is centred in everything the
page gave it, its own line's spacing included, so what stands above it matches what stands below.

A page that ends a chapter keeps its ragged bottom, since its text stops where the chapter stops. Its
spare room therefore stands after the last line rather than being spread through the page, and only a
picture standing at the end of one has any of that room beneath it to be centred in. That is the page a
part title makes: a heading, a plate, and nothing after it. A picture with the chapter's last words
below it already sits where it belongs and is left alone.

The title page's cover answers to both rules, being a page of the book. Covers elsewhere in the app are
drawn plainly, since there's no page tint out there to answer to.

### Tables

A table is set as a picture of itself. A column can't hold a table at a readable size, so the page shows
it whole and small, and a tap opens it at full size.

`TablePicture` draws it in the page's own face and size, black ink on nothing, at two pixels to the
point. A column grows to fit its widest cell up to sixteen ems and wraps past that; heading rows are
bold on a light shade, and a hairline runs round every cell. The drawing goes through
`BookImages.prepare(drawings:)` like any other picture, so it comes out monochrome and takes the page's
two colours, it's kept under a key naming the table and the type, and everything the Pictures section
says about sizing, air and plates holds for it. `PageImage.scale` is what keeps a narrow table at the
size of its type: without it, a picture drawn at two pixels to the point would be set twice as large.

The character standing for the picture carries the `BookTable` on `.bookTable`, and
`ChapterLayout.table(at:on:)` walks the page's lines the way a note tap does. The controller asks after
a note and before a link, and `ReaderScreen.TableSheet` opens full screen: the same table as a SwiftUI
grid in the page's face and colours, scrolled both ways, its text selectable. It turns with the device
even when the reader has locked the page one way round: `OrientationLock.release()` lifts the lock while
it's open. Done puts the lock back and, where the lock holds the page upright, waits for the screen to
stand up before closing, since the page under
a full-screen cover isn't laid out until the cover goes, and a reader that saw landscape would set a
spread and then set the page again. VoiceOver gets the table
read out row by row in the page's text, and an action per table on the page to open it.

## Notes

A note is an aside the text points at, and a book carries them two ways. A chapter from the service
anchors into itself, `<a href="#n1">1</a>`, with the note's own words further down under `id="n1"`. A
file keeps its notes in a body of their own at the end, far past the chapter that refers to them, so
`FB2Parser` carries each note down to the chapters whose anchors name it and writes it out as the same
markup. Everything after that reads one shape.

`BookHTML` lifts the words out, drops the block that held them, and records where each marker stands.
A note nothing points at stays in the chapter as ordinary text, since it was never a note; an anchor
with nothing behind it stays as the characters it always was, rather than opening an empty popup. An
anchor carrying its words on a `title` attribute is read the same way as one pointing at a block. A hand-typed
note is linked before any of this runs (`HandTypedNotes`): a mark in the text, `[1]`, `{1}`, one to
three stars or a superscript number, and a later paragraph opening on the same mark. That paragraph
stands either right after the one holding the mark, with only other notes between, or in a block of
notes closing the chapter, which may run over unmarked paragraphs and takes a row of marks just before
it along. A star is a mark only after a word and before none, so `ж*пу` and `(1–6)*Сила` stay text. A
chapter whose notes are linked already is left alone.

**The marker keeps the characters the text gave it.** A reading position is an offset into that text,
so renumbering a marker would move the reader's place in every book already on the device. What
changes is how it is set: `ChapterPagination` gives those characters a smaller face, raises them off
the line and hangs the note's id on them, the way a picture hangs on the character standing for it.
The raise is short of a printed superscript's, because the column takes its line height and its
baseline from the body font and a marker climbing past the body's own ascent would foul the line above.

**The offset's sign depends on how a line is drawn.** The page draws each run with `CTRunDraw` under a
flipped text matrix, and there a positive `.baselineOffset` lifts a marker. Drawn whole with
`CTLineDraw` it sank them, so a change to how lines are drawn can turn every marker upside down.
`NoteMarker.baselineOffset(forFontSize:)` and `ScriptMarker` are where the sign lives, and
`NoteMarkerTests` draws a page and checks where the ink lands.

Markers travel as offsets into the text as it arrived, not as it was set. Binding and hyphenation both
put characters in, so a mark counted straight through would drift a little further with every word
joiner and soft hyphen before it; `ChapterContent` counts only the characters the text came with, the
same way a reading position is counted.

`ParagraphRuler` measures the real attributed text rather than a font of its own, so a marker set
smaller measures smaller and the lines around it are filled to the width they actually take.

### Figures off the line

A formula writes `CH<sub>3</sub>OH`, and the page used to read it as `CH3OH`, because the markup is
flattened with one pass that strips every tag. `<sub>` and `<sup>` are fenced first, with private-use
characters the stripper has no opinion about, and read back out of the flat text as ranges. So the
characters the text arrived with are the characters that come out, and every reading position stays
where it was.

`ChapterContent` moves those ranges when binding and hyphenation put characters in, the way it moves a
note's marker, and `ChapterPagination` sets them at the marker's size. `ScriptMarker` says how far one
drops below the line; a lifted one takes `NoteMarker.rise`, and both signs are the flipped matrix's.

### Tapping one

A marker is two or three points across, and it stands inside the third of the page that turns it. So
the page is asked about a note before the turning zones see the tap, and a marker's target is widened
to a finger's width about its own middle, which makes it findable without moving it.

The tap is resolved the way the page is drawn: the same walk down the lines, then the marker's own
glyph run, which carries the note's id. Reading it off the run saves counting characters back through
the soft hyphens the line was set with.

The note opens as a `Callout` hung over the marker, in the page's own colours and face, since these are
the book's words rather than the app's chrome. Nothing stands over the note itself: its figure is on
the page under the arrow the aside points with, and a tap anywhere off the aside puts it away, so a
heading carrying that figure and a button carrying that tap both said it twice. Its text goes through `BookTextView`, which runs the
typesetter over it: a note is hyphenated and filled the way a page is. That view lays out with a margin
of its own, because the column hangs a line-ending comma or hyphen outside its measure and without one
those marks fall off the edge.

Drawn text is invisible to VoiceOver and a marker cannot be touched there, so the page offers its notes
as actions of its own instead.

## Bookmarks

A bookmark is a stretch of a chapter rather than a point in it: what a reader marks is what they can
see, and a page set in one face is a different page set in another. The bar's own button marks what
is on the screen, or clears every mark the page stands on, and a page carrying two chapters marks
both stretches.

A mark stopping exactly where the next page begins belongs to the page before it. Counted the other
way, every page would open showing itself already marked.

The words picked off the page can be marked from their own menu, which covers the stretch picked
instead of the whole page it sits on. Two marks of one book never share a place, so a second one made
exactly where one already stands is left alone.

Every mark the page carries hangs as a ribbon in the gutter, against the line it begins on, so the
page says which words are marked and not merely that it's marked somewhere. It's contoured in the
page's own ink rather than filled, which keeps it a mark in the margin of the book instead of chrome
laid over it. It shrinks with the margin it hangs in, and a page set with no margin at all keeps it at
the page's edge. `ChapterLayout.line(atPosition:onPage:)` says which line that is, walking the page
exactly as the page is drawn.

They stand under their chapters in the contents and in the book's details, with how far into the
chapter each one is, and open the book where they stand. `LocalStore` is where they live, like
everything else the reader does.

### The page a mark was made on

A mark keeps the first character of its page and which line of that page it stands on. Opened, the
book cuts its page from that character, so the mark comes back on the page it was made on rather than
on a page that begins with the marked line. Where the words have moved since, the page moves with
them: `Bookmark.opening(at:)` shifts the opening by however far the search found them.

Marks written before this fill themselves in. The reader collects the chapters holding one, and
`BookLayout.pagePlaces(of:in:)` cuts each from its own beginning until it reaches the page that holds
the mark, since a page is only ever cut from the one beside it. That runs once a book, behind the page
in front of the reader, at the size and face in force.

A page opened at a remembered character is cut again from scratch, so a mark made on a phone and
opened on an iPad lands on a page of that iPad's own. The line it wrote down is what places its ribbon
when a re-read book has moved its words out from under it altogether.

### Finding a mark once the offsets have moved

A mark carries the words it stands on, and is found again by searching the chapter for them. Offsets
survive a change of font, the text they count being unchanged, and they don't survive the book being
read again: a parser that has learned something writes different text and everything past the change
shifts.

That search and the offsets a page is cut at have to count the same characters, which is the one thing
that will quietly break it. `Typography.bound` puts a word joiner into every space that may not be
broken at, a reading position counts those, and the text the search runs over has to keep them. It
strips the soft hyphens, because a position doesn't count those either. `BookmarkOffsetTests` pins
both halves: the chapter runs as long as the text a mark is found in, and a mark made on a page is
found on the page it was made on.

## Picking text off the page

A drawn page has no selection of its own, so `ChapterSelection` works out every part of one. Which
character a point is over comes from the same walk down the lines the page is drawn by, then
`CTLineGetStringIndexForPosition`. That index counts the line as CoreText was given it, carrying none of
the soft hyphens or word joiners the typesetter put in, so it is converted back by counting the
characters that are not those: the same arithmetic the note markers travel by.

Word boundaries treat those buried marks as part of the word, so a hyphenated break does not split
`кто-то` in two, and a press landing in a gap takes the word before it rather than nothing. What comes
out is the text as written, with the typesetter's own marks stripped.

A stretch of more than one word also takes the punctuation touching its two ends, up to the nearest
space: a quotation comes with its guillemets, and `«Розги!»` with its `!»`. A single word stays bare,
since Look up wants the word alone.

A press is a `UILongPressGestureRecognizer` on `PageTurner`. It fires while the finger is still down, so
the words light up under it rather than when it comes up, and cancels none of the touches around it. The
turner's tap waits for it to fail, so lifting a finger that picked words out isn't a tap as well.

**The page holds still while anything covers it**: words being picked, the aside offered for them, or
a note. `PageTurner.isCovered` tells four things so: the drag that turns a page, the end of that drag,
the tap zones and the press. Only a press's start is refused, since the words it's picking cover the
page as soon as it begins. A turn already under way is dropped when a press takes hold, because a finger
can cover the eight points that start one inside the time a press takes to be held.

The page answers sideways drags and hands on the rest. The book is closed by dragging it down, so the
turn is `HorizontalPan`, which fails on a drag up or down the page before it begins and leaves that drag
to the transition. It also turns down a touch while anything is presented over the page.

The pan watches the touches without taking them, so the page's tap still hears a touch the pan has
begun on, and a flick of a few points lifts inside a tap's tolerance. `PageTurner` drops the tap from
any touch it has taken as a drag, or a short flick forward turns two pages. The recognizer reports
each finger coming down, and that clears the mark for the next touch.

The transition answers only a drag going down. Its dismissal takes one in any direction by default,
so a drag in from the leading edge closed the book instead of turning back a page; `Navigator` gives
every zoomed screen an `interactiveDismissShouldBegin` that asks for down.

It also turns down a drag that began above the window's top safe-area inset. That band is where the
system starts Control Center and notifications, and it takes the touch part way through; a zoom
dismissal whose touch is cancelled finishes instead of going back, so the book closed under Control
Center. A `TouchDownRecognizer` on each zoomed screen notes where the touch came down and fails at
once, so it never takes a touch from the page.

The reader is presented over the app rather than pushed into it, so there is no stack under it to
answer for: no tab bar to take away on the way in and hand back on the way out, and no navigation bar
belonging to the screen underneath. Re-laying all of that out in the middle of the zoom is what the
transition used to jump on. The reader carries a stack of its own for its bar, and a Close button,
since a presented screen has no back button.

Lifting the finger opens a `Callout` over the words: look up, translate, copy, mark. Nothing stands
over the actions, as nothing stands over a note: a tap anywhere off the aside puts it away, so a
button repeating that tap was saying it twice. The paint under the words is `Design.Surface.picked`,
and the page ticks as it goes: firmer for the first word, lighter for each one taken in after it,
softer again when the aside arrives.

## Cutting the column into pages

`ColumnComposer` breaks the chapter's paragraphs into lines, and `PageCutter` cuts one page out of
those lines at a time: forwards from where the page starts, or backwards from where it ends. The search
reads each line many times, so it takes a flattened copy of the lines, `PageCutter.Slug`, carrying a
line's depth and the handful of things a rule asks about it and nothing that has to be reference-counted.

Cutting by hand rather than flowing the text through page-sized containers is what makes the rules
possible. None of these is allowed at a break:

- a hyphen at the foot of a page,
- an orphan: a paragraph's first line alone at the bottom,
- a widow: a paragraph's last line alone at the top of the next page,
- a heading with fewer than two lines of its chapter under it,
- a break between scenes at the head of a page.

Titles stand in air, and `TitleBlock` says how much. Titles that touch are one block however many
levels they carry, the block takes the air of the biggest title in it, and the air goes round the
outside rather than between its lines: eight lines above a first-level title, six above a subtitle,
three above a third-level one and a single line above anything smaller. A block given three lines or
more is parted from the text under it by two; one given less is not, since a gap under a title and
none above it would read as belonging to the text that follows.

Counted in lines of the page rather than in the gap paragraphs take between them, because that gap is
a fraction of the reader's line spacing and comes to nothing at a tight setting.

A chapter's own heading is the first-level title of the block it opens, so it takes the eight. Where
the chapter starts a page, all but two lines of that are cut: there is nothing above it there to stand
clear of, eight would push the heading well down its own opening page, and none would leave it hard
against the top edge. `ChapterLayout` does the cutting, since only it knows where the
chapter begins. For the same reason no page may open on a title standing in three lines or
more: the air would fall off the top with nothing left to say, so the break goes before the air.

A heading is set as two lines: what the chapter is, small and spaced above, and what it is called,
large under it. A file usually writes both into one string, so `HeadingNumbering` parts it: a word the
heading opens with that names a part of a book, the numeral after it, and the name that follows. What
it will not part, it leaves whole. "Часть тела" opens with a word it knows and is a part of nobody.
Russian numbers a chapter with an ordinal, so a cardinal at the front is the name counting something:
"Глава Три товарища" is a chapter called after the three. English says "Chapter One" and is read
either way. Where a heading carries no number of its own it is given the chapter's count instead, and
where it carries one, the book's own words are used: a book with a prologue in it disagrees with the
count and is right.

A break between scenes is drawn with the marks the book wrote it with, a row of stars or a single
asterism alike, and a file that leaves only a blank line is drawn with nothing. Which blocks are one is `BookHTML.isSceneBreak(_:)`, and it
is the only test: a row of asterisks, or the asterism, and nothing else. Books write a break either as
a blank line or as a subtitle carrying those marks, and both arrive as the same thing.

A subtitle that carries words is a heading and divides the book; one that carries only those marks
parts two scenes and leaves the chapter whole. That distinction is worth the asking, even though it
means asking what a paragraph holds rather than only how it's marked up. A book that marks
every one of its scene breaks that way otherwise comes out as a contents of a hundred and more unnamed
pieces, with the mark itself swallowed by the cut: one reported file carried thirty-seven chapters and
a hundred and thirty-four breaks. Anything else centred, an epigraph among them, is left alone, since
a paragraph is centred for all sorts of reasons.

A book filed before that was written carries its subtitles as centred paragraphs, and its breaks
stand in no air until the file it came from is read again.

A page is chosen against the two pages beyond it rather than on its own. Filling each page in turn and
handing whatever a rule rejects to the next one meant that wherever a rule bit, that one page paid all
of it: a page four lines short between two full ones. So every run of breaks over the page and the two
after it is costed, a page's shortfall counted in lines and squared, and the page at the near end of
the cheapest run is the one cut. Squaring is what shares the loss out, since one line missing from each
of four pages costs a quarter of what four missing from one does. Past the lines composed the chapter
goes on, so the run may stop on any page the last of them would fit on.

Cut backwards the same way, the chapter's start is the one edge that doesn't go on. A chapter reached
from behind begins wherever its lines run out, so its opening page may come out short. That page sinks:
its lines stand at the foot of it and run straight on to the page after, and the air falls above the
title, where a printed book leaves it.

Forwards and backwards needn't agree about where a page breaks, and the reader never has to find out.
It keeps the sheets it has shown until the page changes shape, so a turn back and forth shows the same
pages, and a page further off is cut afresh from the one beside it.

Rules aren't traded against depth. Breaking one costs so much more than any unevenness that they still
decide where a page may break, and evenness only chooses among the breaks they allow. Grading them, so
that a hyphen at a page foot could be bought to even a page out, was tried and dropped: over eight
chapters it bought about half a line of evenness for four hyphens in 173 pages.

A chapter's last page is costed too, so the page before it gives up lines rather than let a chapter end
on a line or two of its own.

What the rules still leave behind is spread between the lines of the page instead of collecting at its
foot. Every page but a chapter's last comes down to the same depth: each gets its own leading, up to
3pt of air per gap, and a gap may be squeezed by 0.75pt to pull one more line on. A page that ends a
chapter keeps its ragged bottom, since it stops where the chapter stops.

## Chapters that run on

A chapter starts on the page the one before it ended on when what is left of that page holds a decent
piece of it: six lines and a quarter of the page, after the air between them. That measurement counts
lines, and a heading stands far taller than a line, so the page answers instead of the arithmetic: the
chapter's opening is cut into the room left and asked how much of its own text landed. Fewer than three
lines and it takes a page of its own, which is what keeps a title from standing alone at the foot of a
page with its text overleaf. A division the book names among its top ones always opens a page.

A chapter of a heading and nothing else, which is how a part title is filed, lets the chapter after it
follow on the same page.

`BookLayout` does this in both directions. Forwards, the page that ends a chapter takes the next
chapter's opening under it, set to start `Page.top` points down. Backwards, a chapter's opening that
came out short, at the foot of its page, takes the end of the chapter before it above. A page shared that
way is drawn from two pieces, one per chapter, and each draws only its own lines.

A chapter whose text the device hasn't got, and can't fetch, is a page of its own saying so, and the
book goes on either side of it.

## What the reader can set

The appearance sheet is three panels behind a segmented picker that never scrolls away, since the
sheet is half the screen on purpose and everything below the first scroll of a single long form is out
of sight.

- **Type** — typeface and weight, then text size, line spacing, letter spacing and page margins, then
  how lines are set: alignment per language, and hyphenation.
- **Colour** — whether the page follows the system, and the theme or themes it turns between.
- **Options** — the screen and the pictures.

Every slider has a step either side of it (`SteppedSlider`): the drag gets near and the steps settle
it, without a finger over the answer. Margins step by four points, since a point either way on a
hundred-point range is not a step anyone means.

Following the system means two themes, one for its light hours and one for its dark, and the page
turns with it; not following it means one theme whatever the system is doing.

What the system is showing is asked of the **scene**, in `SystemAppearance`, and not of a window or of
SwiftUI's environment. The reader holds itself to the page's own light or dark for as long as a book
is open, so a view asked then answers with the page: a page following the system would be following
itself, and would latch to whichever it opened on. An override reaches down and never up to the scene. The answer is taken when the app becomes active and whenever the
scene's traits change. "Match the system" used to be a theme of its
own and meant exactly what the switch does; a reader who chose it keeps what they chose.

A theme is no part of how a page is set. The lines carry no colour: `ParagraphRuler` marks every run
to take its ink from the drawing context, and keeps only how much of that ink a fainter run takes.
`ChapterLayout.draw(_:palette:)` lays the colours on, pictures included, so the reader sets the book
with `ReaderSettings.layoutStyle(on:)`, whose colours are fixed, and hands each page the theme's palette
when it draws. A theme turning is one redraw, in the same pass that changes the paper.

It has to be that fast. As the app leaves the screen the system turns it to the other appearance,
photographs it and turns it back, without waiting for anything the app does behind the page. A page
that set itself again to change colour was caught half changed, and that picture is what the reader
comes back to.

Hyphenation is the reader's to turn off. The chapter is composed from the text as hyphenated or as
bound, so turning it off re-breaks every line. A justified
column reads far better with it, since the only other way to reach the measure is to pull the words
apart.

## Where the reader stopped

The position is written 400ms after a page turn, so a run of turns writes once. Two moves are written
through instead of waited on: leaving a chapter, since the mark on the book's cover jumps by a whole
chapter and the reader may be gone before the wait is out, and leaving the book.

Leaving is the transition beginning rather than the screen gone: `Navigator.aboutToGo` fires from the
presented screen's `viewWillDisappear`, a drag's included, and the reader writes there. The shelf draws
a cover's mark from the store and the zoom photographs that cover as the book starts closing, so a
shelf told afterwards animates the old mark home and corrects it once the book has landed.

## Nothing is measured ahead

The book is never laid out as a whole. Opening it cuts the page the reader stopped on, starting on the
line their position falls in, then the sheet before it and two after it. A turn moves onto a sheet
already cut and cuts on until two stand ahead again, so a turn made before the newest cut lands still
slides in a sheet with text on it. One that finds nothing cut lands on a blank page until the cut does. A change of size or style, a folding screen opening
included, throws away the few sheets around the reader and cuts the one on screen again at the same
place. Nothing turns until that cut lands, since the sheets either side are still the old ones, and
the first sheet each way is then cut at the same time. Composing a page costs a few milliseconds, so none of it is kept between openings.

The chapters' prepared text is still kept, in `chapter_content`: parsing and hyphenating it is the
larger share of the work, and it depends on nothing about the page.

It's kept as bytes, in a layout of the app's own (`ChapterContent.packed()`), since it is read back
whole every time a book opens. Two bytes name the layout and its version, numbers are written seven
bits to a byte, text is its UTF-8 length and then its bytes, and a paragraph opens with a word of
flags saying which of its rarer fields follow. Bytes in any other version read as nothing, which
sends the chapter to be prepared again, so a change to what is written takes a new version. Rows an
earlier build kept as JSON are packed in one pass behind the first launch that finds them
(`SQLiteBookStore.packKeptChapters`), a chapter at a time so the store stays free between them, and
the file's version records that it's done. One met before the pass reaches it is read as it is and
packed on the way out.

A page cut against the measure in force fills it: whatever a rule leaves over, the leading takes up.
So a page a line or more short in the middle of a chapter, unless a plate follows it, was cut against
some other measure, and the reader cuts its sheet again from the same place, with every sheet after it. The
old sheets after it stay until the one after the fresh cut is in hand, and a fresh cut that comes out
the same changes nothing.
`BookLayout.shortfall(of:)` says how short a page stands. Each sheet is cut again only once, so a
page the rules do leave short stays as it came.

A debug report writes `layout.txt` beside the page: the window and the sheet the
page's size came from, the measure the reader asks for, the measure each page on screen was cut
against, and the last sixty cuts, turns and changes of measure with the time of each.

## How far into the book

The foot of a page carries its own number, as a printed page does. It isn't counted: no page before it
has been cut. It is the book's length in pages times the share of the book up to the end of the page, so
it lands within a page or two of where a counted number would. While the controls are away the number
stands alone in the middle of the measure; with them up it becomes the number against the book's length
at the head of the line, and a bar beside it says the same thing at a glance.

The share is counted in characters. Each chapter carries its length and a place in it counts its own,
so the figure is exact wherever the reader is and however little has been laid out.

The length in pages comes from `BookLength`, from the book's length and the setting alone: how many
characters of ordinary prose one line holds, measured on a sample in the book's language, times the
lines a page holds, less a hundredth for openings, pictures and the air between paragraphs. It changes
with the type and the size of the page, so unfolding a screen changes it too.

That length is where the counting starts rather than where it ends. An estimate is a page or two out
over a chapter, which shows as the same number twice or a number skipped, so every turn forward
corrects it: `ReaderScreen.Model.pages(holding:at:reaching:at:from:)` takes the length nearest the one
in hand that numbers the page just left as it was numbered and the page arrived on one higher. Where
the two places stand too close for any whole length to number both, the page in front of the reader
wins. The length only moves when it has to, so the total beside the number holds still while the
reading is going straight.

A turn back corrects nothing: those pages were numbered on the way out, and counting them again would
move the numbers under a reader going over what they just read. A fresh estimate, from a chapter
arriving or a page of another size, puts the count back to `BookLength`.

On a spread the line stands once, under both pages, as the title stands once over them. A book held
open is the exception: each page carries its own head and number, centred on it.

## The page

A page fills the screen. There is no navigation bar and no strip below the text: the book's title and
how far into the book the page stands are drawn on the page itself, so a turn carries them along with
everything else. Each page says where it stands, since the pages either side of it are on screen during
a turn.

The page's size and the notch and home-indicator insets come from the window rather than from the
layout, so a toolbar coming and going never re-paginates the chapter.

### How the screen is built

The reader is a UIKit `ReaderScreen.Controller`, laid out by hand. Opening a book builds three sheet
views and nothing else, so the opening's first frame isn't waiting on a SwiftUI graph.

- **`Stage`** is what the page and the controls both read: the window's size and insets, the band the
  system keeps its bar in, whether the controls are up, and whatever stands over the page.
- **`SheetView`** is one sheet: its pages, their running heads and captions, the paint under picked or
  found words, and the ribbons in the gutter. The controller keeps three and hands each step the view
  already showing its sheet, so a turn never builds a page again.
- **`Chrome`** is SwiftUI: the glass rows, the way back, the bar for finding, the asides, the popovers
  and the forms. It's built the first time any of it is wanted and stays. Its hosting view answers a
  hit test wherever a touch lands, drawn or not, so each piece reports where it stands and every other
  touch goes to the page, unless an aside is up and takes them all.

Both follow the model through `updateProperties()`, which UIKit re-runs when any `@Observable` value it
read changes; `UIObservationTrackingEnabled` is set in the Info.plist.

### The band the running heads stand in

Both heads are set at `Context.runningHeadScale` of the book's own text size, and the band the layout
keeps clear at the head and foot of the page is that head's line and three quarters as much again of
air. One number sets both, so the band is always as deep as what stands in it. Set the head from
anything the band can't see and it grows onto the first line of the page.

Nothing on the page follows the system's type size. The reader sets the text's size themselves, the
head follows that, and a head stays in proportion to the page it heads at every size they can choose.

Drawn text is invisible to VoiceOver, so each page publishes its text as its own accessibility element.

## One page or two

What fills the screen is a *sheet*, and a sheet carries one page or two. `PageSpread` settles which,
from the size of the window, the device's own bands, the size the book is set at and the margins the
reader chose. Two pages where each half still holds a column worth reading and stands taller than it is
wide; one otherwise, held to a measure the eye can track back across and stood in the middle of
whatever room is left.

A phone in portrait comes out exactly as it always did, to the point. A phone is narrower than the
shortest measure at every size the reader can choose, so nothing here ever reaches it.

The shape test is what a window with plenty of width and little depth runs into. A large phone on its
side has the width for two pages and just enough depth to keep them page-shaped, so it opens like a
small book. Flatten that window further and the two halves would each come out landscape, which reads
as a screen split down the middle rather than as a book, so one page is kept and held to a measure
instead.

A folding phone on its side with its hinge part way open reads like a book, and the reader sets it as
one. `UIHingeInteraction` says when the hinge is partly open, and the stage then has `PageSpread` put a
page either side of the fold, each in its own half and mirrored about it, whatever band the device keeps
down one side. The left page carries the book's title and the right one the chapter's. Each has its own
number: the left page's is worked out, and the right page's is the one after it. `-at-reads-as-a-book
YES` stands any wide window in for one held open, which is how the simulator shows it.

### The measure, and the air around it

The measure is counted in ems rather than points: 36 of them at the widest, 17 at the narrowest worth
standing two of. A line holds about the same number of characters however large the reader sets the
text, which is the only thing a measure is for, and 36 ems at the size most people read at is close to
what the system's own readable width comes to. A measure in points would have been a comfortable line
at 19 points and a dozen words at 30.

The narrowest measure is what makes a spread give up its second page. A reader who widens the margins
or the text past the point where two columns still read gets one page instead, and that page is wider
than either column was. It's the one time a wider margin widens the text.

A spread's air is one band, and it has three of them: the two edges and the binding. They are equal.
Whatever the measure leaves over is parted between the three rather than pushed out to the sides, so
the two pages stand evenly on the sheet instead of drifting apart with a hairline between them. No band
is narrower than the two margins that meet in the binding, and none narrower than the least a binding
takes, which is what a reader who has turned the margins off altogether still gets.

The sides of the device's own safe area are spent outside all of this, so the bands are equal within
the room the text may actually occupy: a phone on its side keeps its text clear of the notch and still
parts its pages by what it parts them from the glass.

One page on a sheet wider than 36 ems still has air at its edges with the margins turned off, and that
air is the measure: the page is held to it and centred, and what's left over stands outside it.

Both the head and the foot of a page keep a band of their own even where the device asks for none. An
edge with no notch and no indicator behind it gave the running head four points of air and stood it
against the glass, while the foot kept the indicator's room, and the page came out lopsided. The
running heads, the controls and the way back are all set on that band rather than on the window's own,
which is what keeps a control on the line its head is set on.

Everything below the spread knows only about a page. A page is measured, drawn and hit-tested in its
own coordinates, and the spread's whole job is to say how big one is and where on the sheet it stands.
So the sides of the device's safe area are spent outside the spread rather than in its gutter, which is
what makes both pages the same size: a chapter set for one is set for the other.

A tap arrives in the sheet's coordinates and is carried onto whichever page it landed on before
anything is asked about it. What comes back out, a note's marker or the box around picked words, is
carried the other way, since an aside is hung over the sheet.

### What each page names, and what the sheet names

The book's title and how far into it the reader is both belong to the sheet on a spread, each set once
in the middle: the title over the binding, the bar under it. Drawn per page the title came out as the
same words twice a few inches apart, which reads as a fault rather than as a running head. On a phone the
sheet is the page, and the page carries both.

A sheet carrying the book's own title page takes no running head at all, since that page already says
what the book is called, and neither does one carrying no text. `Sheet.showsTitle` is the whole of that
rule. The band each page keeps for a head is unchanged either way, so the text still starts where it
always did.

## Turning a page

A turn moves a sheet, so on a spread both pages go at once, the way they do in a book. `PageTurner`
knows nothing else about sheets: it asks for the one before, the one in front and the one after, and is
told whether there's anything to turn onto either side, cut yet or not. On a phone a sheet is simply a
page. A turn that lands tells the reader, which moves the model along its run of sheets and hands the
turner its sheets again in the same frame. The sheets either side wait at no opacity, and Core
Animation leaves such a layer undrawn until something shows it, so each page draws its text as soon as
it's set rather than in the first frame of the turn that brings it in.

The whole effect comes from one rule: sheet `n + 1` always sits above sheet `n`. Turning forward slides
sheet `n + 1` in from the right; turning back slides that same sheet off to the right and uncovers
sheet `n`. One offset drives both directions, so a half-finished turn can be reversed with no special
handling.

All three sheets stay in the window, the two not being shown at no opacity. UIKit only updates and
draws a view in a window, and a sheet kept out of it would slide in showing whatever page it held last. A reload asked for while a turn is settling waits until it
lands: the model moves under a turn all the time, cutting ahead and hiding the controls, and setting a
sheet's transform again stops the animation carrying it. A sheet taking a part in a turn is set where
that turn starts before it moves, since the place it waited in is where the page stands at rest.

A sheet is cut before it is needed, so a turn draws pages that already exist. Where one isn't ready, a
chapter still on its way from the service, the turn lands on a blank sheet that fills in as the text
arrives. That sheet stays in front while it waits: the model's own page is still the one the reader
left, and putting it back would show the old page again before the new one arrived.

Dragging forward, the incoming page is held 20pt inside its own leading edge, so the finger is on the
page it is pulling. It starts at the edge, though, and has to reach the finger first. Only the finger
moves it: each move carries it that far times one plus ten times the share of the width still between
them, so it closes a wide gap fast and a narrow one gently, and a finger held still holds it. Within
half a point of the finger it follows it exactly.

What lands the turn is the finger's own travel, not how far the page has come, and a flick back cancels
it however far it had got. A turn in flight is dropped when the app leaves the screen, since the
gesture that would have finished it is gone.

A turn the finger has let go of runs on for a fifth of a second, and a finger that arrives inside it
lands that turn at once and takes a page of its own. A drag only ever steers the turn it began.

The page behind draws back by 5% and darkens as the page in front covers it, and the page in front
carries a shadow along its edge, so the two read as one in front of the other whichever way the turn is
going.

At the end of the book, or before its start, there is no page to turn to and the current one
gives instead: it follows the finger through a rubber band that yields less the harder it is pulled,
reaching at most a fifth of the width, and springs back when the finger lifts.

Taps on either outer third turn forward, and swiping right is the way back. Turning past the end of a
chapter hands over to the next one, and past the start goes back to the previous chapter's last page.
The page the turn animates onto is the neighbouring chapter's own page, so the chapter swaps under the
animation and the reader sees one continuous turn.

Taps that arrive while a turn is still animating are queued instead of dropped, and the queue drains
as each turn commits, running faster while it has a backlog. A burst of taps stacks pages through and
settles where the reader asked.

The system's swipe-from-the-edge-to-go-back gesture never reaches the page, since the reader is
presented rather than pushed and the stack it would belong to is behind it. A drag in from the leading
edge turns back a page, like any other sideways drag.

## Finding a passage

The glyph that opens things also opens a bar at the foot of the page, on the line the progress is
set on. It holds the words to look for, how many places in the book carry them, and the way through
those places.

What stands at its far end depends on the keyboard, since the two are never both wanted. With the
keyboard up the reader is still typing and wants it out of the way, so the bar offers that; with it
down they're reading the places found and want the way to the next, so the bar offers the previous and
the next.

### Standing the bar clear of the keyboard

Three things have to be true at once here, and each of them is easy to get wrong on its own.

An overlay is laid out in the frame of what it covers. The page turns the safe area down, so the
overlay carrying the bar has the window's own foot for a bottom: nothing lifts it, and the bar sits
under the keyboard. So the keyboard is measured, in `KeyboardCover`.

What is measured is the overlap with the window, not the keyboard's height. The frame it publishes is
in screen coordinates and says how big the keyboard is, which is a different question: an iPad window
that doesn't fill the screen is covered by only the part of the keyboard that reaches into it.
Converting the frame into the window and intersecting is the only reading that holds in both cases,
and that wants a real `UIWindow`, which is why a view of no size sits in the bar's background to own
one. It listens for `keyboardWillChangeFrame`, not `keyboardWillShow`: a keyboard changes depth when
its own bar comes and goes, and a height read once is wrong from then on.

Then SwiftUI has to be told to stop. It lifts a view it believes the keyboard covers, and this one is
already moved by the measurement, so both at once is the same keyboard counted twice: about 110 points
of it on a phone. The bar stands at the foot of a layer of its own that turns the whole safe area down,
so the layer's foot is the window's and nothing moves it but the measurement.

That foot is the whole of the defect it had. Turning off the keyboard's lift alone left the bar keeping
the device's band for its own floor, while the keyboard it was padded by was measured from the window's
foot with that band already underneath it. The band was counted twice and the bar floated a home
indicator's worth above the keys.

Whichever stands deeper places it: the line the progress is set on, or the keyboard. Deeper rather
than one or the other, since both are now measured from that same foot.

With the keyboard away the bar stands where the progress does, an inset above the device's own
band. Not where the round controls stand: those are centred on the running head's line and hang below
it, which suits a mark the size of a fingertip and not a bar the width of the page.

`ReaderSearchUITests` measures the gap, and the number it allows is wider than the design's own air. A
test sees the keys alone, while the frame the keyboard publishes reaches about 44 points higher over the
row of guesses above them, and that is what the bar is placed against.

The search runs on the words submitted, not on every keystroke. It walks the book a chapter at a time,
pulling any chapter that isn't on the device yet, and publishes what it has after each one, so the
count climbs while the reader reads and the way through works before the walk is done. It carries the
reader to the first place at or past the page they were on the moment that much of the book has been
looked through.

The offsets are the trap. A chapter is searched as the book wrote its blocks, which carry no soft
hyphens and no heading; the reader sets a heading above them, so the chapter as it's laid out counts a
fixed amount more than the search did. So the jump doesn't trust the offset. It looks for the same
words in the laid-out chapter and takes the match nearest that offset. The shift is the same
everywhere in a chapter and separate sayings of a phrase are thousands of characters apart, which
leaves the nearest match the one the search meant. `FindInBookTests` pins it: the blocks and the
laid-out chapter agree on every place, and the nearest match is always the right one.

## The controls

A tap in the middle third brings back the status bar and the controls, a second tap sends them away,
and turning a page sends them away too.

The controls are the reader's own views rather than a toolbar, and each is a `GlassRow` of its own:
Close on the leading side, the bookmark on the trailing side, and one glyph beside it for everything
that opens something. The chapter list, the appearance form and the debug report live under that glyph.

Three panes rather than one. The bar is read over a page, so what stands on it is what's wanted while
reading, and the two that stay are the two that act on the page behind them. Grouping the menu in with
the bookmark read as a bar of odds and ends.

The two forms hang on the glyph rather than on the rows in the menu. A menu is gone by the moment its
row acts, and a popover hung on something gone has nothing left to point at, so it points at the glyph,
which is what the reader touched. They stand on the line the running head is set on, their middle on its middle,
so the two read as one line across the top of the page. A navigation bar can't do that: it centres what
it is given on its own height and reads no offset asking for anything else, which is why toolbar items
sat a bar's worth below the book's name.

Where they stand is asked of the system. A folding iPhone keeps a vertical bar down one side of the
screen in place of the bars at the top, and `DeviceBand` reads which side from `toolbarVerticalEdge`
(iOS 27.1). Where there is one, the controls go down that column as the system's own buttons do: 24pt
in from the edge, the way out just under the status items, the other two at the foot. How far down the
status reaches comes from `reservedRegions(kind: .occlusion)`, which grows with a Live Activity and lays
the reader out again when it changes; a system without it gets a fixed depth. `GlassRow` takes an axis
so a column of buttons is still one pane of glass.

The bar's column arrives as a side inset, 84pt on an unfolded Duo, and the window gives it back the
moment the status bar is hidden. The page makes no room for it: `DeviceBand.pageInsets` leaves that
side out, so a spread is set to the whole width and hiding the status bar with the controls moves
nothing. The price is paid while the controls are up, when the clock and the buttons stand over the
page's outer edge and can cover the end of a line. Guessing the side from the insets can't work, since
the inset comes and goes, and said nothing at all of a window wider than it is tall.

The reader overrides its own interface style to the page's light or dark, which reaches everything it
presents, the keyboard included. The window is left alone.

The status bar goes with the controls. A presented screen only owns the status bar if it says so, and
an over-full-screen presentation leaves it with whoever is underneath, so `Navigator` sets
`modalPresentationCapturesStatusBarAppearance` on the screen it presents. The reader's own
`prefersStatusBarHidden` is what answers from there.

Showing the controls moves no text: the page ignores the safe area and takes its size from the window,
so nothing pagination depends on changes when they appear.

## Staying ahead of the reader

Nothing in a turn waits for work that could have been done earlier:

- Parsing, language detection and word binding run in a detached task.
- The chapters either side are laid out while the reader is busy with this one, so crossing a chapter
  break costs a page turn instead of a round trip.
- Chapter bodies come from `SQLiteBookStore` before the service is asked, and land there when they arrive.

A chapter over 239 KB is long enough that the reader should be told what is happening, so the layout
reports how far it has got and the page shows a progress bar instead of a spinner. Ordinary chapters
are a fiftieth of that and never see it.

Re-pagination runs whenever the page size or the style changes, and the old layout stays on screen
until the new one is ready. The reader's position survives it because the model keeps a character
offset rather than a page number: a larger font means the same text spans more pages, so a page index
means nothing across a restyle. That offset is also the only reading position that survives a
relaunch exactly: the service keeps a percentage of the chapter, which doesn't say which page.

A page turn writes it 400ms later, so a run of turns writes once. Leaving the reader and the app
leaving the screen give that wait up: `flushPosition` writes at once and reports upstream whatever the
last coarse step sent, because a suspended app never runs a task that is still waiting.
