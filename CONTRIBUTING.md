# Contributing to Churchfront Screens

Thanks for helping. Churchfront Screens runs the screens in real church services, so changes are judged first by
whether they are safe to run on a Sunday morning.

## Getting set up

You need Xcode 26 or the matching Command Line Tools (Swift 6.2, macOS 26 SDK) to build. The app itself runs on macOS 14 and
later; features that need macOS 26 (hearing the guide track, timing slides from audio) switch off on older systems.

```sh
swift build                      # debug build, self-tests included
Tools/make_app.sh debug          # makes "Release/Churchfront Screens.app"
```

Blackmagic DeckLink output needs Blackmagic's Desktop Video SDK headers, which can't be included here. See
`Vendor/DeckLinkSDK/README.md`. Everything else builds without them.

Always run development copies against a throwaway library, so your own library and outputs are never touched:

```sh
CUESCREENS_LIBRARY=/tmp/screens-test "$(swift build --show-bin-path)/CueScreens"
```

In a test library, set every screen's output to None so no display or video device gets taken over.

## Tests

The app's self-tests live in `Sources/CueScreens/SelfTests`. They are compiled into debug builds only and each one
runs when its `CUESCREENS_<NAME>TEST` variable is set. The runner opens a debug copy on a throwaway library, collects
the report and prints what failed:

```sh
Tools/dev/run_selftests.sh               # the main regression suite (BUGFIX)
```

The other suites in that folder are older and narrower; each file's header says how it is run.

Add a check for every bug you fix and every behaviour you add, in the suite closest to it. Use public-domain or
made-up text in tests, never real song lyrics.

## Making a change

1. Open an issue first for anything larger than a small fix, so we can agree on the approach.
2. Keep a pull request to one change. Describe what it does and how you tested it.
3. Make sure `swift build` and `swift build -c release` both succeed and the self-tests pass.
4. Add a line to `CHANGELOG.md` under Unreleased.

### Code style

- Follow the code around you: SwiftUI and AppKit, `@MainActor` for anything that touches the library or the UI.
- Comments say what the code does and why, in plain sentences. Leave out names, dates and ticket numbers.
- What users see uses the app's own words (Show, Edit, Stream, Setup; looks, overlays, canvases).
- Anything that listens on the network or sends to another computer is off in a new library, goes through
  `NetAccess`, and can't be switched on by the Claude connector.

### Text and translations

The English text in the code is the key; `Resources/<language>.lproj/Localizable.strings` holds the other languages.

- Text written straight into SwiftUI (`Text("Next")`, `Button("Clear all")`) is looked up on its own.
- Text that is a `String` (a title for one of our own controls, an alert, an error, a status) needs `tr("...")`.
  Use `trKnown(value)` for an enum's raw value, and `tr("Message", meaning: "sermon")` when one English word needs two
  translations.
- Don't wrap what is stored, compared or read by a machine: names of new objects, section names, command words, log
  lines, Claude tool descriptions.
- Run `Tools/dev/check_translations.py` after changing text. It lists what is missing in each language.

`swift build` alone has no language files and is always in English. To see a translation, build the app with
`Tools/make_app.sh debug` and pick the language in Settings, General.

### Changing the stored format

People open the library they have been building for years with each new version of the app. The library (`show.json` and
the files in `Presentations`) has a version, `schemaVersion` in `show.json`, and
`Sources/CueScreens/Model/LibraryUpgrade.swift` holds the steps that bring an older one up to date, one version at a
time. The app copies the files into `Backups` before it writes an upgraded library, and an app that finds a library
newer than it knows opens it without saving.

**No step is needed** to add a key that has a sensible default when it's missing (decode it with one, as in
`LenientDecoding.swift`), or to stop using a key.

**Add a step** when an existing file would be read wrongly or lose something: a key or enum case renamed, moved,
split or removed, a value whose type, unit or meaning changes. Add one as well, with nothing in it, when an older app
saving the library would do damage: the new version number is what stops it.

To add one:

1. Append a `Step` to `LibraryUpgrade.steps`. The version is the number of steps, so it goes up by itself. Never
   change, reorder or remove a step that has been in a release.
2. Work on the raw JSON, not on the app's types (`Presentation`, `ShowConfig`), which will have moved on by the time
   someone runs the step on an old library.
3. Leave alone what is already in the new form, and anything that isn't the shape you expect. A step can meet both:
   a damaged or missing `show.json` counts as version 0, and so does a library last saved by a copy of the app from before
   versions.
4. Throw when the step can't go on, and never force unwrap. After a throw nothing is written and the library opens without
   saving; a crash would stop the app from opening at all.
5. Change presentations in place. A step can't add or remove their files.
6. The same steps run on old backups when they are restored and on `.cuescreens` files, where dates are numbers instead of
   text and `show` holds only the lists the file carries. Change `LibraryBundle.Payload.newest` only when the
   file's own layout changes.

Then add a check to `Sources/CueScreens/SelfTests/UpgradeSelfTest.swift`: a small library in the old form
(`library(version:)`, with made-up text) opened with `Store(root:)`, showing that what the step touches comes through,
that the rest is unchanged, and that running the step on data already in the new form changes nothing.

### Working with other companies' software

Build only from our own ideas and public information. Integrations use only what another company publishes for that
purpose (documented APIs, file formats a church owns and exports). Never copy code, text, icons or layouts from
another app, read files inside another app's bundle or sandbox, or use private or undocumented interfaces. If a
change seems to need any of that, open an issue and ask first.

## License

By contributing you agree that your contribution is licensed under the Apache License 2.0 (see `LICENSE`).
