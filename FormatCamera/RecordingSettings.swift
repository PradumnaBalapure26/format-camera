import SwiftUI
import AVKit

struct RecordingSettings: View {
    @ObservedObject var camera: CameraModel
    @Environment(\.dismiss) private var dismiss
    @State private var category = "Record"

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Settings category", selection: $category) {
                    ForEach(["Record", "Viewfinder", "Audio"], id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                Form {
                if category == "Record" {
                Section("Resolution") {
                    ForEach(CaptureResolution.allCases) { resolution in
                        let available = camera.supportedModes.contains { $0.resolution == resolution }
                        Button {
                            camera.selectResolution(resolution)
                        } label: {
                            selectionRow(
                                title: resolution.rawValue,
                                detail: resolution == .uhd ? "Ultra HD" : "Full HD",
                                selected: camera.mode.resolution == resolution,
                                available: available
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(!available || camera.locked)
                        .accessibilityAddTraits(camera.mode.resolution == resolution ? .isSelected : [])
                    }
                }
                Section("Frame Rate") {
                    ForEach(camera.mode.resolution.rates, id: \.self) { fps in
                        let mode = CaptureMode(resolution: camera.mode.resolution, fps: fps)
                        let available = camera.supportedModes.contains(mode)
                        Button {
                            camera.selectMode(mode)
                        } label: {
                            selectionRow(
                                title: "\(fps) fps",
                                detail: available ? nil : "Unavailable",
                                selected: camera.mode.fps == fps,
                                available: available
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(!available || camera.locked)
                        .accessibilityAddTraits(camera.mode.fps == fps ? .isSelected : [])
                    }
                }
                Section {
                    Picker("Aspect ratio", selection: $camera.ratio) {
                        ForEach(FrameRatio.allCases) { ratio in
                            Text("\(ratio.rawValue) · \(ratio.description)").tag(ratio)
                        }
                    }
                    LabeledContent("Output", value: "\(Int(camera.outputDimensions.width)) × \(Int(camera.outputDimensions.height))")
                    Picker("Codec", selection: $camera.codec) {
                        if camera.hevcAvailable { Text("HEVC").tag(VideoCodec.hevc) }
                        Text("H.264").tag(VideoCodec.h264)
                    }
                } header: { Text("Format") } footer: {
                    Text("Unavailable frame rates depend on the selected resolution and camera.")
                }
                Section("Capture") {
                    LabeledContent("Color", value: "SDR")
                    Toggle("Video stabilization", isOn: $camera.stabilization)
                }
                } else if category == "Viewfinder" {
                Section {
                    Toggle("Full-screen 9:16 preview", isOn: $camera.fillVerticalViewfinder)
                    Toggle("Composition grid", isOn: $camera.grid)
                    Toggle("Horizon level", isOn: $camera.showLevel)
                    Toggle("Compatibility preview", isOn: Binding(
                        get: { camera.compatibilityPreview },
                        set: { camera.setCompatibilityPreview($0) }
                    ))
                    if camera.compatibilityPreview {
                        LabeledContent("Preview frames", value: camera.previewHasFrames ? "Receiving" : "Waiting")
                    }
                } header: { Text("Camera") } footer: {
                    Text("Framed ratios use the full screen width. The actual camera image outside the recorded area starts with a 20% dark tint and fades to black at the edges. No extra background image is generated. Full-screen 9:16 fills the phone display and may crop a little of the recorded scene at the sides. Turn it off for the complete recorded frame. If the live view stays black, try Compatibility preview.")
                }
                Section("Monitoring") {
                    Picker("Video scope / overlay", selection: Binding(get: { camera.monitorMode }, set: camera.setMonitor)) {
                        ForEach(MonitorMode.allCases) { Text($0.rawValue).tag($0) }
                    }
                }
                } else {
                Section {
                    Toggle("Recording audio meter", isOn: $camera.showAudioMeter)
                    LabeledContent("Audio", value: camera.microphoneAvailable ? "Microphone" : "Unavailable")
                    Toggle("Mute recording audio", isOn: $camera.muteAudio).disabled(!camera.microphoneAvailable)
                } header: {
                    Text("Recording")
                } footer: {
                    Text("Videos remain on this device. Save or share recordings from the preview.")
                }
                }
                }
                .formStyle(.grouped)
            }
            .disabled(camera.locked)
            .navigationTitle("Camera Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.fontWeight(.semibold) }
            }
        }
    }

    private func selectionRow(title: String, detail: String?, selected: Bool, available: Bool) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .foregroundStyle(available ? Color.primary : Color.secondary)
            Spacer()
            if let detail {
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "checkmark")
                .font(.body.weight(.semibold))
                .foregroundStyle(CameraPalette.accent)
                .opacity(selected ? 1 : 0)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 28)
        .contentShape(Rectangle())
    }
}

struct ProControls: View {
    @ObservedObject var camera: CameraModel
    @Environment(\.dismiss) private var dismiss
    @Binding var tab: String
    @State private var shutterAngle = false

    private var p: ProCaptureState { camera.pro }
    private var shutterDescription: String {
        if shutterAngle { return String(format: "%.0f°", p.shutterSeconds * Double(camera.mode.fps) * 360) }
        return String(format: "1/%.0f s", 1 / max(0.000001, p.shutterSeconds))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Controls", selection: $tab) {
                    ForEach(["Exposure", "Focus", "Color", "Zoom", "Tools"], id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                Form {
                    switch tab {
                    case "Exposure": exposureSection
                    case "Focus": focusSection
                    case "Color": colorSection
                    case "Zoom": zoomSection
                    default: toolsSection
                    }
                }
                .formStyle(.grouped)
            }
            .navigationTitle("Pro Controls")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private var exposureSection: some View {
        Section {
            Picker("Exposure mode", selection: Binding(get: { p.exposureMode }, set: camera.setExposureMode)) {
                Text("Auto").tag(ExposureControlMode.auto)
                if p.exposureLockAvailable { Text("Locked").tag(ExposureControlMode.locked) }
                if p.exposureManualAvailable { Text("Manual").tag(ExposureControlMode.manual) }
            }
            if p.exposureMode == .auto {
                control("Exposure compensation", value: String(format: "%+.1f EV", camera.exposureBias)) {
                    Slider(value: Binding(get: { Double(camera.exposureBias) }, set: { camera.setExposureBias(Float($0)) }),
                           in: min(Double(camera.minExposureBias), Double(camera.maxExposureBias))...max(Double(camera.minExposureBias)+0.01,Double(camera.maxExposureBias)), step: 0.1)
                        .disabled(camera.maxExposureBias <= camera.minExposureBias)
                }
                Button("Reset exposure compensation") { camera.setExposureBias(0) }
            }
            if p.exposureMode == .manual {
                control("ISO", value: String(format: "%.0f", p.iso)) {
                    Slider(value: Binding(
                        get: { min(log2(max(1,p.maxISO)),max(log2(max(1,p.minISO)),log2(max(1,p.iso)))) },
                        set: { camera.setManualExposure(iso: pow(2,$0)) }
                    ), in: log2(max(1,p.minISO))...max(log2(max(1,p.minISO))+0.001,log2(max(1,p.maxISO))))
                }
                Picker("Shutter display", selection: $shutterAngle) {
                    Text("Speed").tag(false)
                    Text("Angle").tag(true)
                }
                .pickerStyle(.segmented)
                control(shutterAngle ? "Shutter angle" : "Shutter speed", value: shutterDescription) {
                    Slider(value: Binding(
                        get: { log2(max(p.shortestShutter,min(p.longestShutter,p.shutterSeconds))) },
                        set: { camera.setManualExposure(seconds: pow(2,$0)) }
                    ), in: log2(max(0.000001,p.shortestShutter))...max(log2(max(0.000001,p.shortestShutter))+0.0001,log2(max(0.000001,p.longestShutter))))
                }
                Button("180° shutter") { camera.setManualExposure(seconds: 0.5 / Double(camera.mode.fps)) }
            }
        } header: { Text("Exposure") } footer: {
            Text("Exposure is adjusted here only. Tapping the viewfinder changes focus, not exposure. Manual shutter duration is limited to the selected frame interval.")
        }
        .disabled(camera.working)
    }

    private var focusSection: some View {
        Section {
            Picker("Focus mode", selection: Binding(get: { p.focusMode }, set: camera.setFocusMode)) {
                Text("Auto").tag(FocusControlMode.auto)
                if p.focusLockAvailable { Text("Locked").tag(FocusControlMode.locked) }
                if p.focusManualAvailable { Text("Manual").tag(FocusControlMode.manual) }
            }
            if p.focusMode == .manual {
                control("Lens position", value: String(format: "%.2f",p.lensPosition)) {
                    Slider(value: Binding(get: { p.lensPosition }, set: camera.setManualFocus), in: 0...1)
                    HStack { Text("Near"); Spacer(); Text("Far") }.font(.caption).foregroundStyle(.secondary)
                }
            }
        } header: { Text("Focus") } footer: {
            Text("Tap a subject in the viewfinder to return to autofocus. Manual focus depends on the active camera.")
        }
        .disabled(camera.working)
    }

    private var colorSection: some View {
        Section {
            Picker("White balance", selection: Binding(get: { p.whiteBalanceMode }, set: camera.setWhiteBalanceMode)) {
                Text("Auto").tag(WhiteBalanceControlMode.auto)
                if p.whiteBalanceAvailable {
                    Text("Locked").tag(WhiteBalanceControlMode.locked)
                }
                if p.whiteBalanceManualAvailable {
                    Text("Manual").tag(WhiteBalanceControlMode.manual)
                }
            }
            if p.whiteBalanceMode == .manual {
                control("Temperature", value: String(format: "%.0f K",p.temperature)) {
                    Slider(value: Binding(get: { min(10000,max(2500,p.temperature)) }, set: { camera.setManualWhiteBalance(temperature: $0) }), in: 2500...10000, step: 50)
                }
                control("Tint", value: String(format: "%+.0f",p.tint)) {
                    Slider(value: Binding(get: { min(150,max(-150,p.tint)) }, set: { camera.setManualWhiteBalance(tint: $0) }), in: -150...150, step: 1)
                }
                Menu("White balance presets") {
                    Button("Tungsten · 3200 K") { camera.setManualWhiteBalance(temperature: 3200, tint: 0) }
                    Button("Daylight · 5600 K") { camera.setManualWhiteBalance(temperature: 5600, tint: 0) }
                    Button("Cloudy · 6500 K") { camera.setManualWhiteBalance(temperature: 6500, tint: 0) }
                    Button("Shade · 7500 K") { camera.setManualWhiteBalance(temperature: 7500, tint: 0) }
                }
            }
            LabeledContent("Capture color", value: "SDR")
        } header: { Text("Color") } footer: {
            Text("Locked preserves the current camera balance. Manual uses the selected temperature and tint where supported by the camera. HDR and Log are not enabled in this version.")
        }
        .disabled(camera.working)
    }

    private var zoomSection: some View {
        Section {
            control("Zoom", value: String(format: "%.2f×", Double(camera.zoom))) {
                Slider(value: Binding(get: { Double(camera.zoom) }, set: { camera.selectZoom(CGFloat($0)) }),
                       in: Double(camera.minZoom)...max(Double(camera.minZoom) + 0.001, Double(camera.maxZoom)))
                    .disabled(camera.maxZoom <= camera.minZoom)
            }
            HStack {
                ForEach(camera.zoomOptions, id: \.self) { factor in
                    Button { camera.selectZoom(factor, smooth: true) } label: {
                        Text(String(format: "%.1f×", Double(factor)))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .fontWeight(abs(camera.zoom - factor) < 0.05 ? .semibold : .regular)
                    }
                    .buttonStyle(.glass)
                }
            }
        } header: { Text("Lens and zoom") } footer: {
            Text("Pinch the viewfinder for continuous zoom. Lens shortcuts use the camera's native zoom ramp. Digital zoom can reduce image detail.")
        }
        .disabled(camera.working)
    }

    private var toolsSection: some View {
        Group {
            Section {
                Picker("Video scope / overlay", selection: Binding(get: { camera.monitorMode }, set: camera.setMonitor)) {
                    ForEach(MonitorMode.allCases) { mode in Text(mode.rawValue).tag(mode) }
                }
                .disabled(camera.locked)
                if camera.monitorMode == .zebra {
                    control("Zebra threshold", value: String(format: "%.0f%%",camera.zebraThreshold*100)) {
                        Slider(value: Binding(get: { camera.zebraThreshold }, set: camera.setZebraThreshold), in: 0.5...1, step: 0.05)
                    }
                }
            } header: { Text("Video analysis") } footer: {
                Text("Scopes use a reduced-rate preview analysis feed while the native viewfinder continues running. They are approximate SDR measurements and never appear in recorded video. Select a scope before recording.")
            }
            Section("Monitoring") {
                Toggle("Grid", isOn: $camera.grid)
                Toggle("Horizon level", isOn: $camera.showLevel)
                Toggle("Recording audio meter", isOn: $camera.showAudioMeter)
                Toggle("Video stabilization", isOn: $camera.stabilization).disabled(camera.recording)
                Toggle("Mute recording audio", isOn: $camera.muteAudio).disabled(camera.recording || !camera.microphoneAvailable)
            }
            Section("Lighting") {
                if p.torchAvailable {
                    Toggle("Torch", isOn: Binding(get: { p.torchLevel > 0 }, set: { camera.setTorch($0 ? 0.5 : 0) }))
                    if p.torchLevel > 0 {
                        control("Torch intensity", value: String(format: "%.0f%%",p.torchLevel*100)) {
                            Slider(value: Binding(get: { max(0.05,p.torchLevel) }, set: camera.setTorch), in: 0.05...1)
                        }
                    }
                } else {
                    LabeledContent("Torch", value: "Unavailable")
                }
            }
        }
        .disabled(camera.working)
    }

    private func control<Content: View>(_ title: String, value: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(title)
                Spacer()
                Text(value).foregroundStyle(.secondary).monospacedDigit()
            }
            content()
        }
    }
}

struct VideoReview: View {
    @ObservedObject var camera: CameraModel
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let player { VideoPlayer(player: player).frame(maxWidth: .infinity, maxHeight: .infinity) }
                HStack(spacing: 12) {
                    Button {
                        camera.saveLatest()
                    } label: {
                        Label(camera.saved ? "Saved" : "Save to Photos", systemImage: camera.saved ? "checkmark" : "square.and.arrow.down")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(camera.saved)
                    ShareLink(item: url) {
                        Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
                    }
                    .buttonStyle(.glass)
                    .accessibilityLabel("Share video")
                }
                .padding(.horizontal)
                Button(role: .destructive) { confirmDelete = true } label: {
                    Label("Delete local recording", systemImage: "trash")
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.red)
            }
            .padding(.bottom, 12)
            .background(.black)
            .navigationTitle("Recording")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .confirmationDialog("Delete this recording?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    player?.pause(); player = nil; camera.deleteLatest(); dismiss()
                }
            } message: { Text("Any copy already saved to Photos will remain there.") }
            .task { player = AVPlayer(url: url) }
            .onDisappear { player?.pause(); player = nil }
        }
    }
}
