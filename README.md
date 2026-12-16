<img src="Resources/icon.png" width="112" alt="">

# ClockCue

ClockCue is a Mac app made to keep your speaker notes hidden while you share your whole screen. You see the notes in a small window on top of your other apps. The people in the call should see your screen without them.

You give it your slides and your speech, and it shows each part beside a picture of its slide. It also works with a speech alone, for example when you give a demo.

<img src="docs/demo.gif" width="760" alt="A deck and a speech file are dropped on the ClockCue Library. It takes a picture of each slide and lists it beside its notes. After a click on Present, the first slide fills the screen with a small notes window at the top. Control, Option and the right arrow move the notes to the next slide. At the end a switch changes from You see to They see, and the notes window is gone while the slide stays.">

I share my whole desktop in calls, and I don't use PowerPoint, so I had no presenter view. I read my speech from a phone next to the laptop instead. With ClockCue I can read it on the Mac.

**Try it in your own meeting app before you rely on it.** Start a call, join from your phone, share your whole screen and look at the phone. [Check hiding](#check-hiding) keeps track of what you found.

| | Where it stands today |
|---|---|
| Hidden in Teams | yes, in one real call on 16 December 2026, watched from a second laptop (Teams 26334.2006.5488.1498, macOS 27.2.1) |
| Hidden in Google Meet, Zoom | not checked in a real call yet |
| How it hides | it asks macOS to leave the window out of captures; an app that captures another way can still show it |
| Follows your deck | no: you turn the deck and the notes separately |
| Version | 0.3.0, built on your Mac with one script, used on one Mac so far |

## Install

You need a Mac on macOS 15 or later and Apple's command-line tools (`xcode-select --install`).

```sh
git clone https://github.com/marykovziridze/clockcue
cd clockcue
./install.sh
```

The script builds the app, puts it in `~/Applications` and opens it. To keep it at hand, drag it from there to the Dock. There is no download to double-click: I don't sign the app with an Apple developer certificate, so macOS would stop a ready-made copy.

`./install.sh --remove` takes the app out and leaves your talks.

## Add a talk

Drop the deck and its speech on the Library together. To try it, use the cat's talk in [example](example): `deck.html` and `speech.md`.

- **Deck:** HTML or PDF. Save PowerPoint and Keynote files as PDF first.
- **Speech:** Word, PDF, text or Markdown. Start each slide's part with a line like `Slide 3: The results (5 to 7 min)`. Markdown headings, numbered headings and dividing lines work too.
- **Or one page with both:** an `.html` page with a card per slide, its picture and its notes.

**No slides?** Drop the speech alone, also as a web page. Each heading becomes a step, so name the steps after what you do on screen: "Open the app", "Show the search". The notes get the full width of the window, with the step's name above them. A speech without headings is one text to scroll. [example/demo.md](example/demo.md) is the cat's demo.

<img src="docs/library.png" width="760" alt="The ClockCue Library. On the left a search field and the list of talks. On the right every slide of the open talk beside its notes, with buttons to move notes up or down, and Delete and Present at the top. Quit ClockCue is at the bottom left.">

In a talk with a deck, a slide without notes shows up in red, and so do notes without a slide. "Move notes down" shifts that slide's notes and all later ones by one slide, and "Move notes up" closes the gap again. Everything you type is saved at once.

## Present

| Keys | What they do |
|---|---|
| Control Option → or ← | next or previous slide or step |
| Control Option ↓ or ↑ | scroll the notes |
| Control Option N | show or hide the window |

The shortcuts work while your deck or browser is in front, and the window never takes the keyboard from it.

Point at the window to get its buttons: previous and next, the Library, text size, how see-through it is, and Hide. Hide takes the window away and leaves ClockCue running: Control Option N or a click on the menu bar icon brings it back. To end ClockCue, press "Quit ClockCue" in the Library. Drag the window anywhere to move it, or drag an edge or a corner to resize it. It remembers its place and size. Click the clock to start it. It turns red when you pass the time you planned for the slide.

## Check hiding

"Check hiding" in the Library answers two questions.

**Does macOS leave the notes out right now?** "Check now" puts up two squares, one normal and one hidden the same way as your notes, and a test pattern in place of your speech. Then it captures the screen. It says "Hidden" only if it found the normal square and saw straight through the hidden windows in every picture. A faint trace or a single flash counts as visible, and if the normal square is missing it says "Couldn't check". Don't run it while you share.

**Does your meeting app leave them out?** Only a real call shows that, because an app can capture the screen another way. After a test call, press "It was hidden" or "It was visible". ClockCue remembers it with the versions of the app and macOS, and asks for a new test when one of them changes. It can't notice a change on the side of Google Meet's website.

"Check now" needs the Screen Recording permission, and macOS asks for it the first time. Nothing else in ClockCue uses it. The pictures are judged in memory and never saved. After an update of ClockCue, macOS asks again.

## What others can still see

- The ClockCue icon in the Dock, if you put it there.
- The small icon in the menu bar, a clock in a square with one sharp corner. It opens no menu and doesn't say what it is for.
- Finder and the file pickers. Add your talks before you start sharing.

ClockCue itself uses no tooltips, menus or pop-ups near your notes, because macOS draws each of those in a window of its own.

## Your talks

They stay on your Mac, as plain folders in `~/Library/Application Support/ClockCue/Talks`. No account, no telemetry. While ClockCue reads an HTML deck, it blocks the page from the internet, so web fonts and online pictures are missing from the slide pictures; save such a deck as PDF.

There is no copy anywhere else. "Export all" puts every talk in one zip, and dropping that zip on the Library brings them back.

## Similar apps

On 14 December 2026 I read the pages of three other Mac apps that say they hide notes from a screen share.

| App | What its page says |
|---|---|
| [Offstage](https://apps.apple.com/us/app/offstage-hidden-speaker-notes/id6831901578) | free, on the Mac App Store; imports text or Markdown; scrolls by itself |
| [NotchPrompter](https://github.com/jpomykala/NotchPrompter) | sits in the notch; voice activation |
| [ShowNotes](https://shownotes.app/teleprompter-for-mac/) | $19 once; cue cards in several decks |

None of the three pages mentions a picture of each slide next to its notes, or reading a deck. That is what ClockCue is for. If you only need text, they are quicker to install.

## Tests

```sh
swift test                              # needs Xcode
swift run ClockCue --check /tmp/shots   # tests the real windows and draws them, with nothing on screen
scripts/pictures.sh                     # redraws the pictures on this page from the example talk, needs ffmpeg
```

`--check` uses the talks in your Library. The windows in the pictures are the app's own; the desktop, the pointer and the keys around them are drawn.

## Related

[ClockOffice](https://github.com/marykovziridze/clockoffice) shows which Claude Code session is waiting for you, and [Clockwork](https://github.com/marykovziridze/clockwork) keeps parallel sessions from overwriting each other's work. Same dial.

## License

MIT. Provided as is, without support.

Made by [Mary Kovziridze](https://github.com/marykovziridze).
