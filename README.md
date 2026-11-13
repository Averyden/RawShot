<div align="center">

<img src="RawShot/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="128" alt="RawShot app icon: a horizon split between a smooth processed sky and a grainy raw sky, with an aperture blade mark">

# RawShot

![iOS 27.2+](https://img.shields.io/badge/iOS-27.2%2B-007AFF?logo=apple&logoColor=white)
![Swift 5](https://img.shields.io/badge/Swift-5-F05138?logo=swift&logoColor=white)
![requires physical device](https://img.shields.io/badge/requires-physical_device-111111)

</div>

A minimal iOS camera app that captures **single-exposure Bayer RAW** and develops it with its own small CoreImage pipeline — deliberately bypassing Apple's computational photography (frame fusion, Smart HDR, Deep Fusion).

The goal is an honest photo: one exposure straight from the sensor, a light-handed develop, visible grain instead of watercolor noise reduction.

## How it works

1. **Capture** — `CameraController` configures an `AVCaptureSession` with the back wide camera and a photo output locked to a Bayer RAW pixel format. The DNG comes back untouched from the sensor.
2. **Develop** — `RawDeveloper` runs the DNG through `CIRAWFilter` with a neutral render, then applies a targeted look: mild contrast/saturation, a gentle filmic S-curve, a warm white-balance bias, and monochromatic grain.
3. **Save** — `PhotoLibrary` writes the result to the photo library as one asset: the developed JPEG as the primary resource (what Photos displays) and the original DNG as the alternate resource that raw-aware editors can pick up.

### RAW capture rules

Bayer RAW only works under specific conditions, all enforced in `CameraController`:

- Zoom factor stays at `1.0`
- Photo quality prioritization is `.speed` (heavier settings re-enable Apple's processing chain)
- No flash, Live Photos, depth data, or segmentation extras
- Falls back to any available RAW format if the sensor reports no Bayer format

## Requirements

- iOS 27.2+
- A physical device with a camera (the simulator has no camera and no RAW support)
- Xcode with the iOS SDK

## Building

Open `RawShot.xcodeproj` in Xcode, select your device, and run. The app requests camera access on launch and photo-library add access on first save.

## Project layout

| Path | Purpose |
| --- | --- |
| `RawShot/RawShotApp.swift` | App entry point |
| `RawShot/CameraScreen.swift` | Viewfinder UI, shutter button, thumbnail, error banner, permission prompt |
| `RawShot/CameraController.swift` | Capture session setup, RAW photo settings, delegate plumbing |
| `RawShot/RawDeveloper.swift` | DNG → JPEG develop pipeline and the look parameters |
| `RawShot/DevelopedPhoto.swift` | Result type: DNG data, JPEG data, preview image |
| `RawShot/PhotoLibrary.swift` | PhotoKit save (JPEG + DNG pair) |
| `DevTools/` | macOS-only development helpers, see below |

## DevTools

Utilities for working on the pipeline without a device:

- **`DevTools/run_devtest.sh <input.dng>`** — builds and runs an offline develop harness on macOS. Feeds a sample DNG through the exact same `RawDeveloper` the app uses and writes a developed JPEG plus preview PNG to a temp directory. Use this to tune the look against real captures.
- **`DevTools/icon.swift`** — generates the 1024×1024 app icon.

## Tuning the look

All image styling lives in `RawDeveloper.Look`:

```swift
var contrast: Float = 1.10
var saturation: Float = 1.08
var filmicS: Float = 0.12      // S-curve strength
var warmthKelvin: Float = 150  // warm bias added to sensor neutral
var grain: Float = 0.22
var exposureBias: Float = 0.0  // stops, applied in linear space
```

Edit these, then iterate quickly with `DevTools/run_devtest.sh` against a sample DNG before rebuilding the app.
