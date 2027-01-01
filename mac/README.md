# Murmur for Mac

Hold fn (🌐), speak, and release. The text is pasted at your cursor, with filler
words removed and spoken corrections applied.

To change text you've already written, select it, hold Right Command (⌘) and say what to do, such as
"make this shorter", "translate to Hindi" or "write a reply saying yes". The result replaces the
selection as plain text. Undo (⌘Z) brings the original back.

Opening Murmur shows its window. It keeps running in the menu bar when you close it.

| Page | What it's for |
| --- | --- |
| Journal | Everything you dictated in the last 30 days, with search and what you actually said |
| Phrasebook: Spellings | Names and terms to spell your way |
| Phrasebook: Shorthand | Short phrases that type long text |
| Phrasebook: Recipes | Names for edits you make often, such as "polish" |
| Tone | Capitals and full stops, for each kind of app |
| Patterns | Words per day, days in a row, speed and the apps you dictate in |
| Notepad | A note to dictate into |
| Settings | Keys, cleanup, opening at login, and what to keep |

A guide opens the first time Murmur runs, and whenever it's missing a permission.

- Murmur needs Microphone (to hear you) and Accessibility (to see the key and paste).
- macOS also reacts to fn unless **System Settings > Keyboard > Press 🌐 key to** is "Do Nothing". On a
  keyboard without fn, choose another key in Murmur's settings.
- To talk without holding the key, tap it twice. Tap it once to finish. You can type and switch apps
  meanwhile, and the text goes wherever the cursor is when you finish. Settings has a switch for this.
- A recording ends by itself after 10 minutes, in case the key gets stuck or you forget. It also ends when the
  Mac is locked or goes to sleep. Then nothing is pasted, and the text is in the Journal and under **Copy Last
  Transcript** in the menu.
- Press Escape to cancel. Quick taps, and shortcuts such as ⌥E and ⌘C, are ignored.

## Building

Needs macOS 26, Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
The Xcode project is generated. Change `project.yml`, not the project.

For the best accuracy, run `brew install whisper-cpp` and then `whisper/prepare.sh` once before building.
It says how to get the speech model if that's missing. Without this step Murmur still works, but with
Apple's speech engine alone.

For smarter cleanup, run `brew install llama.cpp` before `whisper/prepare.sh`, and download the model once
with `whisper/get-cleanup-model.sh`. It's 5.15 GB and needs 16 GB of memory.

| Script | What it does |
| --- | --- |
| `./install.sh` | Builds Murmur and installs it in `/Applications`. Run it again to update. |
| `./run.sh` | Builds and launches Murmur from here, for development. |
| `./test.sh` | Runs the tests. |
| `whisper/get-cleanup-model.sh` | Downloads the model for smarter cleanup to `~/Library/Application Support/Murmur/Models`. |
| `whisper/prepare.sh` | Collects Whisper for the next build. Run it again after updating `whisper-cpp`. |

Both copies share the same settings, history and permissions, and only one runs at a time.

The installed app is signed for development, so it's for this Mac. Giving it to other people needs a
Developer ID certificate from the paid Apple Developer Program, and notarization by Apple.

## How it hears you

Two free speech engines listen at the same time, both on this Mac:

- **Whisper** (large-v3-turbo) writes the text. It's told your spellings, so add names there.
- **Apple's engine** checks it, because Whisper makes up words in silence and sometimes skips some. Its text
  is used if the two are very different, or if Whisper isn't there or takes over 4 seconds.

Some words sound the same, so only the meaning can tell them apart. Murmur uses it in two ways:

- **What's already written.** Whisper is shown up to 200 characters before the cursor, so it knows the
  subject. Code, text that starts in lower case and text in other scripts are left out, because
  Whisper copies their style. Some apps don't share their text, and then nothing changes.
- **Sound-alikes.** Apple's language model chooses between pairs such as "sell" and "cell", "buy" and "by", or
  "stocks" and "strokes". It can't write anything else, and a change needs the same answer twice. This is part
  of cleanup, needs Apple Intelligence, and adds 0.2 to 1.5 seconds, but only when one of those words comes up.
  The list is in `Murmur/SoundAlikes.swift`. The Journal shows what was heard.

On 40 sentences spoken by the Mac's Indian English voices, each once clean and once quiet and noisy:

| | Wrong words, clean | Wrong words, noisy | Names right, of 62 |
| --- | --- | --- | --- |
| Apple's engine alone | 8.8% | 14.7% | 37 |
| Both | 4.2% | 7.1% | 41 |
| Both, with the names in Spellings | 3.2% | 4.6% | 57 |

Text appears about 0.3 seconds after you stop on an M5 Pro, instead of 0.1. Whisper adds 550 MB to the app and
uses about 0.8 GB of memory, which is freed after 10 minutes without dictating. It needs macOS 27, because
that's what Homebrew's copy was built for.

## How it cleans up

Rules go first. They take out filler words, apply simple corrections and write times as 4:30. Then, if it's
there, Google's Gemma 4 E4B goes over the text on this Mac. It puts right words that were misheard, applies
spoken corrections and lays out lists.

A language model can also answer a question you dictated, or reword it. So `SafeRewrite.swift` compares the
result with what you said, and refuses it unless every change is a word that sounds alike, something you took
back, or a list. Then the text stays as the rules left it.

On 49 new sentences with misheard words, corrections, lists and traps:

| | Right |
| --- | --- |
| Rules and Apple's small model | 27 |
| With Gemma | 44 |

It adds about 0.1 seconds to a sentence and 0.5 seconds to 110 words on an M5 Pro. Long dictation is cleaned up
while you're still talking. After 2.5 seconds Murmur stops waiting and uses what it has. The model takes up to
5 GB of memory, which is freed after 10 minutes without dictating. Settings has a switch for it.

## Hindi and English together

Whisper has to be told which language it's hearing. Told English, it skips Hindi or makes up an English sentence.
With **I also speak Hindi** on in Settings, Murmur checks the language of each phrase while you talk, and splits
the audio where it changes. Hindi is written as हिन्दी, with English words in between left in English. It's on from
the start if your Mac's region is India or Hindi is one of its languages. It needs Whisper.

- In 32 English recordings, turning this on changed nothing.
- Sentences take no longer. Phrases of less than a second take about 0.25 seconds more.
- A very short Hindi phrase by itself, such as "हाँ" or "क्या हुआ?", can still be taken for English.
- Smarter cleanup and the sound-alike check leave Hindi sentences as Whisper wrote them.

These were tested with computer voices, not with people.

## How it learns spellings

When you fix a name in text Murmur just pasted, it offers to remember it. Say yes, and the word goes into
Phrasebook: Spellings, with what Murmur wrote instead. Ordinary words aren't offered. If you change "role" to
"roll", that was one sentence, not a rule.

To notice this, Murmur looks at the pasted text for up to 90 seconds, or until the next dictation. That text is
only in memory, and nothing is saved unless you click Save. It only works in apps that let other apps read
their text fields. Settings has a switch for it.

## What it costs

Nothing beyond a Claude plan you already have.

- **Dictation and cleanup are free.** They run on this Mac: Whisper, Apple's speech engine, a set of
  rules, and Apple's language model for corrections such as "scratch that" and for words that sound alike. That
  last one needs Apple Intelligence to be on. If it's off, those stay in the text as they were heard. The model
  for smarter cleanup is free too.
- **Voice edits use your Claude plan** through [Claude Code](https://code.claude.com/docs/en/setup), and
  count towards its normal limits. Murmur won't run them unless Claude Code is signed in to a plan. It
  hides API keys and Claude Console sign-ins from it, because those are billed by use. If you turned on
  usage credits, edits pause at 90% of a limit, so that going over it isn't charged.

This works because everyone signs in to Claude Code themselves, for their own use. Anthropic doesn't
allow apps to offer Claude sign-in or to share one plan between people.

## What leaves this Mac

Nothing you dictate. When you make a voice edit, Claude gets the selected text, what you asked for, the
name of the app you're in and your spellings. Audio, shorthand text, the journal and Patterns are never
sent.

When you start to speak, Murmur reads the text just before the cursor to recognise words better. That stays in
memory, is never saved or logged, and isn't done in password fields.

The journal, Patterns and everything else are in `~/Library/Application Support/Murmur`.
