# Changelog

All notable changes to Churchfront Screens are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## Unreleased

### Added
- Playlist templates: right-click a playlist, Template, Save as template. A sheet asks what the template keeps (a
  header brings what is under it) and which header imported songs go under; the playlist itself stays as it is. New
  playlists start from the default template, dated for the next service time; "New playlist from template" picks
  another, or an empty one. Settings, General, Playlist templates chooses the default. A playlist named "Template"
  counts as one. Claude's `create_playlist` starts from the default template (or `template`, or `"none"`) and puts
  its items under the template's songs header; `update_playlist` can mark templates and choose that header
  (`songs_under`); `get_show` lists them.
- Claude finds the church's usual service in its recent and coming Planning Center plans (`planning_center`
  `find_template`), shows it, and asks what to import and whether to keep it as a template (`save_template`). Until
  there is a default template, an import that doesn't say what to bring imports nothing and asks first. `items`
  imports the songs and only the other items the operator picked.
- Songs go under the header the church uses for them, whatever it is called, not only "Worship".

### Changed
- Imported songs keep the plan's order: one sung after the message goes under Message when the playlist has that
  line, and a prayer or reading between two songs comes with them.
- Planning Center imports only the plan's songs by default, under the header the default template keeps for
  them, with the rest of the service from the template. A song that can't be made shows as a placeholder. Settings, General,
  Planning Center, "Import only the songs" brings back the whole plan; the assistant's import takes `songs_only` and
  `template`.
- Importing a Planning Center plan again updates its playlist in place (same playlist, same folder) while nobody has
  changed it. Once someone has, that playlist and its songs' flows stay as they are and the import makes a new one
  beside it, "(2)". The assistant's import takes `update` to put the plan's songs in the changed one instead.
- A Planning Center song finds its slides by the closest title: its own version ("Song (Live)") before another, and with
  or without accents, so a different spelling no longer makes a second copy. A song without a CCLI number no longer
  gets "<null>" as its number.
- A Planning Center plan already held can be imported too. A plan id that isn't found is refused; it used to import the
  next plan instead.
- A new service from a Churchfront Director setlist starts from the default template when one is chosen, before a
  playlist named "Template" or last week's service. Its songs go under the template's songs header.

### Fixed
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
