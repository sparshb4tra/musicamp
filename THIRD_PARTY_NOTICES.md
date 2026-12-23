# Third-party notices

Musicamp's own code is MIT licensed (see [LICENSE](LICENSE)). This file covers what comes from elsewhere. Both files
ship inside Musicamp.app, in `Contents/Resources`.

## Webamp

The sprite rectangles in `Sources/Musicamp/Skin/Sprites.swift` and the window layouts follow Webamp's skin
sprite map ([`packages/webamp/js/skinSprites.ts`](https://github.com/captbaritone/webamp/blob/master/packages/webamp/js/skinSprites.ts))
and stylesheets. No Webamp code is included.

```
The MIT License (MIT)

Copyright (c) 2015 Jordan Eldredge

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Winamp 2.91 base skin

`base-2.91.wsz` is Nullsoft's default skin from Winamp 2.91. Nullsoft made it. It isn't Musicamp's work, and
Musicamp's MIT license doesn't cover it. Musicamp uses it as its default skin and to fill in any bitmap another
skin leaves out, as Winamp did.

It isn't in this repository. `scripts/build-app.sh` downloads it from the Winamp Skin Museum and checks its MD5
(`5e4f10275dcb1fb211d4a8b4f1bda236`). Release builds include it unchanged inside Musicamp.app. If you hold the
rights and want it removed, open an issue.

## Winamp Skin Museum

Skin search, screenshots and downloads come from the public API of the
[Winamp Skin Museum](https://skins.webamp.org), run by Jordan Eldredge. Skins are their artists' work.
Musicamp downloads a skin when you pick it, plus one in advance for Random Skin, and caches the museum's
screenshots for the Skins menu. The app ships no skins except the base skin.

`Resources/museum-skins.tsv`, the list behind All Skins, holds each skin's MD5, file name, NSFW flag and place
in the museum's order, as the API returns them. `scripts/update-skin-list.swift` makes it.

## Trademarks

Apple, Apple Music, AirPlay, Mac and macOS are trademarks of Apple Inc. Winamp and Nullsoft are trademarks of
their owners. Spotify is a trademark of Spotify AB. Musicamp isn't affiliated with or endorsed by any of them, or
by Spotamp, Webamp or the Winamp Skin Museum.
