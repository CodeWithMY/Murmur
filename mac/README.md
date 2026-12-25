# Murmur for Mac

Hold fn (🌐), speak, and release. The text is pasted at your cursor, with filler
words removed and spoken corrections applied.

To change text you've already written, select it, hold Right Command (⌘) and say what to do, such as
"make this shorter", "translate to Hindi" or "write a reply saying yes". The result replaces the
selection as plain text. Undo (⌘Z) brings the original back.

Opening Murmur shows its window. It keeps running in the menu bar when you close it.

| Page | What it's for |
| --- | --- |
| Home | Everything you dictated in the last 30 days, with search |
| Insights | Streak, words, speed and the apps you dictate in |
| Dictionary | Names and terms to spell your way |
| Snippets | Short phrases that type long text |
| Style | Capitals and full stops, for each kind of app |
| Transforms | Names for edits you make often, such as "polish" |
| Scratchpad | A note to dictate into |
| Settings | Keys, cleanup, opening at login, and what to keep |

A guide opens the first time Murmur runs, and whenever it's missing a permission.

- Murmur needs Microphone (to hear you) and Accessibility (to see the key and paste).
- macOS also reacts to fn unless **System Settings > Keyboard > Press 🌐 key to** is "Do Nothing". On a
  keyboard without fn, choose another key in Murmur's settings.
- A recording ends by itself after 10 minutes, in case the key gets stuck.
- Press Escape while holding to cancel. Quick taps, and shortcuts such as ⌥E and ⌘C, are ignored.

## Building

Needs macOS 26, Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
The Xcode project is generated. Change `project.yml`, not the project.

| Script | What it does |
| --- | --- |
| `./install.sh` | Builds Murmur and installs it in `/Applications`. Run it again to update. |
| `./run.sh` | Builds and launches Murmur from here, for development. |
| `./test.sh` | Runs the tests. |

Both copies share the same settings, history and permissions, and only one runs at a time.

The installed app is signed for development, so it's for this Mac. Giving it to other people needs a
Developer ID certificate from the paid Apple Developer Program, and notarization by Apple.

## What it costs

Nothing beyond a Claude plan you already have.

- **Dictation and cleanup are free.** They run on this Mac: Apple's speech engine, a set of rules, and
  Apple's language model for corrections such as "scratch that". That last one needs Apple Intelligence
  to be on. If it's off, those corrections stay in the text.
- **Voice edits use your Claude plan** through [Claude Code](https://code.claude.com/docs/en/setup), and
  count towards its normal limits. Murmur won't run them unless Claude Code is signed in to a plan. It
  hides API keys and Claude Console sign-ins from it, because those are billed by use. If you turned on
  usage credits, edits pause at 90% of a limit, so that going over it isn't charged.

This works because everyone signs in to Claude Code themselves, for their own use. Anthropic doesn't
allow apps to offer Claude sign-in or to share one plan between people.

## What leaves this Mac

Nothing you dictate. When you make a voice edit, Claude gets the selected text, what you asked for, the
name of the app you're in and your dictionary words. Audio, snippet text, history and Insights are never
sent.

History, Insights and everything else are in `~/Library/Application Support/Murmur`.
