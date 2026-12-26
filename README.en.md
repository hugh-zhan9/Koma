<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="Koma App Icon" />
</p>

<h1 align="center">Koma</h1>

<p align="center">
  Native iOS 18+ film-emulation camera and non-destructive darkroom
</p>

<p align="center">
  <a href="README.md">简体中文</a> · <strong>English</strong>
</p>

<p align="center">
  <sub>iOS 18+ · Swift 6 · AVFoundation &amp; Metal · ProRAW / .cube 3D LUT</sub>
</p>

---

**Koma** is built with Swift 6, SwiftUI, AVFoundation, Metal, and Core Image, bringing tactile manual camera controls, analog film color pipelines, and a restrained gallery-grade darkroom together into a single native workflow.

## Features

- **Warm Gallery / Darkroom Dual Theme**: Switch seamlessly between a warm paper-white workspace (`galleryLight`) and a low-glare darkroom (`darkroom`), structured around a floating pill bar for **Shoot**, **Style**, and **Roll**.
- **8 Built-in Film Stocks + `.cube` 3D LUTs**: Covering Classic Chrome, Nostalgic Neg., Color Negative, Tungsten (with halation), and Monochrome stocks; create and fine-tune custom recipes (exposure, contrast, saturation, white balance shifts, highlights/shadows, fade, grain, halation, vignette) and import third-party `.cube` 3D LUTs.
- **Manual Controls & Viewfinder Assists**: Precision dials for **EV**, **ISO**, **Shutter Speed (SS)**, **White Balance (WB)**, and **Manual Focus (MF)**, paired with real-time **Focus Peaking**, **Highlight Zebra**, live histogram, and a motion horizon level.
- **Adaptive Orientation & iOS 18 Camera Control**: Powered by `AVCaptureDevice.RotationCoordinator` to calibrate front and rear hardware sensor angles across portrait and landscape for live preview, capture, and tap-to-focus coordinates; native iPhone hardware **Camera Control** support for switching film stocks and adjusting parameters.
- **ProRAW / RAW / HEIF Capture**: Automatic per-lens capability detection supporting Apple ProRAW, Bayer RAW, and HEIF output.
- **Non-Destructive Darkroom, EXIF-Preserving Export & Print-Grade Frame Studio**: Re-grade photos non-destructively in the Roll darkroom and export HEIC / JPEG files with full EXIF metadata preserved (camera model, lens, exposure settings, timestamp), plus customizable frames including **Gallery Mat**, **EXIF Plate**, **Polaroid**, and **Date Stamp**.

### Built-in Film Stocks

| Code | Film Stock | Base Character | ISO |
| :---: | :--- | :--- | :---: |
| `GR` | **RICOH** | Classic Chrome | 200 |
| `NN` | **Aurea** | Nostalgic Neg. | 160 |
| `CC` | **Nino Neg** | Classic Chrome | 400 |
| `P4` | **Portra 400** | Color Negative | 400 |
| `8T` | **Cine 800T** | Tungsten (with halation) | 800 |
| `4H` | **Pro 400H** | Color Negative | 400 |
| `G2` | **Gold 200** | Nostalgic Neg. | 200 |
| `TX` | **Tri-X 400** | Monochrome | 400 |

## Project Structure

```text
Koma/
├── project.yml                  # XcodeGen specification (source of truth for Koma.xcodeproj)
├── docs/                        # README visual assets
├── KomaApp/                     # iOS application target (SwiftUI, AVFoundation, Metal preview)
│   ├── App/                     # App entry point & observable AppState
│   ├── Camera/                  # CameraEngine, MetalPreviewView, MotionLevelMonitor, PhotoLibraryService
│   ├── Config/                  # Base.xcconfig & Local.xcconfig.example (Local.xcconfig is git-ignored)
│   ├── DesignSystem/            # Dual theme tokens, film canisters, precision dials, histogram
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

Personal signing details are kept out of git via `KomaApp/Config/Local.xcconfig` (optionally included by `Base.xcconfig`).

1. Copy the local config template and fill in your Bundle ID and Apple Development Team ID:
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
3. Build & run on your iPhone in Xcode, or add the generated `Koma.xcodeproj` to [SignPulse](https://github.com/hugh-zhan9/SignPulse) for automatic 7-day Personal Team Wi-Fi re-signing.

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
