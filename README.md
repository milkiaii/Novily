<p align="center">
  <img src="docs/icon.png" width="128" alt="Novily icon">
</p>

<h1 align="center">Novily</h1>

<p align="center">
  Download web light novels and read them offline on iPhone, with no ads or popups.
</p>

## Features

- **Add from a link:** paste a novel's page or any chapter. Novily finds the cover, title, description and full chapter list.
- **Download:** single chapters, the next 10 or 50 unread, or everything. Chapters download in parallel and fetch ahead while you read.
- **Kindle-style reader:**
  - Fonts: Publisher Default, New York, Georgia, Palatino, Charter, Iowan Old Style, plus Arabic fonts (Geeza Pro, Damascus, Al Nile).
  - Page colours: White, Cream, Green and Black, with an option to follow the system theme.
  - Layout: adjustable text size, margins and line spacing. Right-to-left text is detected automatically.
  - Chapter slider and previous/next controls.
- **Continue reading:** Home shows the book you were last reading and jumps back to your chapter.
- **Library:** cover grid with search, filters (All, Downloaded, Unread) and sorting.
- **Search:** find books from Home, and find chapters inside a book by number or name.
- **Custom covers:** pick a cover from your Photo Library or Files, or go back to the site's cover.
- **Design:** black, gray and white, with Liquid Glass on iOS 26 and later and a frosted fallback on older versions.
- **Many sites:** a generic extractor, with per-site overrides in `Novily/Scraping/SiteRules.swift`. Ad text and anti-scraping watermarks are stripped from chapters.

## Install (SideStore)

1. Open the latest **Build IPA** run in the Actions tab and download the `Novily-ipa` artifact.
2. Unzip it and open `Novily.ipa` with SideStore.

The IPA is unsigned; SideStore signs it when you install.

## Build

CI uses [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`project.yml`) and `xcodebuild` on a macOS runner, with the newest Xcode available so Liquid Glass is compiled in.

Locally: `brew install xcodegen && xcodegen generate && open Novily.xcodeproj`.

## Notes

- The app icon lives in `Novily/Assets.xcassets/AppIcon.appiconset/`. A white alternative is kept in `IconAlt/`.
- Only download content you are allowed to read offline.
