# Format Camera — iOS MVP (Professional camera controls v0.2.0)

An original, portrait-oriented SwiftUI video camera with native Liquid Glass, SF Symbols, system typography and semantic colors. No account, networking, or third-party dependencies.

## Run on your iPhone

1. Unzip this archive on a Mac.
2. Open `FormatCamera.xcodeproj` in Xcode with the iOS 27 SDK (iOS 26 SDK or later required for Liquid Glass).
3. Select the FormatCamera target → Signing & Capabilities → select your Apple Account team. If Xcode requests a unique bundle identifier, change it from `design.prxdy.formatcamera`.
4. Connect and unlock the iPhone, trust the Mac if requested, and select the iPhone as the run destination.
5. Enable Developer Mode if prompted by iOS and press Run (⌘R).
6. Grant Camera and Microphone permissions; Photos permission is requested only when saving.

No IPA or provisioning profile is included. Device signing and deployment must be completed in Xcode on a Mac.

## Features and exact expected outputs

| Source mode | 3:4 | 1:1 | 9:16 |
|---|---|---|---|
| 4K at 24 / 30 / 60 fps | 2160 × 2880 | 2160 × 2160 | 2160 × 3840 |
| 1080p at 30 / 60 fps | 1080 × 1440 | 1080 × 1080 | 1080 × 1920 |

This MVP records standard native 16:9 formats with portrait orientation metadata, then automatically crops and exports the recording. The viewfinder uses the same centered framing. No upscaling is performed. This is not 4:3 Open Gate; a wider sensor capture, Dolby Vision HDR, and 16:9 landscape UI are future work. Cropped exports are re-encoded and cannot guarantee identical visual quality to the Apple Camera app. The actual supported mode choices depend on the active camera and AVFoundation device formats. Cropping can take time, especially at 4K/60.

Use the resolution menu, choose one of the supported frame rates, select the aspect ratio, and record. Preview opens automatically after a recording. Save explicitly to Photos or share. The most recent local recording is retained; save to Photos before making a new recording to preserve older clips. If export fails, preview offers the source instead of silently discarding it.

## Device acceptance checklist (not executed on hardware)

- Run the project on iPhone 16. Confirm camera/microphone permission and denied-permission UX.
- For each available resolution/FPS combination, record 10 seconds in 3:4 and 1:1; verify actual dimensions and nominal fps in Photos or a media inspector.
- Check 9:16 original output, audio and lip sync; check portrait orientation and front camera mirroring.
- Compare preview framing with exported edges, including stabilization on/off and each zoom.
- Record 60-second 4K/60 clips and check dropped frames, heat, audio and export latency.
- Confirm save to Photos, Share Sheet, preview playback, delete, app relaunch and the unsaved-recording replacement confirmation.
- Test low storage, permission denial, interruption/backgrounding and different accessibility settings.

## Validation performed here

Source and project structure reviewed, metadata and archive structure checked, and crop-dimension math tested independently. This environment has no Apple SDK or Xcode; no Swift compilation, simulator run, installation, camera performance, or device QA has been performed. Treat as the first implementation and compile/test it on your Mac before distribution.

## Preview fix (0.1.1)

The native preview attaches after the capture session starts, uses an explicitly framed UIKit sublayer, and keeps Liquid Glass controls outside the viewfinder. If the screen remains black, open Camera Settings and enable Compatibility preview. This optional separate camera-frame feed is a lower-resolution display only; validate that the selected recording modes still work while it is active. A black preview can have other hardware/OS causes, and neither preview path has been tested on the actual device here.

## Settings update (0.1.2)

The settings sheet opens at the large detent and has independent Resolution and Frame Rate sections with native checkmarks. The resolution selector preserves the current frame rate when available; otherwise it chooses 30 fps or the next closest supported rate. 24 fps at 1080p is shown and selectable only if the camera format supports it. Neither the camera preview issue nor the 0.1.2 changes have been confirmed on device.

## Edge-to-edge viewfinder (0.1.3)

The 9:16 camera feed fills the entire iPhone display by default with controls overlaid at the top and bottom. The taller iPhone display means the preview is center-cropped horizontally compared to the complete saved 9:16 frame. Disable Full-screen 9:16 preview in Settings to show the full captured frame. 3:4 and 1:1 are centered rectangular viewfinders, with no card margins or rounded clipping. Header menus set resolution and FPS independently. The previous black preview issue is not verified resolved; test on the physical iPhone without iPhone Mirroring.

## Layout polish (0.1.4)

3:4, 1:1, and fitted 9:16 viewfinders start directly below the measured top toolbar and reserve the measured bottom toolbar before sizing, preserving aspect ratio without control overlap. Full-screen 9:16 remains a true edge-to-edge preview with intentional control overlays. Output dimensions are shown in Settings rather than occupying an extra row of the main screen. Capture resolution and FPS selection are unchanged. The previous user screenshot demonstrated a live preview; this new layout still requires device verification.

## Gesture controls (0.1.5)

Pinch the live view with two fingers to zoom continuously from the active camera minimum to a maximum of 6× (or lower where the device limits it). The current intermediate zoom appears next to the lens shortcuts. Digital zoom can reduce image detail. Tap the scene to focus and meter exposure; a native exposure slider appears by the focus marker. Drag the slider or swipe up/down on the preview while the focus marker is visible. The exposure control stays visible for four seconds after adjustment. Limits are determined by the active camera. The 1:1 preview is centered in the free area between the measured toolbars; 3:4 remains top-aligned and 9:16 remains full-screen. Device gesture and exposure testing is required.

## Build fix (0.1.6)

Added the required override keyword to UIView.gestureRecognizerShouldBegin. Removed the deprecated UIRequiresFullScreen Info.plist key. Existing AVFoundation deprecation warnings are not compiler errors and are intentionally unchanged. The earlier gesture implementation is otherwise preserved. Build must be verified with Xcode on the Mac.


## Professional tools (0.2.0)

Tap Pro on the camera screen for independent native Exposure, Focus, Color and Tools sections. Tap the scene only to autofocus (no tap exposure adjustment and no exposure gesture); the focus reticle now uses animated corner brackets with a central point. Continuous pinch zoom remains.

- Exposure: auto, manual or locked mode where supported; dedicated EV compensation; ISO and shutter duration controls; equivalent shutter angle and a 180-degree setting. The exposure duration is bounded by the selected frame interval.
- Focus: autofocus, locked focus, manual near/far lens position where supported.
- White balance: auto, lock, manual Kelvin/tint and lighting presets. Gains are clamped to hardware limits.
- Tools: torch intensity, grid, motion-based horizon, recording audio level indicators, mute audio, stabilization, and 25/50 FPS where supported.
- Monitoring: turn on Preview analysis feed in Pro > Tools, then choose histogram, waveform, zebra, false color or focus peaking. These are downsampled SDR preview aids, not calibrated cinema/IRE scopes or embedded video effects. Peaking is a simple strong-edge approximation. The compatibility feed can reduce preview performance and may not be available in every camera mode. Disable it if necessary.

Still pending: HDR/Dolby Vision and Log-preserving crop/export, Open Gate, ProRes/RAW, fractional FPS, timecode, external capture storage, multicam/live monitoring integration, pre-record audio meters and advanced calibration. Hardware-dependent controls are only offered when reported as supported. This release implements an original native control panel, not a reproduction of Final Cut Camera's proprietary UI. All changes need a Mac Xcode build and real-device verification; only source structure and independent numerical tests ran here.

## Native polish (0.2.1)

- Compact EV, AF and white-balance shortcuts open the appropriate professional control. Automatic values are labelled AF/AWB rather than showing stale manual values. Record, Viewfinder and Audio settings use native grouped controls. Resolutions and frame rates remain separate. Zoom has a precision slider and optional native ramp shortcuts in its own tab; the main viewfinder retains continuous pinch and direct preset zoom.
- Focus reticle and aspect changes respect Reduce Motion. The record control uses a restrained spring, and changing aspect ratio provides native selection feedback. Framed ratios reserve the measured toolbar sizes; 9:16 keeps the edge-to-edge preference. The screen stays awake during recording.
- Native preview is kept while a scope is active; the optional preview-sized data output is attached only when monitoring or compatibility mode needs it. Monitoring computes compact results at up to 8 updates per second (3 when thermally constrained); the fallback software preview is capped at 20 (10 when thermally constrained). Late preview frames are discarded. Monitoring updates invalidate only the scope overlay, not the entire camera screen. Recording still uses the native movie output. Scopes are selected before recording and processing remains device-dependent.
- Export validation checks capture dimensions, nominal frame rate, codec, audio presence and duration; mismatches retain the original clip with an explanation. 9:16 can bypass re-encoding when the native recording already matches. A free-storage guard prevents starting below 500 MB where capacity is available, and a native 250 MB free-space floor is requested. This is not a guarantee of enough space for long clips or cropped export.

**Verification required on iPhone:** compile in Xcode, test short clips for each supported resolution/FPS/ratio, compare framing and metadata in Photos, test focus-only tap and rapid pinch, test scope on/off and record with each scope, test 4K60 sustained recording with and without monitoring, and test interruptions, storage, heat, save and share. The software preview is intentionally slower than the native viewfinder. Native HDR, Log, ProRes, true open-gate capture, live multicam and all Final Cut Camera features are not implemented. Matching Apple's proprietary UI or camera-processing quality, zero bugs, and zero dropped frames cannot be guaranteed. The static checks here do not substitute for an Apple SDK build or physical-device measurements.

## 0.2.2 — White balance startup crash fix
Removes live RGB-to-temperature/tint conversion from startup, format changes, and white-balance mode selection. A real device reported an uncaught AVFoundation exception at that conversion. Auto leaves native white balance running; Locked freezes current white balance without converting it. Manual applies an explicit temperature/tint setting only if the active device supports custom white-balance gains; finite positive RGB gains are validated and clamped before applying them. Manual starts at 5600 K/0 tint on fresh camera configuration, not a measured automatic value. The header labels locked mode WB Lock rather than inventing a reading. Static regression checks pass; rebuild on Xcode and verify launch, back/front switch, resolution changes, and all available white balance modes on the physical iPhone.

## 0.2.3 — Diagnostic launch / Safe Start
The complete black screen reported with Xcode still Running has no confirmed root cause. This diagnostic build displays a plain native startup view before constructing the capture session, movie output, preview data output, or CI context. It deliberately does not auto-start recording hardware. Tap Safe Start to start the physical rear wide-angle camera at 1080p/30; other recording resolutions remain selectable where supported, but the ultra-wide shortcut may be unavailable in this mode. Normal Start requests the usual rear virtual camera at 4K/30 (or an available alternative). Startup stages are shown in the UI and logged to Xcode. If initialization fails before the session is ready, another attempt cleans partial capture inputs and outputs before attaching new ones. A failed session start reports an error. If a launch stage appears stuck, report that stage and the full console; if even the launch view is absent, the issue may precede camera initialization. No real-device test or Swift compilation was possible here.

## 0.2.4 — App icon
Replaced the AppIcon asset with the approved graphite and titanium lens artwork, formatted as a full-bleed 1024 × 1024 opaque RGB PNG. The diagnostic Safe Start behavior is unchanged; this is a visual-only update, not a fix for the reported black screen.

## 0.2.5 — Full-width viewfinder and dimmed surroundings
All framed aspect ratios now use the full device width rather than shrinking to fit between controls. The camera surface extends behind the toolbars. A single native preview layer maintains the full portrait 9:16 source geometry centered on the selected 3:4, 1:1 or fitted 9:16 recording rectangle. Two noninteractive native ultra-thin dark blur panels shade only the outside region with an 80% charcoal tint (about 20% of underlying blurred light contribution). Where the source does not extend to the edge of the display, a charcoal background is shown. Effective transparency depends on the native blur material and accessibility settings. Full-screen 9:16 retains the previous aspect-fill behavior. Both pro and settings controls use matching 44-point circles. Tap-to-focus is restricted to the recording frame and converts coordinates into the offset native preview layer. On compact displays the full-width crop can intentionally extend slightly behind the controls, rather than introducing side margins or distorting the recording ratio. No changes to the exported video, capture resolution, frame rate, or app icon. Source and geometry checks passed; actual preview blur/rendering, hit testing and device layout still require Xcode and iPhone verification.

## 0.2.6 — 20% tint, compact toolbar, smooth zoom
The outside overlay now uses a black tint with alpha **0.20** (not 0.80), over native ultra-thin material. The material itself still influences appearance; beyond the actual sensor preview, the backdrop is charcoal. Zoom and aspect controls share one compact row, reducing vertical chrome, and 3:4/1:1 framing prioritizes a six-point gap below the header. Full-width ratios remain exact; on a short display or fitted 9:16 some control overlap is unavoidable without shrinking the frame. The three preset labels 0.5×, 1× and 2× always appear in the same position. The primary All Lenses startup uses the rear virtual camera (when available); Safe Start is explicitly main-lens only, so 0.5× cannot be selected there. Unsupported zooms are visibly disabled; they are not simulated. Preset taps use a native zoom ramp, the selection capsule animates, and actual zoom is read at 30 Hz during ramps. Old requests cannot overwrite a newer selection. Pinching continues to set continuous zoom based on the current hardware factor. Optical switching behavior and achievable ramp speed depend on the camera and recording mode. The full app and icon are retained. Source and geometry checks only; real device verification required.

## 0.2.7 — In-frame zoom and extended surroundings
Three fixed lens shortcuts live inside the lower viewfinder, with an individual circular highlight in Format Camera's cool cyan accent. The ratio switch is a distinct animated glass control with proportional framing glyphs, below the capture window; exact 3:4, 1:1 and 9:16 ratios remain unchanged. A plain black alpha-0.20 overlay replaces the more opaque native material. The native 9:16 source stays sharp and accurately positioned under the capture window. Beyond the source's actual edges a lightweight 480px backdrop uses the existing video-data output at up to 10Hz (3Hz when thermally constrained); this fills the empty area but is a reframed representation of the same camera image, not additional sensor coverage. A seam or lower refresh rate may be visible outside the source. Extended surroundings can be disabled in Viewfinder settings. It is optional and defaults off in Safe Start; normal startup attempts to attach it, then retries without it if the session fails to start. It is not part of the saved video and is not processed in full-screen 9:16. App icon and native zoom ramps are retained. Static checks and geometry calculations passed; camera session performance and actual visuals still need physical iPhone verification.

## 0.2.8 — Native edge fades and unified accent
Replaces the optional extended surroundings stream from 0.2.7 with two static gradient layers. In 3:4 and 1:1, only genuine pixels from the centered native video source are visible beyond the crop: at the frame boundary the tint is 20% black and it gradually reaches fully opaque black at the native source boundary (or the display edge). Anything beyond the source is pure black. No stretched, duplicated or low-resolution fill is generated. Full-screen 9:16 is unchanged, and the recording crop and encoder are unchanged. The optional analysis video output is now attached only by compatibility preview or monitoring; it is no longer enabled by normal startup. The existing soft cyan is the single interface accent (zoom, aspect ratio, focus marker, level, meters and settings). Red is retained for recording and warnings; false-color exposure analysis retains its meaning-specific palette. Source and geometry checks are not an Xcode build or physical-device test.

## 0.2.9 — Yellow accent
Replaces soft cyan with warm yellow (#FFD84D) across existing interaction accents and focus peaking. Recording red, diagnostic false-color palette, native gradients, capture and export logic remain unchanged.

## 0.3.0 — Faster launch
The app automatically opens the rear All Lenses camera once when the scene first becomes active. Already-authorized launches bypass asynchronous permission requests; first-time access still asks normally. Recovery buttons remain available if startup fails. Supported recording modes are selected in a single pass, preserving the previous SDR, non-binned and maximum-frame-rate preference, and the exact chosen format is reused in the initial transaction. Session input, movie output and format setup are grouped into one configuration transaction. Capture starts off the main thread, and a permission callback returning while backgrounded is deferred until the app becomes active. Normal startup still prefers 4K/30; Safe Start still uses 1080p/30 with the main lens. The yellow design, crop gradients, supported recording settings and export pipeline are unchanged. Xcode logs show elapsed milliseconds per configuration stage (excluding permission prompts) to help diagnose device-specific delays. Host tests cover source wiring and synthetic format-selection equivalence only; actual launch duration needs an iPhone measurement.
