#!/usr/bin/env python3
"""Host-side geometry and package checks; not a Swift or device test."""
from pathlib import Path
import json, re, xml.etree.ElementTree as ET
from fractions import Fraction
root = Path(__file__).resolve().parents[1]
source = root / "FormatCamera"
project = (root / "FormatCamera.xcodeproj/project.pbxproj").read_text()
assert "IPHONEOS_DEPLOYMENT_TARGET = 26.0" in project
for file in source.glob("*.swift"):
    assert f"path = {file.name};" in project, file
for asset in source.rglob("Contents.json"):
    json.loads(asset.read_text())
ET.parse(root / "FormatCamera.xcodeproj/xcshareddata/xcschemes/FormatCamera.xcscheme")
for short, long in [(2160, 3840), (1080, 1920)]:
    for ratio, expected_h in [(Fraction(3, 4), short * 4 // 3), (Fraction(1), short), (Fraction(9, 16), long)]:
        width = min(Fraction(short), long * ratio)
        height = width / ratio
        actual = (int(width // 2) * 2, int(height // 2) * 2)
        assert actual == (short, expected_h)
        assert actual[0] <= short and actual[1] <= long
        assert Fraction(*actual) == ratio
print("PASS: project source references, asset JSON, scheme XML, and six crop geometries.")
# Full-width framing, exact centered crop and valid outside masks.
# Geometry uses safe-area toolbars, but the native surface extends to display edges.
for w,h,top,bottom in [(393,759,59,34),(390,745,47,34),(430,849,59,34),(375,640,44,34),(375,647,20,0)]:
    full=h+top+bottom
    header,footer=94,126
    free_center=(header+h-footer)/2+top
    for ratio in [Fraction(3,4),Fraction(1),Fraction(9,16)]:
        width=w
        height=w/ratio
        ideal=free_center if ratio==Fraction(9,16) else max(free_center,top+header+6+height/2)
        center=min(max(height/2,ideal),max(height/2,full-height/2))
        crop_top=center-height/2
        crop_bottom=center+height/2
        assert width == w and width/height == ratio
        assert crop_top >= -1e-8 and crop_bottom <= full+1e-8
        native_height=Fraction(w)*16/9
        source_top=center-native_height/2
        source_bottom=center+native_height/2
        assert source_top <= crop_top+1e-8 and source_bottom >= crop_bottom-1e-8
        # Exactly the symmetric center crop used by VideoExporter.
        assert abs((crop_top-source_top)-(source_bottom-crop_bottom)) < 1e-8
        # On displays with room for the full-width frame and both toolbars,
        # verify the real 6-point clearance on each side.
        if ratio != Fraction(9,16) and h >= header+footer+height+12:
            assert crop_top >= top+header+6-1e-8
            assert crop_bottom <= top+h-footer-6+1e-8
        footer_top=full-bottom-footer
        zoom_y=max(crop_top+28,min(crop_bottom-32,footer_top-30))
        assert zoom_y-22 >= crop_top-1e-8 and zoom_y+22 <= crop_bottom+1e-8
        if footer_top-crop_top >= 58:
            assert zoom_y+22 <= footer_top+1e-8
        # Gradients span only native pixels outside the crop, not the
        # blank regions beyond the source. All remaining pixels are black.
        top_start=min(full,max(0,source_top))
        top_end=min(full,max(0,crop_top))
        bottom_start=min(full,max(0,crop_bottom))
        bottom_end=min(full,max(0,source_bottom))
        assert top_start <= top_end <= bottom_start <= bottom_end
        assert abs((top_end-top_start)+(bottom_end-bottom_start)+height+top_start+full-bottom_end-full)<1e-8
        if ratio == Fraction(9,16):
            assert abs(top_end-top_start)<1e-8 and abs(bottom_end-bottom_start)<1e-8
        top_mask=max(0,crop_top)
        bottom_mask=max(0,full-crop_bottom)
        assert abs(top_mask+height+bottom_mask-full) < 1e-8
print("PASS: fifteen full-width crop geometries, source centering, and outside masks.")
# Verify zoom and exposure clamp calculations independently.
for lower,upper,start,scale,expected in [(0.5,6,1,1.35,1.35),(0.5,6,1,0.1,0.5),(1,6,2,8,6)]:
    assert max(lower,min(upper,start*scale)) == expected
for lo,hi,value,expected in [(-3,3,5,3),(-3,3,-4,-3),(-3,3,0.5,0.5)]:
    assert max(lo,min(hi,value)) == expected
print("PASS: zoom bounds and exposure bounds.")
# Source-wiring checks and independent shutter / scope bounds.
model=(source/"CameraModel.swift").read_text()
screen=(source/"CameraScreen.swift").read_text()
settings=(source/"RecordingSettings.swift").read_text()
focus=model.split("func focus(at point: CGPoint)")[1].split("func toggleRecording")[0]
assert "focusPointOfInterest" in focus and "exposurePointOfInterest" not in focus
assert "onExposure" not in screen and "FocusReticle" in screen
assert "setExposureModeCustom" in model and "setWhiteBalanceModeLocked" in model
assert "setFocusModeLocked" in model and "setTorchModeOn" in model
for fps in [24,25,30,50,60]:
    shutter=0.5/fps
    assert shutter <= 1/fps and abs(shutter*fps*360-180)<1e-8
for y in [0,0.1,0.5,0.95,1]:
    assert 0 <= min(47,max(0,int(y*48))) <= 47
    assert 0 <= min(47,max(0,int((1-y)*48))) <= 47
assert all(x in settings for x in ["Exposure", "Focus", "Color", "Tools", "Video scope / overlay"])
print("PASS: focus-only source, pro control wiring, shutter and scope bounds.")

assert "let telemetry = PreviewTelemetry()" in model
assert "@ObservedObject var telemetry: PreviewTelemetry" in screen
assert "camera.monitorOverlay" not in screen
assert "camera.histogram" not in screen
assert "compatibility || monitor != .off" in model
assert "alwaysDiscardsLateVideoFrames = true" in model
assert "thermal == .serious" in model
assert "accessibilityReduceMotion" in screen and "UIAccessibility.isReduceMotionEnabled" in screen
assert all(x in settings for x in ["Record", "Viewfinder", "Audio", "Zoom"])
exporter=(source/"VideoExporter.swift").read_text()
for check in ["sourceFPS", "matchesCodec", "resultHasAudio", "resultDuration", "validated = true"]:
    assert check in exporter
assert "minFreeDiskSpaceLimit" in model
print("PASS: isolated scope UI, conditional analysis, thermal policy, reduced-motion wiring, export and storage guards (source checks).")

# Regression for device startup crash (AVCaptureDevice white balance).
assert "temperatureAndTintValues(for:" not in model
assert "device.deviceWhiteBalanceGains)" not in model
assert "isLockingWhiteBalanceWithCustomDeviceGainsSupported" in model
assert "gains.redGain.isFinite" in model and "largest.isFinite" in model
assert "p.whiteBalanceManualAvailable" in settings
assert '"WB Lock"' in screen
print("PASS: white-balance startup conversion removed; manual support and input guards present.")

# Launch path regression: defer hardware until active foreground startup.
assert "private(set) lazy var session = AVCaptureSession()" in model
assert "private lazy var movie = AVCaptureMovieFileOutput()" in model
assert "private lazy var ciContext = CIContext" in model
assert "if camera.ready {" in screen and "startupPanel" in screen
assert ".task { camera.start() }" not in screen
assert "camera.start(safe: true)" in screen and "camera.start(safe: false)" in screen
assert "safe ? .hd : .uhd" in model and "safe && !available.contains(preferred)" in model
assert "guard session.isRunning else" in model
assert "startupStage" in model and "startupStatus" in screen
assert ".onChange(of: scene, initial: true)" in screen
assert "if !attemptedAutomaticStart" in screen
assert "attemptedAutomaticStart = true" in screen
assert "if !camera.working && camera.startupFailed" in screen
assert "videoStatus == .authorized && audioStatus != .notDetermined" in model
assert "if videoStatus == .notDetermined" in model and "if audioStatus == .notDetermined" in model
assert "guard foregroundRequested else" in model and "pendingStartup = (audioAllowed, safe)" in model
assert "self.foregroundRequested = false" in model and "self.foregroundRequested = true" in model
assert "Camera configuration complete" in model
launch=model.split("private func configure(audioAllowed:")[1].split("private func preferredMode")[0]
assert launch.count("bestFormats(device)") == 1
assert launch.index("session.beginConfiguration()") < launch.index("try configureFormat(selected, format: format, device: device)") < launch.rindex("session.commitConfiguration()") < launch.rindex("session.startRunning()")
print("PASS: automatic foreground startup, cached-permission fast path, safe fallback, one transaction and lifecycle guards (source checks).")

# Native preview with dimmed outside regions; no extra capture session or exported filter.
for token in ["captureRect: crop", "let sourceHeight = bounds.width * 16 / 9", "topShade.frame",
              "bottomShade.frame", "topGradient.frame = topShade.bounds",
              "UIColor.black.withAlphaComponent(0.20)", "preview.convert(point, from: layer)"]:
    assert token in screen, token
assert screen.count("AVCaptureVideoPreviewLayer()") == 1
assert "min(geometry.size.width, availableHeight" not in screen
print("PASS: single native preview, 20% crop-edge tint, black gradients and converted tap coordinates (source checks).")

assert "ForEach([CGFloat(0.5), CGFloat(1), CGFloat(2)]" in screen
assert "camera.selectZoom(zoom, smooth: true)" in screen
assert "matchedGeometryEffect" in screen
assert "zoomTarget" in model and "pollZoomRamp" in model
assert "device.cancelVideoZoomRamp()" in model
assert "self.zoomRequestID == requestID" in model
assert "Start Camera · All Lenses" in screen
assert "Safe Start · Main Lens Only" in screen
print("PASS: fixed zoom shortcuts, native ramp and stale-request guards, compact control layout (source checks).")

assert "zoomY = max(crop.minY + 28" in screen
assert "Circle().fill(Color.black.opacity(0.52))" in screen
assert "ratioSelection" in screen and 'id: "activeRatio"' in screen
assert "let needsOutput = compatibility || monitor != .off" in model
assert "guard wantsFrame || wantsAnalysis else" in model
for token in ["backdropView", "backdropFrames", "surroundBackdrop", "wantsBackdrop", "Extended surroundings"]:
    assert token not in screen+model+settings, token
assert "topGradient.colors = [far, middle, near]" in screen
assert "bottomGradient.colors = [near, middle, far]" in screen
assert "let far = UIColor.black.cgColor" in screen
assert "max(0, sourceRect.minY)" in screen and "max(0, sourceRect.maxY)" in screen
assert "topShade.isHidden = fillsScreen" in screen
assert "bottomShade.isHidden = fillsScreen" in screen
app=(source/"FormatCameraApp.swift").read_text()
assert ".tint(CameraPalette.accent)" in app
assert "CameraPalette.uiAccent.setStroke()" in screen and "CameraPalette.uiAccent.setFill()" in screen
assert "abs(roll) < 1 ? CameraPalette.accent" in screen
assert "CameraPalette.accent" in settings
assert ".systemYellow" not in screen and "Color.green" not in screen and "Color.yellow" not in screen
assert "MARKETING_VERSION = 0.3.0" in project and "CURRENT_PROJECT_VERSION = 18" in project
print("PASS: in-frame lens and ratio controls preserved; native-source gradients, no duplicated video, single UI accent, version updated.")

assert "UIColor(red: 1, green: 216.0 / 255, blue: 77.0 / 255, alpha: 1)" in app
assert "paint(i,(255,216,77,220))" in model
components=json.loads((source/"Assets.xcassets/AccentColor.colorset/Contents.json").read_text())["colors"][0]["color"]["components"]
assert tuple(round(float(components[k])*255) for k in ("red","green","blue")) == (255,216,77)
print("PASS: unified warm yellow accent in SwiftUI, UIKit, asset and focus peaking.")


# Compare previous filter/sort ranking and new single-pass winner selection
# using synthetic camera format data spanning resolutions and frame rates.
formats=[
    ("4K",1,0,60,24,60), ("4K",0,1,60,24,60),
    ("4K",0,0,30,24,30), ("4K",0,0,60,24,60),
    ("4K",0,0,120,60,120), ("1080p",0,0,60,24,60),
    ("1080p",0,0,30,25,30), ("1080p",1,0,120,30,120),
    ("other",0,0,60,24,60), ("4K",0,0,30,24,30)
]
modes=[(r,fps) for r in ("4K","1080p") for fps in (24,25,30,50,60)]
expected={}
for mode in modes:
    res,fps=mode
    matches=[i for i,f in enumerate(formats) if f[0]==res and f[4]<=fps<=f[5]]
    if matches: expected[mode]=min(matches,key=lambda i: formats[i][1:4])
actual={}
for i,f in enumerate(formats):
    for mode in modes:
        if f[0]!=mode[0] or not f[4]<=mode[1]<=f[5]: continue
        if mode not in actual or f[1:4]<formats[actual[mode]][1:4]:
            actual[mode]=i
assert actual==expected
assert actual[("4K",30)]==2 and actual[("4K",60)]==3
assert model.count("for format in device.formats") == 1
assert "current.rank <= rank" in model
print("PASS: single-pass format ranking matches previous SDR/non-binned/frame-rate priority on synthetic data.")
