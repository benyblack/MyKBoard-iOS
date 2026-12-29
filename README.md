# MyKBoard for iPhone

An iPhone keyboard with glide typing for English, Swedish and Persian.
Fully offline: it never uses the internet, and learned words stay on the phone.

<img src="docs/keyboard.png" width="620" alt="Gliding “world” in English with the light theme, and «سلام» in Persian with the dark one">

This is the iPhone version of [MyKBoard for Android](https://github.com/benyblack/MyKBoard), with the same dictionaries and the
same way of guessing words. It is made for personal use and has so far only been tested in the iPhone simulator.

## Install

There is no ready-made app to download, so you build it yourself. You need a Mac with Xcode 26 or later,
[XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`), an iPhone with iOS 17 or later, and an Apple developer account.

    cp Config/Local.example.xcconfig Config/Local.xcconfig   # then fill in your team
    xcodegen generate
    open MyKBoard.xcodeproj

Choose your iPhone at the top of Xcode and press Run. Then, on the phone:

1. Settings → General → Keyboard → Keyboards → Add New Keyboard → MyKBoard.
2. If you like, tap MyKBoard in that same list and turn on Allow Full Access.
3. In any text field, hold the globe and pick MyKBoard.

**Full access** is optional. iOS only lets a keyboard vibrate, read the clipboard or share files with its app when it is on.
Without it the keyboard still learns your words, but the app can't show, export or import them.

## Use

- Glide across letters to write a word; the strip shows alternatives. Backspace removes the whole glided word.
- The strip also guesses the next word, from the one before it and from phrases you have used.
- Backspace right after a finished word brings its suggestions back, to pick another one.
- Drag left from backspace to delete whole words; drag back to restore them.
- Smiley: emoji (hold one for skin tones). Three dots: clipboard, one-handed keyboard, settings, hide the keyboard.
- EN, SV or فا: next language. Hold it for the iPhone's other keyboards. Languages you don't need can be turned off in the app.
- Hold a key for digits and accents. Drag the space bar to move the cursor.
- Double-tap shift for caps lock. Double space writes a full stop.
- Backspace right after an autocorrection restores what you typed. Do it twice for the same word and the keyboard learns it; tapping your own spelling in the strip teaches it at once.
- Autocorrect leaves rare but real words alone, unless a very common word is a slip away.
- Hold a word in the strip to forget it, or find it in the app under "See or forget single words".
- Persian: the half-space in «می‌کنم» is added automatically; the «نیم» key types one by hand.

The app has switches for each language, a light or dark theme, a number row, keyboard height, how long to hold a key, and switches for all suggestions.

## What iOS doesn't allow

- Keyboards can't use the microphone. iOS shows its own one below the keys.
- iOS uses its own keyboard for passwords, and some apps, such as banks, allow no others.
- The clipboard is only looked at when you open that page, and iOS may ask for permission then.
- A keyboard that uses too much memory is ended by iOS. MyKBoard uses about 30 MB while typing and 40 to 50 MB while scrolling through emoji, measured in the simulator.

## Learned words

The keyboard learns the words you type and which words you type after them, looking back two words.
They exist only on the phone. The app can export them to a text file and import it again; importing merges, it never removes words.
Files from the Android version work too.

## Code

- `Core/`: the engine, a Swift package without any interface: `GlideDecoder` (traces), `TapCorrector` (typing, using where each key was touched), `Engine` (both, plus context and learned words), `Layouts`. The dictionaries stay in files that are mapped into memory.
- `Keyboard/`: `KeyboardView` draws and handles touch; `PanelView` shows emoji and the clipboard; `KeyboardViewController` edits the text field.
- `App/`: settings and learned words. `Shared/`: what the app and the keyboard both use.
- `Dictionaries/` is copied from the Android project, whose `tools/` folder builds it.
- `project.yml` describes the Xcode project. `tools/icon.swift` draws the app icon.

Tests, on the Mac: `cd Core && swift test -c release -Xswiftc -enable-testing`. They include accuracy on simulated sloppy typing and gliding.

## Licence

MyKBoard is free software under the [GNU General Public License, version 3](LICENSE).
The font, emoji list and language data build on the work of others under their own terms: see
[the credits](Licenses/CREDITS.txt), also shown in the app. The word statistics include
counts from film subtitles collected by [OpenSubtitles](http://www.opensubtitles.org/).
