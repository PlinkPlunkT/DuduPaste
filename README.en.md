# DuduPaste

A clipboard history tool for macOS. Press ⇧⌘V and a shelf slides up from the bottom of the screen. Named after the author's cat, Dudu. [中文说明](README.md)

![Shelf](docs/screenshot.png)

> The interface is currently in Simplified Chinese only.

- Keeps text, links, images, files and colors. Copying the same thing again moves it to the front instead of adding a duplicate
- Files are stored as paths by default. Optionally keep a copy of each file, up to a total size you set; the least recently used copies are removed first. A file larger than the limit is not copied, and you are told so
- Filter by type, and by file extension when viewing files
- Clear the whole history from the top-right corner; pinboards are kept
- Pinboards for things you use often; they never expire
- Configurable history size and age
- Type to search, Space to preview, Return to paste, ⌘1–9 to paste directly
- Liquid Glass on macOS 26 and later, standard blur on older versions
- Works offline. Content marked confidential by password managers is not recorded. The local database is **not encrypted**

**Install (macOS 13+):** download the zip from [Releases](https://github.com/PlinkPlunkT/DuduPaste/releases) and move `DuduPaste.app` to Applications. The app is not notarized, so the first launch is blocked: go to System Settings → Privacy & Security and click Open Anyway. To paste automatically, grant Accessibility permission when prompted on your first paste. Both steps are needed again after each update.

**Build:** with the Xcode command line tools (macOS 26 SDK) installed, run `./build.sh`.

[MIT](LICENSE). Not affiliated with Paste or any other commercial clipboard manager.
