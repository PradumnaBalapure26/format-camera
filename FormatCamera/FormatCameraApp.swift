import SwiftUI
import UIKit

@main
struct FormatCameraApp: App {
    var body: some Scene {
        WindowGroup { CameraScreen().tint(CameraPalette.accent) }
    }
}

// One accent for interaction and positive camera states. Red remains
// reserved for recording/alerts; false color keeps its diagnostic palette.
enum CameraPalette {
    static let uiAccent = UIColor(red: 1, green: 216.0 / 255, blue: 77.0 / 255, alpha: 1)
    static let accent = Color(uiColor: uiAccent)
}

enum FrameRatio: String, CaseIterable, Identifiable, Hashable {
    case portrait = "3:4", square = "1:1", vertical = "9:16"
    var id: String { rawValue }
    var value: CGFloat {
        switch self {
        case .portrait: 3.0 / 4.0
        case .square: 1
        case .vertical: 9.0 / 16.0
        }
    }
    var description: String {
        switch self {
        case .portrait: "Portrait"
        case .square: "Square"
        case .vertical: "Full vertical"
        }
    }
    func dimensions(shortEdge: Int) -> CGSize {
        CGSize(width: shortEdge, height: Int((CGFloat(shortEdge) / value / 2).rounded(.down)) * 2)
    }
}

enum CaptureResolution: String, CaseIterable, Identifiable, Hashable {
    case uhd = "4K", hd = "1080p"
    var id: String { rawValue }
    var width: Int32 { self == .uhd ? 3840 : 1920 }
    var height: Int32 { self == .uhd ? 2160 : 1080 }
    var rates: [Int] { [24, 25, 30, 50, 60] }
}

enum VideoCodec: String, CaseIterable, Identifiable, Hashable {
    case hevc = "HEVC", h264 = "H.264"
    var id: String { rawValue }
}

struct CaptureMode: Hashable {
    var resolution: CaptureResolution
    var fps: Int
    var label: String { "\(resolution.rawValue) · \(fps) fps" }
}

enum ExposureControlMode: String, CaseIterable, Identifiable, Hashable {
    case auto = "Auto", locked = "Locked", manual = "Manual"
    var id: String { rawValue }
}

enum FocusControlMode: String, CaseIterable, Identifiable, Hashable {
    case auto = "Auto", locked = "Locked", manual = "Manual"
    var id: String { rawValue }
}

enum WhiteBalanceControlMode: String, CaseIterable, Identifiable, Hashable {
    case auto = "Auto", locked = "Locked", manual = "Manual"
    var id: String { rawValue }
}

struct ProCaptureState {
    var exposureMode: ExposureControlMode = .auto
    var focusMode: FocusControlMode = .auto
    var whiteBalanceMode: WhiteBalanceControlMode = .auto
    var iso: Double = 100
    var minISO: Double = 25
    var maxISO: Double = 1600
    var shutterSeconds: Double = 1.0 / 60
    var shortestShutter: Double = 1.0 / 8000
    var longestShutter: Double = 1.0 / 30
    var lensPosition: Double = 0.5
    var temperature: Double = 5600
    var tint: Double = 0
    var exposureManualAvailable = false
    var exposureLockAvailable = false
    var focusManualAvailable = false
    var focusLockAvailable = false
    var whiteBalanceAvailable = false
    var whiteBalanceManualAvailable = false
    var torchAvailable = false
    var torchLevel: Double = 0
}

enum MonitorMode: String, CaseIterable, Identifiable, Hashable {
    case off = "Off", histogram = "Histogram", waveform = "Waveform"
    case zebra = "Zebra", falseColor = "False color", peaking = "Focus peaking"
    var id: String { rawValue }
}
