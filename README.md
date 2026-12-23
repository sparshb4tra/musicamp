# Musicamp

Winamp skins for the Apple Music app on macOS. Musicamp draws Winamp's main window, equalizer and
playlist from any classic `.wsz` skin and uses them to control Music. The visualizer, equalizer and
balance work on Music's actual audio. Every skin in the [Winamp Skin Museum](https://skins.webamp.org)
is in the Skins menu, and ⌘R picks a random one. Free and MIT licensed.

![Musicamp with three skins: Winamp 2.91, Neon Orange and Paper-Amp](docs/img/skins.png)

Skins shown: [Winamp 2.91](https://skins.webamp.org/skin/5e4f10275dcb1fb211d4a8b4f1bda236/base-2.91.wsz),
[Neon Orange](https://skins.webamp.org/skin/92cdf2fc7ad098fa8dcb96a1518e32b8/NeoN_Orange_v1.wsz) and
[Paper-Amp](https://skins.webamp.org/skin/0050f442e1438c491cb450f9fae047e4/Paper-Amp.wsz).

Site: [sparshb4tra.github.io/musicamp](https://sparshb4tra.github.io/musicamp/)

## Install

One command:

```sh
curl -fsSL https://sparshb4tra.github.io/musicamp/install.sh | bash
```

It downloads the latest release, installs it to `/Applications` (or `~/Applications` if you can't
write there) and opens it. curl doesn't mark the download as quarantined and the script clears the
flag anyway, so macOS doesn't ask you to approve the app. Read [docs/install.sh](docs/install.sh)
first if you want to see what it runs. Run the same command to update; it quits Musicamp if it's
open. Needs macOS 14.4 or later, on Apple silicon or Intel.

Prefer the disk image? Download `Musicamp.dmg` from the
[latest release](https://github.com/sparshb4tra/musicamp/releases/latest) and drag Musicamp to
Applications. The build isn't notarized (no paid developer account), so macOS blocks it at first:

1. Open Musicamp. macOS says it can't verify the app. Close that message.
2. Open System Settings → Privacy & Security and scroll down to Security. Click **Open Anyway** next
   to the message about Musicamp. The button only shows for about an hour after step 1.
3. Enter your login password, then confirm when macOS asks again.

You repeat this for each new version you download this way. The install command skips it.

Or build it yourself (needs Xcode 26 or later, or its Command Line Tools):

```sh
git clone https://github.com/sparshb4tra/musicamp
cd musicamp
./scripts/build-app.sh
open build/Musicamp.app
```

The first build downloads Winamp's base skin from the Skin Museum and checks its MD5.

## Permissions

macOS asks twice, once Music is open and playing:

| Permission | What it's for | If you say no | Change it later in System Settings |
|---|---|---|---|
| Control Music (Automation) | Buttons, sliders, track info, playlists | The marquee says so; click it to open the setting | Privacy & Security → Automation |
| System audio recording | Visualizer, equalizer, balance | Music plays as normal without them, and the marquee says so | Privacy & Security → Screen & System Audio Recording (macOS 15 and later) |

Musicamp taps only Music's audio. It processes it live and never saves it or sends it anywhere.

## Use

- **Skins:** right-click the player → Skins.
  - **Random Skin** (⌘R) picks from the whole museum, more than 100,000 skins. The next one is
    downloaded ahead, so it switches at once.
  - **All Skins** lists every skin in the museum by name, A to Z. **Skin Museum Top 100** shows the
    first 100 in the museum's own order, with previews.
  - **Browse Skins…** (⌘B) is a gallery of the museum you can search. Click a skin to use it, or
    right-click to keep a copy in My Skins.
  - **Next / Previous Skin** (⌘] / ⌘[) go through My Skins and the top 100, then the rest of the museum.
  - **Open Skin File…** (⌘O), or drop a `.wsz` onto any window.
  - Skins the museum flags as NSFW stay out of Random, All Skins, Next / Previous and the gallery until
    you tick NSFW in the gallery. Skins you've saved to My Skins always show.
- **Size:** right-click → Size (1× to 3×), or ⌘= and ⌘-. It starts at 2× when that fits the screen.
- **Pin in Place** (⌘P): the player stays above other windows, on every desktop and over full-screen
  apps, and can't be moved or hidden. **Always on Top** (⌘T) floats but stays movable.
- **Window shade:** double-click a title bar, or use its shade button, to roll a window up. ⌘W does it
  for the main window.
- **Eject**, or **LIST** in the playlist: pick a playlist to play.
- **Playlist:** double-click a song to play it. ADD puts the playing song in one of your playlists, REM
  removes the selected songs (both only on playlists you made), SEL selects, and MISC has Favorite Song,
  Show Song in Music, Copy Song Name and Scroll to Playing Song.
- **Keys:** Z X C V B (previous, play, pause, stop, next), space plays or pauses, ←/→ seek 5 seconds and
  ↑/↓ change the volume. In the playlist, ↑/↓ move the selection, Return plays and Delete removes the
  selected songs. ⌘G shows or hides the equalizer, ⌘E the playlist.

Skins you add live in `~/Library/Application Support/Musicamp/Skins`. Museum downloads go to
`~/Library/Application Support/Musicamp/Museum`, which keeps the 100 used most recently.

Musicamp only goes online to reach the Skin Museum (api.webamp.org and r2.webampskins.org), to list,
preview and download skins. It has no analytics and doesn't check for updates.

## How it works

- **Music:** Apple Events, the same interface AppleScript uses, for playback, track info, playlists and
  volume. Music is part of macOS and has no plug-in system, so Musicamp runs as its own app next to it.
- **Drawing:** skins are parsed straight from the `.wsz` (a zip of bitmaps) and drawn pixel for pixel,
  shaped by the skin's `region.txt`. A skin that leaves out a bitmap gets the base skin's version, which
  is what Winamp did.
- **Audio:** a Core Audio process tap reads Music's output. The spectrum analyzer is an FFT of it, and
  the oscilloscope draws the waveform.
- **Equalizer:** on macOS 26, scripts can't read or change Music's own equalizer. The calls fail or
  return nothing. So Musicamp runs the tap's audio through the preamp, ten peaking filters at Winamp's
  frequencies (60 Hz to 16 kHz, ±12 dB), the balance and a soft clipper, and plays the result on your
  output device. Music's own output is muted only while the equalizer is on or the balance is off center.
- **Skins:** the gallery, its search and Random Skin use the Skin Museum's public GraphQL API. All Skins
  and Next / Previous use a list of every skin in the museum that ships with the app.

## Limitations

- **Apple Music streams** that aren't in your library: Music doesn't expose its queue to scripts, so the
  playlist shows only the playing song and the bitrate is blank.
- **Smart and Apple Music playlists** play, but ADD and REM can't change them.
- **Music's own equalizer:** if it's on too, the two add up. Musicamp points this out the first time you
  turn its equalizer on after launch.
- **All Skins** is the museum as of the release you have. Skins added since show up in Random Skin and
  the gallery.
- **AirPlay** output hasn't been tested with the equalizer.
- **Tested on** macOS 26 on Apple silicon. Musicamp is built for macOS 14.4 and later and for Intel Macs, but
  those haven't been tried on real hardware yet; the Intel build was checked under Rosetta.

## Uninstall

Quit Musicamp and move it from Applications to the Trash. Then delete its files and settings:

```sh
rm -rf ~/Library/Application\ Support/Musicamp ~/Library/Caches/me.sp4rsh.Musicamp ~/Library/HTTPStorages/me.sp4rsh.Musicamp
defaults delete me.sp4rsh.Musicamp
tccutil reset All me.sp4rsh.Musicamp
```

The first folder holds My Skins, so copy out any you want to keep. The last line clears the Music and
audio permissions.

## Signing

Releases are signed ad hoc, not with a Developer ID, and aren't notarized. That's why the disk image
needs Open Anyway. macOS ties that approval and the Music and audio permissions to the exact build, so
it asks again after every update.

`scripts/build-app.sh` signs with your Apple Development or Developer ID identity if you have one, so local
rebuilds keep the permissions. `MUSICAMP_SIGN_IDENTITY` picks another identity (`-` for ad hoc). `scripts/release.sh`
builds the universal, ad hoc signed `build/Musicamp.dmg`.

## Development

- `build/Musicamp.app/Contents/MacOS/Musicamp --render skin.wsz outdir` renders the three windows with
  demo data, normal and rolled up, plus a stack laid out like the Skin Museum's screenshots. It uses
  scratch settings and never talks to Music.
- `swift scripts/update-skin-list.swift` fetches the museum's full list into `Resources/museum-skins.tsv`
  for All Skins. It takes a few minutes.
- Logs: `log stream --predicate 'subsystem == "me.sp4rsh.Musicamp"'`

## Credits

- [Spotamp](https://spotamp.app) by Niv Herzberg puts Winamp skins on the Spotify desktop app and gave
  Musicamp the idea. Spotamp restyles Spotify's own interface, which is built from web pages. Music is
  part of macOS and sits on the read-only system volume, so it can't be changed that way. Musicamp is a
  separate app written from scratch. It isn't a fork and contains no Spotamp code.
- The [Winamp Skin Museum](https://skins.webamp.org) by Jordan Eldredge holds the skins and runs the API
  Musicamp uses.
- [Webamp](https://github.com/captbaritone/webamp) (MIT), also by Jordan Eldredge, is the reference for
  the skin sprite layout.
- The base skin is Nullsoft's Winamp 2.91 skin. Release builds include it, and Musicamp's license
  doesn't cover it. Other skins are their artists' work.

Details and Webamp's license are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md), which also ships
inside the app. Musicamp isn't affiliated with Apple, Winamp, Spotify, Spotamp, Webamp or the Winamp
Skin Museum.

## License

[MIT](LICENSE). It covers Musicamp's code, not the skins.
