# Rekordo for iOS

The native SwiftUI app for [Rekordo](https://rekordo.de), a local-first record collection.

It replaces the React Native iOS app as an update to the same App Store entry, and opens the
same on-device database, photos and session.

Requires iOS 26.1.

## Building

Open `Rekordo.xcodeproj` in Xcode. To sign for a device, create `Config/Local.xcconfig`
(not checked in) with your `DEVELOPMENT_TEAM`.

| Script | Does |
| --- | --- |
| `scripts/check.sh` | Builds for the simulator and prints only errors |
| `scripts/check.sh test` | Runs the tests |
| `scripts/check-strings.py` | Finds missing translations, and unused ones with `--unused` |
| `scripts/legal.sh` | Copies the legal texts from the `rekordo-shared` checkout next to this one |

Debug builds take `-apiBase <url>` to use another backend and `-scan <barcode>` to stand in for the camera.

## Staying an update

These must not change, or people lose their collection or their session: the bundle identifier,
the database files in `Documents/SQLite`, the photos in `Documents/photos`, the keychain entry and
the `musiccollector` URL scheme. Database changes only ever add.
