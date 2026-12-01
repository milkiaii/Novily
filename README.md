# Novily

A lightweight iOS app for downloading web light novels and reading them offline, without ads or popups.

- Paste a novel link (or any chapter link) and Novily finds the cover, title, description and chapter list.
- Download single chapters, the next 10/50 unread, or everything.
- Reader with font size, line spacing, font choice, light / sepia / dark / black themes and automatic right-to-left layout for Arabic.
- Works with many sites through a generic extractor. Per-site overrides live in `Novily/Scraping/SiteRules.swift`.

## Install (SideStore)

1. Open the latest **Build IPA** run in the Actions tab and download the `Novily-ipa` artifact.
2. Unzip it and open `Novily.ipa` with SideStore.

The IPA is unsigned; SideStore signs it when you install.

## Build

CI uses [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`project.yml`) and `xcodebuild` on a macOS runner.
Locally: `brew install xcodegen && xcodegen generate && open Novily.xcodeproj`.
