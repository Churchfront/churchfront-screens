# Changelog

All notable changes to Churchfront Screens are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## Unreleased

### Added
- The app is in Traditional Chinese (Taiwan) as well as English: menus, windows, settings, alerts and the phone remote.
  It opens in English; pick Chinese, or the same language as the Mac, in Settings, General, Language. A change shows
  the next time the app opens; Relaunch Now beside it does that, after asking. Names people give things, section names
  (Verse, Chorus), command words, the activity log and the Claude tools stay as they are.
- `Tools/dev/check_translations.py` finds text without a translation. CI runs it.
- The library records the version of its format (`schemaVersion` in show.json). An older library is upgraded step by
  step when it opens, after its files are copied to Backups as they are. The last 10 of these backups are kept
  apart from the 30 daily ones. An upgrade that is interrupted is undone from that backup and started over.
- A library saved by a newer version of the app opens without saving, or the app can quit; it is never saved over. The
  same goes for a library that can't be read, backed up or upgraded.
- The app says at launch, and in Settings, Library and Backups, what in the library couldn't be read: a damaged
  show.json, presentation files by name, and entries left out of a list.
- Restoring a backup and importing a playlist file upgrade what an older version made and refuse what a newer one made.
  Playlist files now record the format too.

### Changed
- When show.json is there but can't be read, nothing is saved, where before presentations still were.
- A backup isn't restored when a backup of the library as it is now can't be made first.

### Fixed
- Saving could write over a presentation file that couldn't be read, or one of two files with the same id, when a
  presentation had the same name.
- Entries that couldn't be read were lost at the next save. The files are copied to Backups first.
- A damaged show.json that couldn't be moved aside was saved over.
- A read-only open (the screens engine, or a library another Mac has open) no longer moves a damaged show.json aside or
  makes folders.
- Claude no longer opens the app by starting up or beginning a new chat. The connector (0.2.2) lists its tools from
  the open app, the copy saved last time, or a copy packaged with it; only using a tool opens the app.

## 0.2.0 - 2026-12-01

### Added
- MIDI note map: notes select playlists and items, fire slides, clear layers and run macros.
- Presentation API: answers the requests documented for ProPresenter's network API on a port of its own, so
  playback and show apps built for that API can drive the app.
- Follow ProPresenter: shows the slide ProPresenter has live, read through its published API.
- `Tools/dev/run_selftests.sh`, contributor docs and a CI build.

### Changed
- Self-tests are compiled into debug builds only.
- The app's folders and NDI outputs use its name: a new library goes in Documents/Churchfront Screens, recordings in
  Movies/Churchfront Screens, and NDI outputs appear as "Churchfront Screens <name>". A Mac with an existing
  CueScreens folder keeps using it, so no library or recording moves. NDI receivers set up for "CueScreens <name>"
  need to pick the new source name once.
- NDI loads only the shared NDI runtime (installed from ndi.video; it comes with the free NDI SDK for Apple), not
  copies inside NDI's own apps. A Mac with only NDI Tools needs the runtime installed once. Screen Setup links to
  ndi.video next to the NDI output.
- The Chord Charts folder is the folder last picked a chart from, or Documents/Chord Charts, instead of a fixed
  company folder.
- The packaged app and the Claude connector include LICENSE and NOTICE; Settings, About opens them. NOTICE gives the
  KJV text's source and says it isn't public domain in the United Kingdom.
- CI runs the main self-test suite on every pull request.
- Release builds no longer carry the path of the folder they were built in.

### Security
- The new integrations are off in a new library, reach other computers only through Setup > Network, and can't be
  switched on by the Claude connector.
- The web remote keeps its password for the open tab only, not in the browser for good, and an address that gets the
  password wrong five times in a minute is refused for a minute.
- Churchfront Sync over UDP carries only playback position (song, section, transport). Cue and command messages,
  which act on the screens, need a TCP connection, since a UDP sender's address can be faked.
- Apps found on the network by Bonjour (Churchfront Sync playback apps, Churchfront Tracks show feeds) are judged by
  the address they reach, against Setup > Network, before anything they send is acted on or they get slide text.
  Apps on this Mac always pass, whether Bonjour finds them on loopback or the Mac's own network address.
- Changing Setup > Network closes open connections the new setting no longer allows (control ports, Sync and
  Churchfront Tracks).
- Network commands are refused when what they do would put another app's window or a camera on screen, however
  they're worded ("go to camera", a media bin item, a canvas command). Macros and text mappings set up here still can.
- Every connector tool that reads a file back to Claude (import, chord charts, audio timing, documents) asks first
  for a path outside the usual document folders.
- A macro or slide action Claude adds that sends RossTalk asks first, like HTTP, TCP, UDP and OSC. Every action type
  now says whether it sends off this Mac, so a new one can't be missed.
- The Churchfront Tracks address set by hand is the operator's setting; Claude can set it only with a yes.
- Sync, Churchfront Tracks and connector messages have a size limit, and Sync takes at most 32 connections.
- The web remote's password is kept in the keychain (moved from the app's preferences on first launch).
- Release builds ignore the Planning Center test settings (`CUESCREENS_PCO_BASE`, `CUESCREENS_PCO_TOKEN`), so
  Planning Center credentials only ever go to Planning Center.

## 0.1.0

- First public release.
