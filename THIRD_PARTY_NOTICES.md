# Third-party notices

Musicamp's own code is MIT licensed (see [LICENSE](LICENSE)). This file covers what comes from elsewhere.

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

`base-2.91.wsz`, Nullsoft's default skin for Winamp 2.91, is Musicamp's default skin and fills in any bitmap
another skin leaves out, as Winamp does. It isn't in this repository: `scripts/build-app.sh` downloads it from
the Winamp Skin Museum, checks its MD5 and bundles it in the app.

## Winamp Skin Museum

Skin search, screenshots and downloads come from the public API of the
[Winamp Skin Museum](https://skins.webamp.org), run by Jordan Eldredge. Each skin belongs to its artist.
Musicamp downloads a skin when you pick it and ships none of them apart from the base skin.

## Trademarks

Apple Music is a trademark of Apple Inc. Winamp is a trademark of its owner. Spotify is a trademark of
Spotify AB. Musicamp isn't affiliated with or endorsed by any of them, or by Spotamp.
