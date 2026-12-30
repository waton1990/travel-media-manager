# Travel Media Manager · 旅行素材管家

Copy the media from one trip into one folder, using trip dates and user-confirmed places and items. Sources remain unchanged.

[简体中文](README.md) · [User guide](docs/USER_GUIDE.md) · [Privacy](docs/PRIVACY.md)

## Current development status

**0.3.4 build 20 is a Mac App Store candidate requiring macOS 14 or later.** Build 20 introduces a redesigned three-column macOS interface (steps sidebar, cover-image city cards with a dedicated city-detail page and right-hand Quick Look inspector, modal import progress and completion summary, and a local recent-imports list) and a new dark-green app icon. The iPhone path uses Apple's public USB media APIs. Build 14 adds a public-metadata origin hint (“captured here / needs review / excluded”) based on camera make, model and capture parameters. Build 15 adds resumable archiving, broader RAW/action-camera format support, and a bundled offline city index (coordinates are matched locally by default; network geocoding is opt-in). Builds 16–19 narrow iPhone scanning to metadata near the trip dates via catalog-date prefiltering, stabilise the device session, add direct city-card selection and automatic numeric suffixes for duplicate names, infer a city from capture time for assets without GPS, show a thumbnail grid and large preview from the device's public thumbnail API, list non-standard Live Photo associations as independent files, warn about other camera volumes that were not selected, and show throughput and time remaining while copying. Scanning, origin hints, city grouping, thumbnails and city selection were checked on a device with builds 16/18; full imports with builds 14–20 code, resume, RAW metadata and offline city matching have not yet been verified on a device. On December 27, 2026, 318 offline checks and the public-source check passed, and a build 19 sandbox candidate and store distribution `.pkg` were generated and verified locally in a temporary directory (not uploaded). On December 30, 2026, build 20 passed all 318 offline checks, public-source checks and sandboxed launch verification, and its store distribution `.pkg` was signed and locally verified in `outputs/store-distribution/0.3.4-build20/` (not uploaded). Full on-device import with build 20 has not been completed; no build has been uploaded, resubmitted or approved.

Build 12 was submitted on October 28, 2026 and rejected on November 16 because its temporary USB sandbox exception was not granted. Build 13 removes that path. Earlier device tests do not validate the replacement implementation.

The existing 0.3.1 build 10 Apple Silicon community preview uses the previous USB implementation and was Developer ID signed and notarized. Check [Releases](https://github.com/waton1990/travel-media-manager/releases) for actual downloads, checksums and version-specific instructions. The application interface is Simplified Chinese.

## Workflow and limits

- Enter a trip name, inclusive date range and, for iPhone import, the travel time zone. Select the source and destination through the system file picker.
- For iPhone, connect by USB, unlock and trust the Mac. Keep it unlocked and connected from scanning through selection and completed import. A disconnection or catalog change invalidates the plan and requires a new scan.
- Scanning prefilters the public catalog by date (with a ±7 day margin for time zones) and reads capture metadata only around the trip window. Large libraries still take time, and physical disconnection or removal of a file in the current selection invalidates the plan.
- The app suggests an origin from public camera metadata only (EXIF/QuickTime make, model, lens and exposure tags): assets matching the dominant camera model in the date range are marked “captured here”; photos without camera capture tags (typically saved, downloaded or screenshots) or from a clearly different device are “excluded”; insufficient evidence stays “needs review”. This is not Apple's official “Taken by Me” classification and never blocks manual selection. Saved originals can still look like camera captures, so review edge cases yourself.
- City cards select the whole city directly from the checkbox, and selecting a city only picks its “captured here” assets; “Select whole city” also includes excluded and needs-review items. “Select captured here”, “Select whole city”, “Clear selection” and a city-name filter are available, and “Unknown location” supports group selection too. Expand a group to review thumbnails: the public device thumbnail API provides embedded preview images only (originals are never downloaded, at most two concurrent requests, paused while scanning or importing). A magnifier opens a larger preview with filename, date, origin reason and GPS availability. Items with non-standard associations (for example edited copies or one-to-many relations) are listed as ordinary independent files and can be selected freely. Nothing is selected by default.
- Assets without coordinates or without an offline city match are first assigned to a nearby city by capture time on device: a same-city neighbour within 36 hours claims the asset; otherwise the nearer side within 12 hours is used; the asset stays under “Unknown location” beyond that window. Inferred assets keep their original empty coordinate and carry a “Time-inferred” badge that can be reviewed or deselected.
- GPS coordinates are first matched locally against the bundled worldwide offline city index (GeoNames cities500, about 238,000 places across 246 countries/territories). Only assets still unresolved may use the network fallback switch, which sends the unmatched coordinate alone to Apple's geocoding service. Media content is never sent for geocoding. Offline labels are approximate (nearest place within 150 km; places above roughly 500 residents or administrative seats are included, smaller villages are absent).
- Live Photos are selected as whole assets. Complete mode saves the still and companion video; still-only mode omits the companion. Independent videos remain eligible. Associations that are not a reliable Live Photo pair are handled as independent files rather than blocking the selection.
- Duplicate filenames across cities or dates no longer block import: they are saved with sequential `-2`, `-3` suffixes (a Live Photo still and its companion keep the same stem).
- The app does not transcode exported files. The sampled exports matched an existing local original-format baseline byte for byte, and Apple Photos APIs loaded the complete Live Photo. This does not establish equivalence for every internal resource or device.
- Folder import supports photos, videos and audio with usable capture dates, including common camera RAW formats (CR2, CR3, NEF, ARW, RAF, RW2, ORF, PEF, DNG, X3F, etc.) and action-camera/video formats (MTS, M2TS, INSV, MXF, AVI, WebM, etc.). Before scanning, the source card shows the file count, total size and ignored LRF count/size (LRF are DJI low-resolution proxy videos, not LUT files). If other mounted volumes under `/Volumes` contain `DCIM` or `DJI` folders (for example action-camera built-in storage and SD card), the app warns that they are not selected and offers to switch. The app creates a new `start-date_trip-name` folder, preserves filenames and does not overwrite, rename, move or delete source files.
- While copying, the progress card shows copied/total GB, current MB/s and estimated time remaining. Interrupted, failed or cancelled archives keep a hidden resume journal and partial files (`.travelarchive-*`) in the travel folder. Re-scan, select the same plan and choose “Continue Archive” to resume from verified bytes without re-copying completed files; “Discard Resume” removes unfinished temp files. Resume only continues the same archive plan; no general append, automatic deduplication or rename is provided. No automatic iCloud download or reconstruction of albums/edit history is provided.

## Building and testing

Use macOS 14 or later and Xcode or Command Line Tools with Swift Testing:

```sh
bash scripts/build-app.sh
bash scripts/test.sh
bash scripts/test-app-model.sh
bash scripts/test-place-resolution.sh
```

The application is produced at `outputs/旅行素材管家.app`, ad-hoc signed by default. The current app uses Apple system frameworks only; see [dependencies and licensing](docs/DEPENDENCIES.md). Offline tests do not replace untested real-device scenarios.

On December 27, 2026, 318 offline checks passed (162 core, 90 AppModel, 29 place resolution, 37 store packaging) and `scripts/check-public-release.py --tracked` passed on 89 public source files (documents and screenshots still need manual review). Builds 16/18 were checked on a device for scanning, origin hints, city grouping, thumbnails and city selection (a chosen date range scanned in roughly 1.6–3 seconds and returned several hundred items; after selecting, no blocking issues remained, though the import button was not clicked in that round).

On November 17, 2026, a small sample passed on macOS 27.2.1 and iOS 27.0.1 with build 13 code: date filtering, individual selection under Unknown Location, one Live Photo and one standalone video. Complete mode produced three files; still-only mode produced two. Both outputs matched the existing local baseline by direct byte comparison and SHA-256. Apple `PHLivePhoto` fully loaded the pair, and AVFoundation reported the videos playable. This was not a full-frame decode or complete human playback test. Full imports with builds 14–20 code, real disconnection, interrupted copying/resume, RAW metadata and actual GPS-to-city results remain unverified on-device. See the [build and acceptance notes](docs/APP_STORE_BUILD.md).

See the [App Store build notes](docs/APP_STORE_BUILD.md), [installation guide](docs/INSTALL.md), and [release procedure](docs/RELEASING.md). No App Store, Windows or iOS release is currently available.

## Feedback and license

Report reproducible issues through [GitHub Issues](https://github.com/waton1990/travel-media-manager/issues), without private media, precise coordinates, device identifiers or unredacted logs. Read [CONTRIBUTING.md](CONTRIBUTING.md) before contributing.

Original project work is licensed under **GPL-3.0-or-later**; see [LICENSE](LICENSE). Third-party material retains its own notices and terms. The software is provided without warranty.
