# Musicamp

Winamp skins for the Apple Music app on macOS. Musicamp draws Winamp's main window, equalizer and
playlist from any classic `.wsz` skin and drives Music with them. The visualiser, equalizer and
balance work on Music's real audio. Every skin in the [Winamp Skin Museum](https://skins.webamp.org)
is one click away, and ⌘R picks a random one. Free and MIT licensed.

![Musicamp with three skins: Winamp 2.91, Neon Orange and Paper-Amp](docs/img/skins.png)

Site: [sparshb4tra.github.io/musicamp](https://sparshb4tra.github.io/musicamp/)

## Install

One command:

```sh
curl -fsSL https://raw.githubusercontent.com/sparshb4tra/musicamp/main/install.sh | bash
```

It downloads the latest release, installs it to `/Applications` (or `~/Applications` if you can't
write there) and opens it. Needs macOS 14.4 or later, on Apple silicon or Intel.

Prefer the disk image? Download `Musicamp.dmg` from the
[latest release](https://github.com/sparshb4tra/musicamp/releases/latest) and drag Musicamp to
Applications. The build isn't notarized (no paid developer account), so the first time you open it
macOS says it can't verify the app. Close that message, open System Settings → Privacy & Security,
scroll to "Musicamp was blocked", click **Open Anyway** and confirm. You only do this once.

Or build it yourself (needs Xcode or its command line tools):

```sh
git clone https://github.com/sparshb4tra/musicamp
cd musicamp
./scripts/build-app.sh
open build/Musicamp.app
```

The first build downloads Winamp's base skin from the Skin Museum and checks its MD5.

## Permissions

macOS asks twice:

| Permission | What it's for | If you say no |
|---|---|---|
| Control Music (Automation) | Buttons, sliders, track info, playlists | The marquee says so; click it to open the setting |
| System audio recording | Visualiser, equalizer, balance | Music plays as normal, without them |

Musicamp listens only to Music's audio, and records and saves nothing.

## Use

- **Skins:** right-click the player → Skins.
  - **Random Skin** (⌘R) switches to any of the museum's 105,852 skins. The next one is downloaded ahead,
    so it switches at once.
  - **Browse All Skins…** (⌘B) searches and scrolls the whole museum. Click a skin to use it; right-click
    to add it to My Skins.
  - The menu lists My Skins, recently used skins and the museum's top 100, with previews.
  - **Next / Previous Skin** (⌘] / ⌘[), **Open Skin File…** (⌘O), or drop a `.wsz` onto any window.
  - NSFW-flagged skins (1,733 of them) stay out of Random and the browser until you tick NSFW in the browser.
- **Size:** right-click → Size (1× to 3×), or ⌘= and ⌘−. It starts at 2× when that fits the screen.
- **Pin in Place** (⌘P): the player stays above other windows, on every desktop and over full-screen
  apps, and can't be moved or hidden. **Always on Top** (⌘T) floats but stays movable.
- **Window shade:** double-click a title bar, or use its shade button, to roll a window up. ⌘W does it
  for the main window.
- **Eject**, or **LIST** in the playlist: pick a playlist to play.
- **Playlist:** double-click a song to play it. ADD puts the playing song in one of your playlists, REM
  removes the selected songs (both only on playlists you made), SEL selects, MISC has Favorite, Show in
  Music and Copy Song Name.
- **Keys:** Z X C V B (previous, play, pause, stop, next), space plays or pauses, ←/→ seek, ↑/↓ volume.

Skins you add live in `~/Library/Application Support/Musicamp/Skins`. Museum downloads go to
`~/Library/Application Support/Musicamp/Museum`, which keeps the 100 used most recently.

## How it works

- **Music:** Apple Events, the same interface AppleScript uses, for playback, track info, playlists and
  volume. Music has no plug-in or web layer to skin, so Musicamp is its own app next to it.
- **Drawing:** skins are parsed straight from the `.wsz` (a zip of bitmaps) and drawn pixel for pixel,
  shaped by the skin's `region.txt`. Bitmaps a skin leaves out come from the base skin, as in Winamp.
- **Audio:** a Core Audio process tap reads Music's output. The visualiser is an FFT of it.
- **Equalizer:** on macOS 26, scripts can't read or change Music's own equalizer: the calls fail or return
  nothing. So the tap's audio goes through ten peaking filters at Winamp's frequencies (60 Hz to 16 kHz,
  ±12 dB), then the preamp, balance and a limiter, and plays on your output device. Music's direct
  output is muted only while the equalizer is on or the balance is off centre.
- **Skins:** the Skin Museum's public GraphQL API for browsing, search and random picks.

## Limitations

- **Apple Music streams** that aren't in your library: Music doesn't expose its queue to scripts, so the
  playlist shows only the playing song and the bitrate is blank.
- **Smart and Apple Music playlists** play, but ADD and REM can't change them.
- **Music's own equalizer:** if it's on too, the two add up. Musicamp says so once.
- **AirPlay** output hasn't been tested with the equalizer.

## Signing

Releases are signed ad hoc, not with a Developer ID, and aren't notarized; hence the Open Anyway step.
macOS ties the Music and audio permissions to the exact build, so it asks again after an update.

`scripts/build-app.sh` signs with your Apple Development or Developer ID identity if you have one, so local
rebuilds keep the permissions. `MUSICAMP_SIGN_IDENTITY` picks another identity (`-` for ad hoc). `scripts/release.sh`
builds the universal, ad hoc signed `build/Musicamp.dmg`.

## Development

- `build/Musicamp.app/Contents/MacOS/Musicamp --render skin.wsz outdir` renders the three windows with
  demo data, normal and rolled up, plus a stack laid out like the Skin Museum's screenshots. It uses
  scratch settings and never talks to Music.
- Logs: `log stream --predicate 'subsystem == "me.sp4rsh.Musicamp"'`

## Credits

- [Spotamp](https://spotamp.app) puts Winamp skins on the Spotify desktop app and gave Musicamp the
  idea. Spotamp works by patching Spotify's web interface, which Music doesn't have, so Musicamp is a
  separate app written from scratch. It isn't a fork and contains no Spotamp code.
- The [Winamp Skin Museum](https://skins.webamp.org) by Jordan Eldredge holds the skins and runs the API
  Musicamp uses.
- [Webamp](https://github.com/captbaritone/webamp) (MIT), also by Jordan Eldredge, is the reference for
  the skin sprite layout.
- The base skin is Nullsoft's Winamp 2.91 skin. Every other skin belongs to its artist.

Details and licence texts are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Musicamp isn't
affiliated with Apple, Winamp, Spotify or Spotamp.

## License

[MIT](LICENSE). The licence covers Musicamp's code, not the skins.
