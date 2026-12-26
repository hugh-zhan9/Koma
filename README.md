# Koma

A native iOS 18+ film camera and non-destructive darkroom app built with Swift 6, SwiftUI, AVFoundation, Metal, and Core Image.

## Features

- **Warm Gallery / Darkroom Dual Theme**: Switch seamlessly between a warm paper-white gallery workspace (`galleryLight`) and a low-glare darkroom interface (`darkroom`), organized around three core tabs: **Shoot**, **Style**, and **Roll**.
- **8 Built-in Film Stocks + `.cube` 3D LUTs**:
  - `GR` **RICOH** (Classic Chrome · ISO 200)
  - `NN` **Aurea** (Nostalgic Neg. · ISO 160)
  - `CC` **Nino Neg** (Classic Chrome · ISO 400)
  - `P4` **Portra 400** (Color Negative · ISO 400)
  - `8T` **Cine 800T** (Tungsten · ISO 800, with halation)
  - `4H` **Pro 400H** (Color Negative · ISO 400)
  - `G2` **Gold 200** (Nostalgic Neg. · ISO 200)
  - `TX` **Tri-X 400** (Monochrome · ISO 400)
  - Create and customize film recipes (exposure, contrast, tone, grain, halation, vignette) and import custom `.cube` 3D LUTs.
- **Manual Controls & Viewfinder Assists**: Precision dial controls for **EV**, **ISO**, **Shutter Speed (SS)**, **White Balance (WB)**, and **Manual Focus (MF)**, paired with real-time **Focus Peaking**, **Highlight Zebra**, live histogram, and motion horizon level.
- **ProRAW / RAW / HEIF Capture**: Automatic per-lens capability detection supporting Apple ProRAW, Bayer RAW, and HEIF output.
- **iOS 18 Camera Control**: Native integration with iPhone's hardware Camera Control for switching film stocks and dialing capture parameters.
- **Non-Destructive Darkroom & EXIF Frames**: Re-grade captured photos non-destructively in the Roll darkroom and export with customizable EXIF frames (`Gallery Mat`, `EXIF Plate`, `Polaroid`, `Date Stamp`).

## Project Structure

```text
Koma/
├── project.yml                  # XcodeGen specification (source of truth for Koma.xcodeproj)
├── KomaApp/                     # iOS application target (SwiftUI, AVFoundation, Metal preview)
│   ├── App/                     # App entry point & observable AppState
│   ├── Camera/                  # CameraEngine, MetalPreviewView, MotionLevelMonitor, PhotoLibraryService
│   ├── Config/                  # Base.xcconfig & Local.xcconfig.example (Local.xcconfig is git-ignored)
│   ├── DesignSystem/            # Dual theme tokens, film canisters, dials, histogram
│   ├── Resources/               # Assets & Info.plist
│   └── Views/                   # Shoot, Style, Roll, Darkroom & Frame Studio views
└── Packages/
    └── KomaCore/                # Pure Swift 6 package (Core Image pipeline, LUT parser, EXIF/frames, stores)
```

## Requirements

- macOS with **Xcode 16.0+** (Swift 6.0)
- **iOS 18.0+** deployment target
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

## Setup & Local Signing (`Local.xcconfig` / SignPulse)

Personal signing details are kept out of git via `KomaApp/Config/Local.xcconfig` (included optionally by `Base.xcconfig`).

1. Copy the local config template and set your Bundle ID and Apple Development Team ID:
   ```bash
   cp KomaApp/Config/Local.xcconfig.example KomaApp/Config/Local.xcconfig
   ```
   Edit `KomaApp/Config/Local.xcconfig`:
   ```xcconfig
   KOMA_BUNDLE_ID = com.yourname.koma
   KOMA_DEVELOPMENT_TEAM = YOUR_TEAM_ID
   ```
2. Generate the Xcode project:
   ```bash
   xcodegen generate
   ```
3. Build & run on your iPhone in Xcode, or open the generated `Koma.xcodeproj` in [SignPulse](https://github.com/hugh-zhan9/SignPulse) for automatic 7-day Personal Team Wi-Fi re-signing.

## Build & Test

Run `KomaCore` unit tests:
```bash
swift test --package-path Packages/KomaCore
```

Generate the Xcode project and run an unsigned iOS build check:
```bash
xcodegen generate
xcodebuild -project Koma.xcodeproj -scheme Koma -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```
