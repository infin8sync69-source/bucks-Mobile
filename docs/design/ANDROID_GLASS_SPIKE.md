# Android glass blur spike (Phase 1)

Question (handoff section 2): can Haze blur the osmdroid map, which is a classic `View` inside Compose `AndroidView`, on a low-end phone?

## Result: not measured on a device

There is no JDK, Android SDK, emulator or phone on the build machine, so nothing here was run. What follows is what the code and the
library docs say, and what is still open.

| Item | Status |
|---|---|
| Haze can capture the map at all | **Expected yes, not verified.** osmdroid's `MapView` draws tiles with `Canvas` (no `SurfaceView` or `TextureView`). Compose draws an `AndroidView`'s view into its own canvas, so a `hazeSource` on the map's box records it. Haze's docs do not mention `AndroidView` either way. |
| Blur cost on a low-end phone while panning | **Not measured.** Haze's docs say API 31 recaptures often and that the cost "has not been measured"; they advise profiling on the slowest supported device. |
| Haze version | `dev.chrisbanes.haze:haze:1.2.2` (first version with `hazeSource` / `hazeEffect`, before Haze moved to Compose 1.8+). The app is on Compose BOM 2024.09.03 and Kotlin 2.1.0. Compile compatibility is checked only by CI. |

## What the app does (ui/components/Glass.kt)

- Real blur only when all hold: API 31+, `ActivityManager.isLowRamDevice()` is false, Battery Saver is off (followed live), and the screen
  passes its map as the blur source. Everything else, always on API 26-30, gets the spec's solid fallback: the surface colour at 92% with a
  1 px top highlight.
- At most two blurred surfaces per screen. Home blurs the search capsule and the sheet; the tab bar and map buttons use the fallback.
- **Ships with blur OFF** (`BLUR_OVER_MAP = false` in `Glass.kt`): every phone gets the solid fallback until the device test below passes.

## To finish the spike (owner, on a phone)

1. Install the CI debug APK on the slowest phone you support that has Android 12+ and is not a low-RAM ("Go") device.
2. Open Home, pan and zoom the map for 30 s with the sheet open. Developer options > Profile HWUI rendering > On screen as bars.
0. Build with `BLUR_OVER_MAP = true` (it ships false).
3. Pass: bars mostly under the green line and no visible lag: keep it true. Fail: leave it false (solid glass everywhere).
