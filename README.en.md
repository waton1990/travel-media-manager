# Travel Media Manager · 旅行素材管家

Copy the media from one trip into one folder, using trip dates and user-confirmed places and items. Sources remain unchanged.

[简体中文](README.md) · [User guide](docs/USER_GUIDE.md) · [Privacy](docs/PRIVACY.md)

## Current development status

**0.3.4 build 15 is a Mac App Store candidate requiring macOS 14 or later.** The iPhone path uses Apple's public USB media APIs. Build 14 adds a public-metadata origin hint (“captured here / needs review / excluded”) based on camera make, model and capture parameters. Build 15 adds resumable archiving, broader RAW/action-camera format support, and a bundled offline city index (coordinates are matched locally by default; network geocoding is opt-in). Small-sample complete Live Photo and still-only imports passed on one device setup with the build 13 code; the build 14 and build 15 changes have not yet been verified on a device. The final store-distribution package remains pending audit; no build has been uploaded, resubmitted or approved.

Build 12 was submitted on October 28, 2026 and rejected on November 16 because its temporary USB sandbox exception was not granted. Build 13 removes that path. Earlier device tests do not validate the replacement implementation.

The existing 0.3.1 build 10 Apple Silicon community preview uses the previous USB implementation and was Developer ID signed and notarized. Check [Releases](https://github.com/waton1990/travel-media-manager/releases) for actual downloads, checksums and version-specific instructions. The application interface is Simplified Chinese.

## Workflow and limits

- Enter a trip name, inclusive date range and, for iPhone import, the travel time zone. Select the source and destination through the system file picker.
- For iPhone, connect by USB, unlock and trust the Mac. Keep it unlocked and connected from scanning through selection and completed import. A disconnection or catalog change invalidates the plan and requires a new scan.
- Scanning checks dates in the accessible media catalog, including metadata outside the selected range. Large libraries may take time.
- The app suggests an origin from public camera metadata only (EXIF/QuickTime make, model, lens and exposure tags): assets matching the dominant camera model in the date range are marked “captured here”; photos without camera capture tags (typically saved, downloaded or screenshots) or from a clearly different device are “excluded”; insufficient evidence stays “needs review”. This is not Apple's official “Taken by Me” classification and never blocks manual selection. Saved originals can still look like camera captures, so review edge cases yourself.
- Expand place groups to review filenames, dates, types and origin hints. Pick items individually, use “Select captured here” for one click, or select a whole city. Excluded items are collapsed and remain selectable. Nothing is selected by default. The list has no thumbnails; check uncertain items on the phone before choosing them.
- GPS coordinates are first matched locally against the bundled worldwide offline city index (GeoNames cities500, about 238,000 places across 246 countries/territories). Offline misses remain under “Unknown location” unless the user enables the network fallback switch, which sends only the unmatched coordinate to Apple's geocoding service. Media content is never sent for geocoding. Offline labels are approximate (nearest place within 150 km; places above roughly 500 residents or administrative seats are included, smaller villages are absent).
- Live Photos are selected as whole assets. Complete mode saves the still and companion video; still-only mode omits the companion. Independent videos remain eligible. Unsupported or incomplete associations are reported.
- The app does not transcode exported files. The sampled exports matched an existing local original-format baseline byte for byte, and Apple Photos APIs loaded the complete Live Photo. This does not establish equivalence for every internal resource or device.
- Folder import supports photos, videos and audio with usable capture dates, including common camera RAW formats (CR2, CR3, NEF, ARW, RAF, RW2, ORF, PEF, DNG, X3F, etc.) and action-camera/video formats (MTS, M2TS, INSV, MXF, AVI, WebM, etc.). Recognised extensions do not guarantee every codec or metadata variant is readable. The app creates a new `start-date_trip-name` folder, preserves filenames and does not overwrite, rename, move or delete source files.
- Interrupted, failed or cancelled archives keep a hidden resume journal and partial files (`.travelarchive-*`) in the travel folder. Re-scan, select the same plan and choose “Continue Archive” to resume from verified bytes without re-copying completed files; “Discard Resume” removes unfinished temp files. Resume only continues the same archive plan; no general append, automatic deduplication or rename is provided. No automatic iCloud download or reconstruction of albums/edit history is provided.

## Building and testing

Use macOS 14 or later and Xcode or Command Line Tools with Swift Testing:

```sh
bash scripts/build-app.sh
bash scripts/test.sh
bash scripts/test-app-model.sh
bash scripts/test-place-resolution.sh
```

The application is produced at `outputs/旅行素材管家.app`, ad-hoc signed by default. The current app uses Apple system frameworks only; see [dependencies and licensing](docs/DEPENDENCIES.md). Offline tests do not replace untested real-device scenarios.

On November 17, 2026, a small sample passed on macOS 27.2.1 and iOS 27.0.1: date filtering, individual selection under Unknown Location, one Live Photo and one standalone video. Complete mode produced three files; still-only mode produced two. Both outputs matched the existing local baseline by direct byte comparison and SHA-256. Apple `PHLivePhoto` fully loaded the pair, and AVFoundation reported the videos playable. This was not a full-frame decode or complete human playback test. Real GPS-to-city results, extreme date boundaries, disconnection, catalog changes and interrupted copying remain outside this sample. See the [build and acceptance notes](docs/APP_STORE_BUILD.md).

See the [App Store build notes](docs/APP_STORE_BUILD.md), [installation guide](docs/INSTALL.md), and [release procedure](docs/RELEASING.md). No App Store, Windows or iOS release is currently available.

## Feedback and license

Report reproducible issues through [GitHub Issues](https://github.com/waton1990/travel-media-manager/issues), without private media, precise coordinates, device identifiers or unredacted logs. Read [CONTRIBUTING.md](CONTRIBUTING.md) before contributing.

Original project work is licensed under **GPL-3.0-or-later**; see [LICENSE](LICENSE). Third-party material retains its own notices and terms. The software is provided without warranty.
