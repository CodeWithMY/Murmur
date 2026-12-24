# Murmur for Mac

Hold Right Option (⌥), speak, and release. The text is pasted at your cursor, with filler
words removed and spoken corrections applied.

- `./run.sh` builds and launches the app. `./test.sh` runs the tests.
- Needs macOS 26, Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and
  [uv](https://docs.astral.sh/uv/) (`brew install xcodegen uv`).
- The Xcode project is generated. Change `project.yml`, not the project.
- Murmur needs Microphone (to hear you) and Accessibility (to see the key and paste).
- Press Escape while holding to cancel. Quick taps and ⌥ shortcuts such as ⌥E are ignored.
- The app starts the cleanup service in `../brain` itself, from this checkout. If you move the
  checkout, run `./run.sh` again.

## What leaves this Mac

Audio never does. Apple's speech engine transcribes it here.

With **Clean Up with Claude** on (in the menu), each transcript goes to Claude along with the name
of the app you're in and your dictionary words. Snippet text and history are never sent. With it
off, nothing is sent. If Claude can't be reached, you get the raw transcript.

History, dictionary and snippets are in `~/Library/Application Support/Murmur`.
