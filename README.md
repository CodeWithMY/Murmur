# Murmur

Dictation for Mac. Hold fn (🌐), speak, and release. The text is typed at
your cursor, with filler words removed and spoken corrections applied. To change text you've already
written, select it, hold Right Command (⌘), and say what to do, such as "make this shorter".

Dictation runs entirely on your Mac. Voice edits use your own Claude Code sign-in and your Claude plan.

![The Journal: a list of dictations on the left, and on the right the finished text above what was actually said](docs/screenshots/journal.png)

## Features

- **Hold to dictate.** Hold fn, speak, release. Quick taps and shortcuts are ignored.
- **Hands-free.** Double-tap fn to start and tap once to finish, for when you have a lot to say.
- **Two speech engines.** Whisper (large-v3-turbo) writes the text and is told how you spell names.
  Apple's speech engine checks it and takes over when the two disagree or Whisper is unavailable.
- **Words in context.** The text before your cursor and the meaning of the sentence help to tell apart words that
  sound the same, such as "sell" and "cell".
- **Hindi and English.** Switch between them while you talk. Each sentence is written in its own language.
- **Cleanup.** Filler words, capitals, full stops and spoken corrections are handled locally.
- **Smarter cleanup.** An optional 5 GB model, also on your Mac, puts right misheard words and lays out lists.
  A check refuses anything that isn't what you said.
- **Voice edits.** Select text, hold Right Command, and say "polish", "translate to Hindi" or "reply saying yes".
- **Learns names.** Fix a name after Murmur types it, and it offers to remember the spelling.
- **Phrasebook.** Spellings for names and terms, shorthand that expands to long text, and recipes for
  voice edits you make often.
- **Tone.** Capitals and full stops for each kind of app.
- **Journal.** The last 30 days, with search, next to what you actually said.
- **Patterns.** Words per day, days in a row, speed and the apps you dictate in.
- **Notepad.** A note to dictate into.

## Screenshots

While you hold the key, a small tag under the menu bar shows that Murmur is listening.

<img src="docs/screenshots/listening.png" width="180" alt="A small tag with a ripple mark that says Listening">

**Patterns**, in dark mode: words per day, pace, habits and where you talk.

![The Patterns page, with words per day drawn like a sound recording, a pace scale and a column for each kind of app](docs/screenshots/patterns.png)

**Phrasebook**: names and terms spelled your way.

![The Spellings table in the Phrasebook, with a column for the word and one for what it's heard as](docs/screenshots/phrasebook.png)

The text and numbers in these pictures are made up.

## Requirements

- Apple silicon Mac
- macOS 26 or later. The Whisper engine needs macOS 27.
- Xcode, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

## Quick start

```bash
cd mac
./install.sh
```

This builds Murmur, installs it in `/Applications` and opens it. Run it again to update.
For the optional Whisper engine, the speech model and the full list of scripts, see
[mac/README.md](mac/README.md).

## Repository layout

| Path | What's in it |
| --- | --- |
| `mac/` | The Mac app, written in Swift and SwiftUI. Start with [mac/README.md](mac/README.md). |
| `mac/Murmur/` | App sources: dictation, hotkeys, insertion, cleanup, speech engines and the main window |
| `mac/MurmurTests/` | Unit tests and audio fixtures |
| `mac/whisper/` | Scripts that bundle the Whisper speech engine into the app |
| `brain/` | An older Python service for cleanup and edits. The Mac app no longer uses it. |

## Privacy

Audio, dictated text, shorthand, the journal and Patterns stay on your Mac. For a voice edit, Claude receives
only the selected text, your instruction, the name of the app you're in and your spellings.
Murmur reads the text just before your cursor to recognise words better. That's never saved or sent.
For up to 90 seconds it also looks at what it pasted, to see if you fix a name. Only a spelling you choose to
save is kept. You can turn this off in Settings.
The full list is in [mac/README.md](mac/README.md#what-leaves-this-mac).

## Status

Murmur is in early development. The app is signed for development only and isn't yet notarized
for distribution. The release script for that is [mac/release.sh](mac/release.sh).

## Tests

```bash
cd mac
./test.sh
```

## License

MIT. See [LICENSE](LICENSE).
