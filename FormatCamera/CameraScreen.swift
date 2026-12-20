import SwiftUI
import AVFoundation
import AVKit
import UIKit
import Combine
import CoreMotion

struct CameraScreen: View {
    @StateObject private var camera = CameraModel()
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var proTab = "Exposure"
    @State private var startupSlow = false
    @State private var attemptedAutomaticStart = false
    @State private var showSettings = false
    @State private var showProControls = false
    @State private var settingsDetent: PresentationDetent = .large
    @State private var showPreview = false
    @State private var confirmOverwrite = false
    @State private var headerHeight: CGFloat = 94
    @State private var footerHeight: CGFloat = 120
    @Namespace private var zoomSelection
    @Namespace private var ratioSelection

    private var isFullScreen: Bool {
        camera.ratio == .vertical && camera.fillVerticalViewfinder
    }

    var body: some View {
        ZStack {
            if camera.ready {
            GeometryReader { geometry in
                // Lay out the crop in safe-area coordinates, but let the camera
                // surface extend under the status/home indicator areas.
                let width = max(1, geometry.size.width)
                let safeHeight = geometry.size.height
                let top = geometry.safeAreaInsets.top
                let bottom = geometry.safeAreaInsets.bottom
                let surfaceHeight = max(1, safeHeight + top + bottom)
                let frameHeight = isFullScreen ? surfaceHeight : width / camera.ratio.value
                let freeCenter = (headerHeight + safeHeight - footerHeight) / 2
                // Give the header a real gap before the image. When the
                // full-width frame is too tall, favor the header over overlap
                // with the compact footer.
                let topClearance = top + headerHeight + 6
                let idealCenter = camera.ratio == .vertical ? freeCenter + top :
                    max(freeCenter + top, topClearance + frameHeight / 2)
                let framedCenter = min(max(frameHeight / 2, idealCenter),
                                       max(frameHeight / 2, surfaceHeight - frameHeight / 2))
                let center = isFullScreen ? surfaceHeight / 2 : framedCenter
                let crop = CGRect(x: 0, y: center - frameHeight / 2,
                                  width: width, height: frameHeight)
                let footerTop = surfaceHeight - bottom - footerHeight
                let zoomY = max(crop.minY + 28, min(crop.maxY - 32, footerTop - 30))

                ZStack(alignment: .topLeading) {
                    CameraPreview(session: camera.session, ready: camera.ready,
                                  mirrored: camera.front, compatibility: camera.compatibilityPreview,
                                  frames: camera.previewFrames, zoom: camera.zoom,
                                  minZoom: camera.minZoom, maxZoom: camera.maxZoom,
                                  captureRect: crop, fillsScreen: isFullScreen,
                                  onFocus: camera.focus, onZoom: camera.selectZoom)
                        .frame(width: width, height: surfaceHeight)
                    viewfinderOverlays
                        .frame(width: width, height: frameHeight)
                        .clipped()
                        .position(x: width / 2, y: center)
                        .allowsHitTesting(false)
                    zoomBar
                        .position(x: width / 2, y: zoomY)
                }
                .frame(width: width, height: surfaceHeight)
                .clipped()
                .position(x: width / 2, y: (safeHeight + bottom - top) / 2)
            }

            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    header
                    if camera.ready { quickControls }
                }
                    .padding(.horizontal, 18)
                    .padding(.top, 2)
                    .padding(.bottom, 4)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
                    .background {
                        if isFullScreen {
                            LinearGradient(colors: [.black.opacity(0.8), .black.opacity(0)],
                                           startPoint: .top, endPoint: .bottom)
                                .ignoresSafeArea(edges: .top)
                        } else { Color.clear }
                    }
                Spacer(minLength: 0)
                VStack(spacing: 4) {
                    formatBar
                    captureControls
                }
                .padding(.horizontal, 16)
                .padding(.top, 2)
                .padding(.bottom, 2)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { footerHeight = $0 }
                .background {
                    if isFullScreen {
                        LinearGradient(colors: [.black.opacity(0.18), .black.opacity(0.78), .black.opacity(0.95)],
                                       startPoint: .top, endPoint: .bottom)
                            .ignoresSafeArea(edges: .bottom)
                    } else { Color.clear }
                }
            }
            } else {
                startupPanel
            }
        }
        .background(.black)
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .sensoryFeedback(.selection, trigger: camera.ratio)
        .onChange(of: camera.recording) { _, recording in UIApplication.shared.isIdleTimerDisabled = recording }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: scene, initial: true) { _, next in
            if next == .background { camera.stop() }
            if next == .active {
                camera.resume()
                if !attemptedAutomaticStart {
                    attemptedAutomaticStart = true
                    camera.start(safe: false)
                }
            }
        }
        .sheet(isPresented: $showSettings, onDismiss: { settingsDetent = .large }) {
            RecordingSettings(camera: camera)
                .presentationDetents([.medium, .large], selection: $settingsDetent)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showProControls) {
            ProControls(camera: camera, tab: $proTab)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showPreview) {
            if let url = camera.latestVideo {
                VideoReview(camera: camera, url: url)
            }
        }
        .alert("Camera", isPresented: Binding(get: { camera.alert != nil }, set: { if !$0 { camera.alert = nil } })) {
            Button("OK", role: .cancel) { camera.alert = nil }
        } message: { Text(camera.alert ?? "") }
        .onChange(of: camera.completedRecordings) { _, _ in showPreview = true }
        .confirmationDialog("Start a new recording?", isPresented: $confirmOverwrite, titleVisibility: .visible) {
            Button("Start recording", role: .destructive) { camera.toggleRecording() }
            Button("Review last recording") { showPreview = true }
        } message: { Text("A new recording replaces the previous local preview. Save it to Photos first to keep it.") }
    }

    // An intentionally simple launch screen: no camera layer or Liquid Glass
    // is instantiated until permission and capture initialization have succeeded.
    private var startupPanel: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "video")
                .font(.system(size: 40, weight: .medium))
            Text("Format Camera")
                .font(.title2.weight(.semibold))
            if camera.working || !attemptedAutomaticStart { ProgressView().tint(.white) }
            Text(camera.startupMessage)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("startupStatus")
            if startupSlow && camera.working {
                Text("Camera startup is taking longer than expected. If this continues, share the status above and the Xcode console.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if !camera.working && camera.startupFailed {
                Button {
                    camera.start(safe: false)
                } label: {
                    Text("Start Camera · All Lenses")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(.white)
                .foregroundStyle(.black)
                Button {
                    camera.start(safe: true)
                } label: {
                    Text("Safe Start · Main Lens Only")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                if camera.startupFailed {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .buttonStyle(.plain)
                }
                if camera.latestVideo != nil {
                    Button("Review last recording") { showPreview = true }
                        .buttonStyle(.plain)
                }
            }
            Spacer()
            Text("Build 0.3.0")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.10))
        .foregroundStyle(.white)
        .task(id: camera.working) {
            startupSlow = false
            guard camera.working else { return }
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
            if camera.working && !camera.ready { startupSlow = true }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(CaptureResolution.allCases) { resolution in
                    Button {
                        camera.selectResolution(resolution)
                    } label: {
                        if camera.mode.resolution == resolution {
                            Label(resolution.rawValue, systemImage: "checkmark")
                        } else { Text(resolution.rawValue) }
                    }
                    .disabled(!camera.supportedModes.contains { $0.resolution == resolution })
                }
            } label: {
                HStack(spacing: 5) {
                    Text(camera.mode.resolution.rawValue).fontWeight(.semibold)
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                }
                .font(.subheadline)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .glassEffect(.regular.interactive())
            }
            .buttonStyle(.plain)
            .disabled(camera.locked)
            .accessibilityLabel("Resolution, \(camera.mode.resolution.rawValue)")

            Menu {
                ForEach(camera.mode.resolution.rates, id: \.self) { fps in
                    let mode = CaptureMode(resolution: camera.mode.resolution, fps: fps)
                    Button {
                        camera.selectMode(mode)
                    } label: {
                        if mode == camera.mode {
                            Label("\(fps) fps", systemImage: "checkmark")
                        } else { Text("\(fps) fps") }
                    }
                    .disabled(!camera.supportedModes.contains(mode))
                }
            } label: {
                HStack(spacing: 5) {
                    Text("\(camera.mode.fps) fps").fontWeight(.semibold)
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                }
                .font(.subheadline)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .glassEffect(.regular.interactive())
            }
            .buttonStyle(.plain)
            .disabled(camera.locked)
            .accessibilityLabel("Frame rate, \(camera.mode.fps) frames per second")
            Spacer()
            if !camera.microphoneAvailable && camera.ready {
                Image(systemName: "mic.slash")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Microphone unavailable")
            }
            if camera.recording {
                HStack(spacing: 6) {
                    Circle().fill(.red).frame(width: 8, height: 8)
                    Text(String(format: "%02d:%02d", camera.elapsed / 60, camera.elapsed % 60))
                        .font(.subheadline.monospacedDigit())
                }
                .padding(.horizontal, 8)
                .frame(minHeight: 44)
                .glassEffect()
                .accessibilityLabel("Recording, \(camera.elapsed) seconds")
            }
            Button { showProControls = true } label: {
                Image(systemName: "dial.medium")
                    .accessibilityHidden(true)
                    .font(.body.weight(.medium))
                    .frame(width: 44, height: 44)
                    .glassEffect(.regular.interactive(), in: .circle)
            }
            .buttonStyle(.plain)
            .disabled(!camera.ready || camera.working)
            .accessibilityLabel("Professional camera controls")
            if !camera.recording {
                Button { showSettings = true } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.body.weight(.medium))
                        .frame(width: 44, height: 44)
                        .glassEffect(.regular.interactive(), in: .circle)
                }
                .buttonStyle(.plain)
                .disabled(camera.locked)
                .accessibilityLabel("Camera settings")
            }
        }
    }

    private var quickControls: some View {
        HStack(spacing: 6) {
            quickControl("Exposure", icon: "plusminus.circle", value: camera.pro.exposureMode == .auto ? String(format: "%+.1f EV", camera.exposureBias) : camera.pro.exposureMode.rawValue)
            quickControl("Focus", icon: "scope", value: camera.pro.focusMode == .auto ? "AF" : camera.pro.focusMode.rawValue)
            quickControl("Color", icon: "thermometer.medium", value: camera.pro.whiteBalanceMode == .auto ? "AWB" : (camera.pro.whiteBalanceMode == .locked ? "WB Lock" : String(format: "%.0f K", camera.pro.temperature)))
        }
    }

    private func quickControl(_ tab: String, icon: String, value: String) -> some View {
        Button {
            proTab = tab
            showProControls = true
        } label: {
            Label(value, systemImage: icon)
                .font(.caption.weight(.medium).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white.opacity(0.92))
        .shadow(color: .black.opacity(0.8), radius: 2, x: 0, y: 1)
        .disabled(camera.working)
        .accessibilityLabel("\(tab), \(value)")
        .accessibilityHint("Open adjustment controls")
    }

    private var viewfinderOverlays: some View {
        ZStack {
            Color.clear
            MonitorLayer(telemetry: camera.telemetry, mode: camera.monitorMode)
                .allowsHitTesting(false)
            if camera.showLevel {
                HorizonGuide().allowsHitTesting(false)
            }
            if camera.showAudioMeter && camera.recording {
                VStack {
                    HStack {
                        AudioMeter(power: camera.audioPower).padding(10)
                        Spacer()
                    }
                    Spacer()
                }
                .allowsHitTesting(false)
            }
            if camera.compatibilityPreview && !camera.previewHasFrames && camera.ready {
                Text("Waiting for camera frames…")
                    .font(.footnote)
                    .padding(10)
                    .background(.black.opacity(0.8), in: .capsule)
                    .allowsHitTesting(false)
            }
            if camera.grid {
                GridOverlay().stroke(.white.opacity(0.5), lineWidth: 0.5).allowsHitTesting(false)
            }
            if !camera.ready {
                VStack(spacing: 8) {
                    if camera.working { ProgressView() } else { Image(systemName: "camera.fill").font(.largeTitle) }
                    Text(camera.working ? "Starting camera…" : "Camera unavailable").font(.footnote)
                    if !camera.working {
                        Button("Retry") { camera.start() }.buttonStyle(.glass)
                        Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
                            .font(.footnote)
                    }
                }
                .foregroundStyle(.secondary)
            }
            if camera.working && camera.ready && !camera.recording {
                VStack(spacing: 8) {
                    ProgressView()
                    Text("Preparing video…").font(.footnote)
                }
                .padding(18)
                .background(.black.opacity(0.85), in: .rect(cornerRadius: 20))
            }
        }
        // Only UI overlays are cropped here; the native camera surface is continuous.
    }

    private var selectedZoomPreset: CGFloat {
        let current = camera.zoomTarget ?? camera.zoom
        let choices = camera.zoomOptions.isEmpty ? [CGFloat(1)] : camera.zoomOptions
        return choices.min { abs(log(max(0.001, Double($0 / current)))) < abs(log(max(0.001, Double($1 / current)))) } ?? 1
    }

    private var zoomBar: some View {
        HStack(spacing: 0) {
            ForEach([CGFloat(0.5), CGFloat(1), CGFloat(2)], id: \.self) { zoom in
                let supported = camera.zoomOptions.contains(zoom)
                let selected = abs(selectedZoomPreset - zoom) < 0.04
                Button {
                    camera.selectZoom(zoom, smooth: true)
                } label: {
                    Text(zoom == 0.5 ? "0.5×" : "\(Int(zoom))×")
                        .font(.subheadline.weight(selected ? .semibold : .medium).monospacedDigit())
                        .foregroundStyle(selected ? CameraPalette.accent : Color.white.opacity(supported ? 0.95 : 0.35))
                        .frame(width: 44, height: 44)
                        .background {
                            if selected {
                                Circle().fill(Color.black.opacity(0.52))
                                    .overlay { Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1) }
                                    .matchedGeometryEffect(id: "activeZoom", in: zoomSelection)
                            }
                        }
                        .shadow(color: .black.opacity(0.75), radius: 2, y: 1)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(!supported || camera.working)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityHint(supported ? "Smooth zoom" : "Unavailable on the current camera or capture mode. Use All Lenses on startup for the rear ultra-wide camera.")
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: selectedZoomPreset)
        .accessibilityValue(String(format: "%.1f times", camera.zoom))
    }

    private var formatBar: some View {
        HStack(spacing: 2) {
            ForEach(FrameRatio.allCases) { ratio in
                let selected = ratio == camera.ratio
                Button {
                    camera.ratio = ratio
                } label: {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 2)
                            .strokeBorder(lineWidth: 1.3)
                            .frame(width: 13, height: 13 / ratio.value)
                        Text(ratio.rawValue)
                            .font(.subheadline.weight(selected ? .semibold : .medium).monospacedDigit())
                    }
                    .foregroundStyle(selected ? CameraPalette.accent : Color.white.opacity(0.86))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background {
                        if selected {
                            Capsule()
                                .fill(Color.black.opacity(0.28))
                                .overlay { Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 1) }
                                .matchedGeometryEffect(id: "activeRatio", in: ratioSelection)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(camera.locked)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityLabel("\(ratio.rawValue) aspect ratio")
            }
        }
        .padding(3)
        .frame(maxWidth: 280)
        .glassEffect(.regular.interactive())
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: camera.ratio)
        .accessibilityHint("Exact output dimensions are shown in Camera Settings")
    }

    private var captureControls: some View {
        HStack {
            Button { showPreview = true } label: {
                Image(systemName: "play.rectangle")
                    .font(.title3)
                    .frame(width: 52, height: 52)
                    .glassEffect(.regular.interactive(), in: .circle)
            }
            .buttonStyle(.plain)
            .disabled(camera.latestVideo == nil || camera.locked)
            .opacity(camera.latestVideo == nil ? 0.45 : 1)
            .accessibilityLabel("Last recording")
            Spacer()
            Button {
                if !camera.recording && camera.latestVideo != nil && !camera.saved { confirmOverwrite = true }
                else { camera.toggleRecording() }
            } label: {
                ZStack {
                    Circle().strokeBorder(.white, lineWidth: 3).frame(width: 66, height: 66)
                    RoundedRectangle(cornerRadius: camera.recording ? 9 : 31)
                        .fill(Color(uiColor: .systemRed))
                        .frame(width: camera.recording ? 30 : 54, height: camera.recording ? 30 : 54)
                }
                .frame(width: 68, height: 68)
            }
            .buttonStyle(.plain)
            .disabled(!camera.ready || camera.working)
            .opacity(!camera.ready || camera.working ? 0.5 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.85), value: camera.recording)
            .accessibilityLabel(camera.recording ? "Stop recording" : "Start recording")
            Spacer()
            Button { camera.switchCamera() } label: {
                Image(systemName: "camera.rotate")
                    .font(.title3)
                    .frame(width: 52, height: 52)
                    .glassEffect(.regular.interactive(), in: .circle)
            }
            .buttonStyle(.plain)
            .disabled(camera.locked || !camera.ready)
            .accessibilityLabel("Switch camera")
        }
        .padding(.horizontal, 8)
    }
}

struct GridOverlay: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        for i in 1...2 {
            let x = rect.width * CGFloat(i) / 3
            let y = rect.height * CGFloat(i) / 3
            p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: rect.height))
            p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: rect.width, y: y))
        }
        return p
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let ready: Bool
    let mirrored: Bool
    let compatibility: Bool
    let frames: PassthroughSubject<UIImage, Never>
    let zoom: CGFloat
    let minZoom: CGFloat
    let maxZoom: CGFloat
    let captureRect: CGRect
    let fillsScreen: Bool
    let onFocus: (CGPoint) -> Void
    let onZoom: (CGFloat) -> Void

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView(frame: .zero)
        view.bindFrames(frames)
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        view.onFocus = onFocus
        view.onZoom = onZoom
        view.currentZoom = zoom
        view.minZoom = minZoom
        view.maxZoom = maxZoom
        if view.captureRect != captureRect || view.fillsScreen != fillsScreen {
            view.clearFocus()
            view.captureRect = captureRect
            view.fillsScreen = fillsScreen
            view.setNeedsLayout()
        }
        if view.mirrored != mirrored { view.clearFocus() }
        view.mirrored = mirrored
        if view.compatibility != compatibility { view.compatibility = compatibility }
        if ready, view.preview.session !== session { view.preview.session = session }
        view.updateConnection()
    }

    final class PreviewView: UIView, UIGestureRecognizerDelegate {
        let preview = AVCaptureVideoPreviewLayer()
        private let imageView = UIImageView()
        private let topShade = UIView()
        private let bottomShade = UIView()
        private let topGradient = CAGradientLayer()
        private let bottomGradient = CAGradientLayer()
        var captureRect: CGRect = .zero
        var fillsScreen = false
        private var subscription: AnyCancellable?
        var onFocus: ((CGPoint) -> Void)?
        var onZoom: ((CGFloat) -> Void)?
        var currentZoom: CGFloat = 1
        var minZoom: CGFloat = 1
        var maxZoom: CGFloat = 1
        var mirrored = false
        var compatibility = false {
            didSet {
                imageView.isHidden = !compatibility
                preview.isHidden = compatibility
                if !compatibility { imageView.image = nil }
            }
        }
        private var focusView: FocusReticle?
        private var hideTask: DispatchWorkItem?
        private var pinchStart: CGFloat = 1
        private var lastZoomUpdate: CFTimeInterval = 0
        private var lastLayoutSize: CGSize = .zero

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .black
            clipsToBounds = true
            preview.videoGravity = .resizeAspectFill
            layer.addSublayer(preview)
            imageView.contentMode = .scaleAspectFill
            imageView.clipsToBounds = true
            imageView.isHidden = true
            imageView.isUserInteractionEnabled = false
            addSubview(imageView)
            // Only shade the real source beyond the crop. Fade to fully
            // opaque black before the native image ends; no stretched image.
            let near = UIColor.black.withAlphaComponent(0.20).cgColor
            let middle = UIColor.black.withAlphaComponent(0.55).cgColor
            let far = UIColor.black.cgColor
            topGradient.colors = [far, middle, near]
            bottomGradient.colors = [near, middle, far]
            topGradient.locations = [0, 0.48, 1]
            bottomGradient.locations = [0, 0.52, 1]
            for (shade, gradient) in [(topShade, topGradient), (bottomShade, bottomGradient)] {
                shade.isUserInteractionEnabled = false
                shade.backgroundColor = .clear
                shade.clipsToBounds = true
                gradient.startPoint = CGPoint(x: 0.5, y: 0)
                gradient.endPoint = CGPoint(x: 0.5, y: 1)
                shade.layer.addSublayer(gradient)
                addSubview(shade)
            }
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
            tap.delegate = self
            pinch.delegate = self
            addGestureRecognizer(tap)
            addGestureRecognizer(pinch)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        func bindFrames(_ frames: PassthroughSubject<UIImage, Never>) {
            subscription = frames.receive(on: DispatchQueue.main).sink { [weak self] frame in
                guard let self, self.compatibility else { return }
                self.imageView.image = frame
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if bounds.size != lastLayoutSize {
                clearFocus()
                lastLayoutSize = bounds.size
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let crop = captureRect.isEmpty ? bounds : captureRect
            // A 16:9 capture rotated portrait is 9:16. Keep the native
            // width unchanged and place its center at the export crop center.
            // Full-screen 9:16 intentionally uses aspect fill.
            let sourceHeight = bounds.width * 16 / 9
            let sourceRect = fillsScreen ? bounds : CGRect(x: 0,
                y: crop.midY - sourceHeight / 2, width: bounds.width, height: sourceHeight)
            preview.frame = sourceRect
            imageView.frame = sourceRect
            // Fade across the available native pixels, not the entire
            // outer area. The remaining display is already pure black.
            let topStart = min(bounds.height, max(0, sourceRect.minY))
            let topEnd = min(bounds.height, max(0, crop.minY))
            let bottomStart = min(bounds.height, max(0, crop.maxY))
            let bottomEnd = min(bounds.height, max(0, sourceRect.maxY))
            topShade.frame = CGRect(x: 0, y: topStart, width: bounds.width, height: max(0, topEnd - topStart))
            bottomShade.frame = CGRect(x: 0, y: bottomStart, width: bounds.width, height: max(0, bottomEnd - bottomStart))
            topGradient.frame = topShade.bounds
            bottomGradient.frame = bottomShade.bounds
            topShade.isHidden = fillsScreen || topShade.bounds.height == 0
            bottomShade.isHidden = fillsScreen || bottomShade.bounds.height == 0
            CATransaction.commit()
            updateConnection()
        }

        func updateConnection() {
            guard let connection = preview.connection else { return }
            if !connection.isEnabled { connection.isEnabled = true }
            if connection.isVideoRotationAngleSupported(90), connection.videoRotationAngle != 90 {
                connection.videoRotationAngle = 90
            }
            if connection.isVideoMirroringSupported {
                if connection.automaticallyAdjustsVideoMirroring { connection.automaticallyAdjustsVideoMirroring = false }
                if connection.isVideoMirrored != mirrored { connection.isVideoMirrored = mirrored }
            }
        }

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            let point = gestureRecognizer.location(in: self)
            guard captureRect.contains(point) else { return false }
            if gestureRecognizer is UIPinchGestureRecognizer { return maxZoom > minZoom }
            return preview.connection != nil
        }

        @objc private func pinched(_ recognizer: UIPinchGestureRecognizer) {
            if recognizer.state == .began {
                pinchStart = currentZoom
                clearFocus()
                lastZoomUpdate = 0
            }
            if recognizer.state == .began || recognizer.state == .changed || recognizer.state == .ended {
                let now = CACurrentMediaTime()
                guard now - lastZoomUpdate >= 1.0 / 30.0 || recognizer.state == .ended else { return }
                lastZoomUpdate = now
                onZoom?(max(minZoom, min(maxZoom, pinchStart * recognizer.scale)))
            }
        }

        @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
            let point = recognizer.location(in: self)
            guard preview.connection != nil, captureRect.contains(point) else { return }
            let layerPoint = preview.convert(point, from: layer)
            onFocus?(preview.captureDevicePointConverted(fromLayerPoint: layerPoint))
            clearFocus()
            let side: CGFloat = 58
            let marker = FocusReticle(frame: CGRect(
                x: max(captureRect.minX, min(point.x - side / 2, captureRect.maxX - side)),
                y: max(captureRect.minY, min(point.y - side / 2, captureRect.maxY - side)),
                width: side, height: side
            ))
            marker.isUserInteractionEnabled = false
            marker.transform = UIAccessibility.isReduceMotionEnabled ? .identity : CGAffineTransform(scaleX: 1.18, y: 1.18)
            addSubview(marker)
            focusView = marker
            UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.18, delay: 0, options: [.beginFromCurrentState, .curveEaseOut], animations: { marker.transform = .identity }, completion: nil)
            let task = DispatchWorkItem { [weak self, weak marker] in
                guard let self, let marker, self.focusView === marker else { return }
                UIView.animate(withDuration: 0.25, animations: { marker.alpha = 0 }) { _ in
                    if self.focusView === marker { self.clearFocus() }
                }
            }
            hideTask = task
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3, execute: task)
        }

        func clearFocus() {
            hideTask?.cancel()
            hideTask = nil
            focusView?.removeFromSuperview()
            focusView = nil
        }
    }
}

final class FocusReticle: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.75
        layer.shadowRadius = 2
        layer.shadowOffset = .zero
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ rect: CGRect) {
        let b = bounds.insetBy(dx: 3, dy: 3)
        let leg: CGFloat = 11
        let path = UIBezierPath()
        for (x, y, dx, dy) in [(b.minX,b.minY,leg,leg),(b.maxX,b.minY,-leg,leg),(b.minX,b.maxY,leg,-leg),(b.maxX,b.maxY,-leg,-leg)] {
            path.move(to: CGPoint(x:x+dx,y:y))
            path.addLine(to: CGPoint(x:x,y:y))
            path.addLine(to: CGPoint(x:x,y:y+dy))
        }
        CameraPalette.uiAccent.setStroke()
        path.lineWidth = 2
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.stroke()
        CameraPalette.uiAccent.setFill()
        UIBezierPath(ovalIn: CGRect(x: b.midX-2.5,y:b.midY-2.5,width:5,height:5)).fill()
    }
}

struct AudioMeter: View {
    let power: Float
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<18, id: \.self) { index in
                let active = Float(index)/18 < min(1,max(0,(power+60)/60))
                RoundedRectangle(cornerRadius: 1)
                    .fill(active ? (index > 15 ? Color.red : CameraPalette.accent) : Color.white.opacity(0.16))
                    .frame(width: 4, height: 13)
            }
        }
        .padding(7)
        .background(.black.opacity(0.75), in: .capsule)
        .accessibilityLabel("Recording audio level")
    }
}

struct HorizonGuide: View {
    @State private var roll: Double = 0
    @State private var motion = CMMotionManager()
    var body: some View {
        HStack(spacing: 5) {
            Rectangle().fill(.white.opacity(0.7)).frame(width: 22, height: 1)
            Rectangle().fill(abs(roll) < 1 ? CameraPalette.accent : .white)
                .frame(width: 74, height: 2).rotationEffect(.degrees(-roll))
            Rectangle().fill(.white.opacity(0.7)).frame(width: 22, height: 1)
        }
        .onAppear {
            guard motion.isDeviceMotionAvailable else { return }
            motion.deviceMotionUpdateInterval = 0.1
            motion.startDeviceMotionUpdates(to: .main) { data, _ in
                guard let g = data?.gravity else { return }
                roll = atan2(g.x, -g.y) * 180 / .pi
            }
        }
        .onDisappear { motion.stopDeviceMotionUpdates() }
    }
}


struct MonitorLayer: View {
    @ObservedObject var telemetry: PreviewTelemetry
    let mode: MonitorMode

    var body: some View {
        ZStack {
            if let overlay = telemetry.analysis.overlay {
                GeometryReader { geometry in
                    Image(uiImage: overlay).resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height).clipped()
                }
            }
            if mode == .histogram || mode == .waveform {
                ScopeView(mode: mode, histogram: telemetry.analysis.histogram, waveform: telemetry.analysis.waveform)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                    .padding(10)
            }
        }
        .accessibilityHidden(true)
    }
}

struct ScopeView: View {
    let mode: MonitorMode
    let histogram: [Double]
    let waveform: [Double]
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(mode.rawValue.uppercased()).font(.system(size: 8, weight: .semibold, design: .monospaced)).foregroundStyle(.secondary)
            Canvas { context, size in
                if mode == .histogram && !histogram.isEmpty {
                    let step = size.width / CGFloat(histogram.count)
                    for (i,value) in histogram.enumerated() {
                        let h = size.height * CGFloat(value)
                        context.fill(Path(CGRect(x: CGFloat(i)*step,y:size.height-h,width:max(1,step-0.5),height:h)),with:.color(CameraPalette.accent))
                    }
                } else if mode == .waveform && waveform.count == 48*48 {
                    let w=size.width/48, h=size.height/48
                    for (i,value) in waveform.enumerated() where value > 0 {
                        context.fill(Path(CGRect(x:CGFloat(i%48)*w,y:CGFloat(i/48)*h,width:w+0.2,height:h+0.2)),with:.color(CameraPalette.accent.opacity(min(1,value))))
                    }
                }
            }.frame(width: 110, height: 60)
        }
        .padding(7)
        .background(.black.opacity(0.78),in:.rect(cornerRadius:8))
    }
}
