import SwiftUI
import AVFoundation
import Photos
import Combine
import UIKit
import CoreImage

struct PreviewAnalysis {
    var histogram: [Double] = []
    var waveform: [Double] = []
    var overlay: UIImage?
}

// Publish only to the monitoring overlay, not the entire camera interface.
final class PreviewTelemetry: ObservableObject {
    @Published var analysis = PreviewAnalysis()
}

final class CameraModel: NSObject, ObservableObject, AVCaptureFileOutputRecordingDelegate, AVCaptureVideoDataOutputSampleBufferDelegate {
    // Initialize capture objects only after the user starts the camera on the session queue.
    private(set) lazy var session = AVCaptureSession()
    private let queue = DispatchQueue(label: "format.camera.session", qos: .userInitiated)
    private lazy var movie = AVCaptureMovieFileOutput()
    private lazy var previewOutput = AVCaptureVideoDataOutput()
    private let previewQueue = DispatchQueue(label: "format.camera.preview", qos: .userInitiated)
    private lazy var ciContext = CIContext(options: [.cacheIntermediates: false])
    private var lastPreviewTime = CMTime.invalid
    private var lastAnalysisTime = CMTime.invalid
    private var previewCompatibility = false
    let telemetry = PreviewTelemetry()
    let previewFrames = PassthroughSubject<UIImage, Never>()
    @Published private(set) var compatibilityPreview = false
    @Published private(set) var previewHasFrames = false
    private var videoInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private var configured = false
    // Queue-owned lifecycle state. Permission callbacks that return while
    // backgrounded wait until the next foreground transition.
    private var foregroundRequested = true
    private var pendingStartup: (audioAllowed: Bool, safe: Bool)?
    private var activeMode: CaptureMode?
    private var recordingConfig: (FrameRatio, CaptureMode, VideoCodec)?
    private var timer: Timer?
    private var startedAt: Date?
    private var requestedPosition: AVCaptureDevice.Position = .back

    @Published var ratio: FrameRatio = .portrait
    @Published private(set) var mode = CaptureMode(resolution: .uhd, fps: 30)
    @Published private(set) var supportedModes: Set<CaptureMode> = []
    @Published var codec: VideoCodec = .hevc
    @Published var grid = false
    @Published var fillVerticalViewfinder = true
    @Published var stabilization = true
    @Published private(set) var ready = false
    @Published private(set) var startupMessage = "Opening camera…"
    @Published private(set) var startupFailed = false
    @Published private(set) var working = false
    @Published private(set) var recording = false
    @Published private(set) var elapsed = 0
    @Published private(set) var front = false
    @Published private(set) var zoom: CGFloat = 1
    @Published private(set) var zoomTarget: CGFloat?
    // Main-owned request serial plus queue-owned ramp generation; old callbacks
    // cannot overwrite the active lens selection after a rapid switch.
    private var zoomRequestID = 0
    private var zoomRampGeneration = 0
    @Published private(set) var zoomOptions: [CGFloat] = [1]
    @Published private(set) var minZoom: CGFloat = 1
    @Published private(set) var maxZoom: CGFloat = 1
    @Published private(set) var exposureBias: Float = 0
    @Published private(set) var pro = ProCaptureState()
    @Published var showLevel = false
    @Published private(set) var monitorMode: MonitorMode = .off
    @Published private(set) var zebraThreshold: Double = 0.95
    private var previewMonitorMode: MonitorMode = .off
    private var previewZebraThreshold = 0.95
    @Published var showAudioMeter = false
    @Published private(set) var audioPower: Float = -60
    @Published var muteAudio = false
    @Published private(set) var minExposureBias: Float = 0
    @Published private(set) var maxExposureBias: Float = 0
    @Published private(set) var microphoneAvailable = false
    @Published private(set) var hevcAvailable = true
    @Published var alert: String?
    @Published var latestVideo: URL?
    @Published private(set) var saved = false
    @Published private(set) var completedRecordings = 0

    override init() {
        super.init()
        let url = Self.latestURL
        if FileManager.default.fileExists(atPath: url.path) {
            latestVideo = url
            saved = UserDefaults.standard.bool(forKey: "lastRecordingSaved")
        }
    }

    private static var latestURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LastRecording.mov")
    }

    private func storeLatest(_ source: URL) throws -> URL {
        let destination = Self.latestURL
        let fm = FileManager.default
        // Stage a full copy before replacing the previous clip.
        let stage = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".mov")
        try fm.copyItem(at: source, to: stage)
        if fm.fileExists(atPath: destination.path) {
            do { _ = try fm.replaceItemAt(destination, withItemAt: stage) }
            catch { try? fm.removeItem(at: stage); throw error }
        } else {
            try fm.moveItem(at: stage, to: destination)
        }
        try? fm.removeItem(at: source)
        return destination
    }

    var locked: Bool { recording || working }
    var outputDimensions: CGSize { ratio.dimensions(shortEdge: Int(mode.resolution.height)) }

    func start(safe: Bool = false) {
        guard !working, !ready else { return }
        working = true
        startupFailed = false
        startupMessage = "Opening camera…"
        // Already-authorized launches need neither an asynchronous permission
        // round trip nor a new user prompt.
        let videoStatus = AVCaptureDevice.authorizationStatus(for: .video)
        let audioStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        if videoStatus == .authorized && audioStatus != .notDetermined {
            queue.async { self.configure(audioAllowed: audioStatus == .authorized, safe: safe) }
            return
        }
        Task {
            let video: Bool
            if videoStatus == .notDetermined {
                video = await AVCaptureDevice.requestAccess(for: .video)
            } else {
                video = videoStatus == .authorized
            }
            guard video else {
                await MainActor.run {
                    self.working = false
                    self.startupFailed = true
                    self.startupMessage = "Camera access is required. Enable Camera in Settings."
                }
                return
            }
            let audio: Bool
            if audioStatus == .notDetermined {
                await MainActor.run { self.startupMessage = "Checking microphone permission…" }
                audio = await AVCaptureDevice.requestAccess(for: .audio)
            } else {
                audio = audioStatus == .authorized
            }
            queue.async { self.configure(audioAllowed: audio, safe: safe) }
        }
    }

    private func startupStage(_ message: String, since start: TimeInterval) {
        let ms = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
        print("[FormatCamera startup +\(ms)ms] " + message)
        DispatchQueue.main.async { self.startupMessage = message }
    }

    func resume() {
        queue.async {
            self.foregroundRequested = true
            if let pending = self.pendingStartup {
                self.pendingStartup = nil
                self.configure(audioAllowed: pending.audioAllowed, safe: pending.safe)
            } else if self.configured, !self.session.isRunning {
                self.session.startRunning()
            }
        }
    }

    func stop() {
        queue.async {
            self.foregroundRequested = false
            guard self.configured else { return }
            if self.movie.isRecording { self.movie.stopRecording() }
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func camera(position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        if position == .back {
            return AVCaptureDevice.default(.builtInDualWideCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        }
        return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
    }

    // Build all requested mode choices in a single pass, without repeatedly
    // filtering and sorting the device's entire list of format objects.
    private func bestFormats(_ device: AVCaptureDevice) -> [CaptureMode: AVCaptureDevice.Format] {
        typealias Candidate = (format: AVCaptureDevice.Format, rank: (Int, Int, Double))
        var best: [CaptureMode: Candidate] = [:]
        let sdrTypes: [OSType] = [kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        for format in device.formats {
            let d = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let long = max(d.width, d.height), short = min(d.width, d.height)
            guard let resolution = CaptureResolution.allCases.first(where: { $0.width == long && $0.height == short }) else { continue }
            let ranges = format.videoSupportedFrameRateRanges
            let rank = (sdrTypes.contains(CMFormatDescriptionGetMediaSubType(format.formatDescription)) ? 0 : 1,
                        format.isVideoBinned ? 1 : 0, ranges.map(\.maxFrameRate).max() ?? 0)
            for fps in resolution.rates where ranges.contains(where: { $0.minFrameRate <= Double(fps) && $0.maxFrameRate >= Double(fps) }) {
                let mode = CaptureMode(resolution: resolution, fps: fps)
                if let current = best[mode], current.rank <= rank { continue }
                best[mode] = (format, rank)
            }
        }
        return best.mapValues { $0.format }
    }

    private func configure(audioAllowed: Bool, safe: Bool) {
        guard foregroundRequested else {
            pendingStartup = (audioAllowed, safe)
            return
        }
        let began = ProcessInfo.processInfo.systemUptime
        if configured {
            if !session.isRunning { session.startRunning() }
            guard session.isRunning else { fail("The capture session did not start. Try Safe Start."); return }
            DispatchQueue.main.async { self.ready = true; self.working = false }
            return
        }
        startupStage("Finding camera…", since: began)
        let selectedDevice = safe ? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) : camera(position: requestedPosition)
        guard let device = selectedDevice, let input = try? AVCaptureDeviceInput(device: device) else {
            fail("No compatible camera found."); return
        }
        startupStage("Checking supported recording formats…", since: began)
        let choices = bestFormats(device)
        let available = Set(choices.keys)
        let preferred = CaptureMode(resolution: safe ? .hd : .uhd, fps: 30)
        if safe && !available.contains(preferred) {
            fail("Safe Start requires 1080p at 30 fps, which is not available on this camera.")
            return
        }
        guard let selected = available.contains(preferred) ? preferred : preferredMode(in: available),
              let format = choices[selected] else {
            fail("No requested recording mode is supported."); return
        }
        startupStage("Connecting camera and microphone…", since: began)
        // Configure inputs, movie output and the selected device format
        // together, before starting the camera session.
        session.beginConfiguration()
        session.inputs.forEach { session.removeInput($0) }
        session.outputs.forEach { session.removeOutput($0) }
        videoInput = nil
        audioInput = nil
        guard session.canAddInput(input), session.canAddOutput(movie) else {
            session.commitConfiguration(); fail("Unable to configure video capture."); return
        }
        session.addInput(input)
        videoInput = input
        session.addOutput(movie)
        if audioAllowed, let microphone = AVCaptureDevice.default(for: .audio),
           let audio = try? AVCaptureDeviceInput(device: microphone), session.canAddInput(audio) {
            session.addInput(audio)
            audioInput = audio
        }
        session.sessionPreset = .inputPriority
        startupStage("Applying \(selected.resolution.rawValue) · \(selected.fps) fps…", since: began)
        do {
            try configureFormat(selected, format: format, device: device)
        } catch {
            session.commitConfiguration()
            fail(error.localizedDescription)
            return
        }
        session.commitConfiguration()
        startupStage("Starting capture session…", since: began)
        session.startRunning()
        guard session.isRunning else {
            fail("The capture session did not start. Try Safe Start."); return
        }
        configured = true
        startupStage("Reading camera capabilities…", since: began)
        updateDeviceUI(device, supported: available, selected: selected)
        let ms = Int((ProcessInfo.processInfo.systemUptime - began) * 1000)
        print("[FormatCamera startup +\(ms)ms] Camera configuration complete")
    }

    private func preferredMode(in modes: Set<CaptureMode>) -> CaptureMode? {
        modes.sorted { a, b in
            if a.resolution != b.resolution { return a.resolution == .uhd }
            return abs(a.fps - 30) < abs(b.fps - 30)
        }.first
    }

    func setCompatibilityPreview(_ enabled: Bool) {
        guard ready, !locked, enabled != compatibilityPreview else { return }
        configureAnalysis(compatibility: enabled, monitor: monitorMode)
    }

    func setMonitor(_ mode: MonitorMode) {
        guard ready, !locked, mode != monitorMode else { return }
        configureAnalysis(compatibility: compatibilityPreview, monitor: mode)
    }

    private func preparePreviewOutput() {
        previewOutput.alwaysDiscardsLateVideoFrames = true
        previewOutput.automaticallyConfiguresOutputBufferDimensions = false
        previewOutput.deliversPreviewSizedOutputBuffers = true
    }

    private func configureAnalysis(compatibility: Bool, monitor: MonitorMode) {
        let needsOutput = compatibility || monitor != .off
        working = true
        queue.async {
            let attached = self.session.outputs.contains { $0 === self.previewOutput }
            if attached != needsOutput {
                self.session.beginConfiguration()
                if needsOutput {
                    self.preparePreviewOutput()
                    guard self.session.canAddOutput(self.previewOutput) else {
                        self.session.commitConfiguration()
                        self.fail("Video analysis is unavailable in this capture mode.")
                        return
                    }
                    self.session.addOutput(self.previewOutput)
                    self.previewOutput.setSampleBufferDelegate(self, queue: self.previewQueue)
                } else {
                    self.previewOutput.setSampleBufferDelegate(nil, queue: nil)
                    self.session.removeOutput(self.previewOutput)
                }
                self.session.commitConfiguration()
                self.updatePreviewOutputConnection()
            }
            self.previewQueue.async {
                self.previewCompatibility = compatibility
                self.previewMonitorMode = monitor
                self.lastPreviewTime = .invalid
                self.lastAnalysisTime = .invalid
                DispatchQueue.main.async {
                    if self.compatibilityPreview != compatibility { self.previewHasFrames = false }
                    self.compatibilityPreview = compatibility
                    self.monitorMode = monitor
                    self.telemetry.analysis = PreviewAnalysis()
                    self.working = false
                }
            }
        }
    }

    func setZebraThreshold(_ value: Double) {
        zebraThreshold = min(1, max(0.5, value))
        let threshold = zebraThreshold
        previewQueue.async { self.previewZebraThreshold = threshold }
    }

    private func updatePreviewOutputConnection() {
        guard let connection = previewOutput.connection(with: .video) else { return }
        if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = videoInput?.device.position == .front
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard output === previewOutput, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        func due(_ previous: CMTime, interval: Double) -> Bool {
            guard previous.isValid else { return true }
            let delta = CMTimeGetSeconds(CMTimeSubtract(time, previous))
            return delta < 0 || delta >= interval
        }
        let thermal = ProcessInfo.processInfo.thermalState
        let constrained = thermal == .serious || thermal == .critical
        let selectedMonitor = previewMonitorMode
        let wantsFrame = previewCompatibility && due(lastPreviewTime, interval: 1.0 / (constrained ? 10.0 : 20.0))
        let wantsAnalysis = selectedMonitor != .off && due(lastAnalysisTime, interval: 1.0 / (constrained ? 3.0 : 8.0))
        guard wantsFrame || wantsAnalysis else { return }
        let image = CIImage(cvPixelBuffer: buffer)
        var frame: UIImage?
        if wantsFrame {
            lastPreviewTime = time
            let scale = min(1, 850 / max(image.extent.width, image.extent.height))
            let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            if let cg = ciContext.createCGImage(scaled, from: scaled.extent) { frame = UIImage(cgImage: cg) }
        }
        var analysis: PreviewAnalysis?
        if wantsAnalysis {
            lastAnalysisTime = time
            analysis = analyzePreview(image, mode: selectedMonitor, threshold: previewZebraThreshold)
        }
        // Sample buffers are released on return. Only compact results reach the UI.
        DispatchQueue.main.async {
            if let frame, self.compatibilityPreview {
                if !self.previewHasFrames { self.previewHasFrames = true }
                self.previewFrames.send(frame)
            }
            if let analysis, self.monitorMode == selectedMonitor {
                self.telemetry.analysis = analysis
            }
        }
    }

    // Preview-only, downsampled SDR luma tools. They never alter the saved movie.
    private func analyzePreview(_ source: CIImage, mode: MonitorMode, threshold: Double) -> PreviewAnalysis? {
        let scale = min(1, 192 / max(source.extent.width, source.extent.height))
        let image = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let extent = image.extent.integral
        guard let cg = ciContext.createCGImage(image, from: extent) else { return nil }
        let w = cg.width, h = cg.height
        guard w > 2, h > 2 else { return nil }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var bytes = [UInt8](repeating: 0, count: w*h*4)
        let drew = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h,
                                      bitsPerComponent: 8, bytesPerRow: w*4, space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drew else { return nil }
        let luma = (0..<(w*h)).map { i -> Double in
            let j = i*4
            return (0.2126*Double(bytes[j])+0.7152*Double(bytes[j+1])+0.0722*Double(bytes[j+2]))/255.0
        }
        switch mode {
        case .off: return PreviewAnalysis()
        case .histogram:
            var bins = [Double](repeating: 0, count: 48)
            for y in luma { bins[min(47,max(0,Int(y*48)))]+=1 }
            let peak = max(1,bins.max() ?? 1)
            return PreviewAnalysis(histogram: bins.map { $0/peak })
        case .waveform:
            var bins = [Double](repeating: 0, count: 48*48)
            for row in 0..<h {
                for col in 0..<w {
                    let x = min(47,col*48/w)
                    let y = min(47,max(0,Int((1-luma[row*w+col])*48)))
                    bins[y*48+x] += 1
                }
            }
            let peak = max(1,bins.max() ?? 1)
            return PreviewAnalysis(waveform: bins.map { sqrt($0/peak) })
        case .zebra, .falseColor, .peaking:
            var overlay = [UInt8](repeating: 0,count:w*h*4)
            func paint(_ index: Int, _ color: (UInt8,UInt8,UInt8,UInt8)) {
                let j = index*4
                overlay[j] = color.0
                overlay[j+1] = color.1
                overlay[j+2] = color.2
                overlay[j+3] = color.3
            }
            for y in 0..<h {
                for x in 0..<w {
                    let i = y*w+x
                    let light = luma[i]
                    if mode == .zebra, light >= threshold, (x+y)%8 < 4 {
                        paint(i,(255,45,45,220))
                    } else if mode == .falseColor {
                        let color: (UInt8,UInt8,UInt8,UInt8)
                        switch light {
                        case ..<0.08: color = (140,70,255,190)
                        case ..<0.20: color = (35,75,255,190)
                        case ..<0.40: color = (25,205,230,155)
                        case ..<0.56: color = (45,210,95,150)
                        case ..<0.76: color = (230,125,165,150)
                        case ..<0.93: color = (250,220,42,190)
                        default: color = (255,40,40,215)
                        }
                        paint(i,color)
                    } else if mode == .peaking, x > 0, x < w-1, y > 0, y < h-1 {
                        let edge = abs(luma[i+1]-luma[i-1])+abs(luma[i+w]-luma[i-w])
                        if edge > 0.25 { paint(i,(255,216,77,220)) }
                    }
                }
            }
            guard let provider = CGDataProvider(data: Data(overlay) as CFData),
                  let mask = CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:w*4,
                                      space:colorSpace,bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.last.rawValue),
                                      provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent)
            else { return nil }
            return PreviewAnalysis(overlay: UIImage(cgImage:mask))
        }
    }

    private func configureFormat(_ selected: CaptureMode, format: AVCaptureDevice.Format, device: AVCaptureDevice) throws {
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        zoomRampGeneration += 1
        if device.isRampingVideoZoom { device.cancelVideoZoomRamp() }
        device.activeFormat = format
        let duration = CMTime(value: 1, timescale: Int32(selected.fps))
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
        if device.activeFormat.isVideoHDRSupported {
            device.automaticallyAdjustsVideoHDREnabled = false
            device.isVideoHDREnabled = false
        }
        if device.activeFormat.supportedColorSpaces.contains(.sRGB) { device.activeColorSpace = .sRGB }
        device.videoZoomFactor = max(device.minAvailableVideoZoomFactor, min(device.maxAvailableVideoZoomFactor, defaultZoom(device)))
        activeMode = selected
    }

    private func defaultZoom(_ device: AVCaptureDevice) -> CGFloat {
        if device.deviceType == .builtInDualWideCamera {
            return CGFloat(device.virtualDeviceSwitchOverVideoZoomFactors.first?.doubleValue ?? 2)
        }
        return 1
    }

    private func updateDeviceUI(_ device: AVCaptureDevice, supported: Set<CaptureMode>, selected: CaptureMode) {
        let base = defaultZoom(device)
        let options: [CGFloat] = [0.5, 1, 2].filter { $0 * base >= device.minAvailableVideoZoomFactor && $0 * base <= device.maxAvailableVideoZoomFactor }
        let minZoom = device.minAvailableVideoZoomFactor / base
        let maxZoom = max(minZoom, min(6, device.maxAvailableVideoZoomFactor / base))
        let currentZoom = device.videoZoomFactor / base
        let minBias = device.minExposureTargetBias
        let maxBias = device.maxExposureTargetBias
        let bias = device.exposureTargetBias
        let proState = self.readProState(device, fps: selected.fps)
        let hevc = movie.availableVideoCodecTypes.contains(.hevc)
        DispatchQueue.main.async {
            self.pro = proState
            self.supportedModes = supported
            self.mode = selected
            self.front = device.position == .front
            self.zoomRequestID += 1
            self.zoomTarget = nil
            self.zoom = currentZoom
            self.zoomOptions = options
            self.minZoom = minZoom
            self.maxZoom = maxZoom
            self.minExposureBias = minBias
            self.maxExposureBias = maxBias
            self.exposureBias = bias
            self.microphoneAvailable = self.audioInput != nil
            self.hevcAvailable = hevc
            if !hevc { self.codec = .h264 }
            self.ready = true
            self.working = false
            self.startupFailed = false
            self.startupMessage = "Camera ready"
        }
    }

    func selectResolution(_ resolution: CaptureResolution) {
        guard !locked, resolution != mode.resolution else { return }
        let candidates = supportedModes.filter { $0.resolution == resolution }
        // Keep the chosen frame rate when supported. Otherwise prefer 30, then
        // the closest supported rate; never pretend an unsupported mode is active.
        let sameRate = CaptureMode(resolution: resolution, fps: mode.fps)
        let standardRate = CaptureMode(resolution: resolution, fps: 30)
        if candidates.contains(sameRate) {
            selectMode(sameRate)
        } else if candidates.contains(standardRate) {
            selectMode(standardRate)
        } else if let closest = candidates.sorted(by: {
            let lhs = abs($0.fps - mode.fps)
            let rhs = abs($1.fps - mode.fps)
            return lhs == rhs ? $0.fps < $1.fps : lhs < rhs
        }).first {
            selectMode(closest)
        }
    }

    func selectMode(_ selected: CaptureMode) {
        guard !locked, supportedModes.contains(selected), selected != mode else { return }
        working = true
        queue.async {
            guard let device = self.videoInput?.device else { self.fail("Camera not ready."); return }
            let choices = self.bestFormats(device)
            guard let format = choices[selected] else { self.fail(CameraError.invalidMode.localizedDescription); return }
            do {
                self.session.beginConfiguration()
                do { try self.configureFormat(selected, format: format, device: device) } catch { self.session.commitConfiguration(); throw error }
                self.session.commitConfiguration()
                self.updatePreviewOutputConnection()
                self.updateDeviceUI(device, supported: Set(choices.keys), selected: selected)
            } catch { self.fail(error.localizedDescription) }
        }
    }

    func switchCamera() {
        guard ready, !locked else { return }
        working = true
        let position: AVCaptureDevice.Position = front ? .back : .front
        let current = mode
        queue.async {
            guard let old = self.videoInput,
                  let device = self.camera(position: position),
                  let input = try? AVCaptureDeviceInput(device: device) else {
                self.fail("Alternate camera unavailable."); return
            }
            let choices = self.bestFormats(device)
            let available = Set(choices.keys)
            guard let selected = available.contains(current) ? current : self.preferredMode(in: available),
                  let format = choices[selected] else {
                self.fail("Alternate camera has no supported recording modes."); return
            }
            self.session.beginConfiguration()
            self.session.removeInput(old)
            guard self.session.canAddInput(input) else {
                if self.session.canAddInput(old) { self.session.addInput(old) }
                self.session.commitConfiguration()
                self.fail("Unable to switch cameras."); return
            }
            self.session.addInput(input)
            do {
                try self.configureFormat(selected, format: format, device: device)
                self.videoInput = input
                self.requestedPosition = position
                self.session.commitConfiguration()
                self.updatePreviewOutputConnection()
                self.updateDeviceUI(device, supported: available, selected: selected)
            } catch {
                self.session.removeInput(input)
                if self.session.canAddInput(old) { self.session.addInput(old) }
                self.session.commitConfiguration()
                self.fail(error.localizedDescription)
            }
        }
    }

    func selectZoom(_ amount: CGFloat) { selectZoom(amount, smooth: false) }

    func selectZoom(_ amount: CGFloat, smooth: Bool) {
        guard ready, !working, amount.isFinite else { return }
        let requested = max(minZoom, min(amount, maxZoom))
        zoomRequestID += 1
        let requestID = zoomRequestID
        zoomTarget = smooth ? requested : nil
        queue.async {
            guard let device = self.videoInput?.device else { return }
            self.zoomRampGeneration += 1
            let generation = self.zoomRampGeneration
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                let base = self.defaultZoom(device)
                let lower = max(1, device.minAvailableVideoZoomFactor)
                let upper = min(device.maxAvailableVideoZoomFactor, max(lower, 6 * base))
                guard base.isFinite, base > 0, lower.isFinite, upper.isFinite, upper >= lower else {
                    self.reportZoom(device.videoZoomFactor / max(1, base), requestID: requestID, finished: true)
                    return
                }
                let factor = max(lower, min(requested * base, upper))
                if device.isRampingVideoZoom { device.cancelVideoZoomRamp() }
                if smooth && abs(device.videoZoomFactor - factor) > 0.002 {
                    // Native, continuous zoom rather than setting the final
                    // factor abruptly. The virtual camera can switch lenses.
                    device.ramp(toVideoZoomFactor: factor, withRate: 2.8)
                    self.pollZoomRamp(device, base: base, target: factor, requestID: requestID, generation: generation, attempts: 0)
                } else {
                    device.videoZoomFactor = factor
                    self.reportZoom(device.videoZoomFactor / base, requestID: requestID, finished: true)
                }
            } catch {
                self.reportZoom(device.videoZoomFactor / max(1, self.defaultZoom(device)), requestID: requestID, finished: true)
            }
        }
    }

    private func reportZoom(_ value: CGFloat, requestID: Int, finished: Bool) {
        DispatchQueue.main.async {
            guard self.zoomRequestID == requestID else { return }
            if value.isFinite, abs(self.zoom - value) > 0.0001 { self.zoom = value }
            if finished { self.zoomTarget = nil }
        }
    }

    // Poll at 30Hz only while a ramp is active. The readout is the actual
    // hardware factor, so pinching mid-ramp starts from the visible zoom.
    private func pollZoomRamp(_ device: AVCaptureDevice, base: CGFloat, target: CGFloat,
                              requestID: Int, generation: Int, attempts: Int) {
        guard generation == zoomRampGeneration, videoInput?.device === device else { return }
        let factor = device.videoZoomFactor
        let finished = abs(factor - target) < 0.002 || attempts >= 180 ||
            (attempts > 3 && !device.isRampingVideoZoom)
        reportZoom(factor / base, requestID: requestID, finished: finished)
        guard !finished else { return }
        queue.asyncAfter(deadline: .now() + 1.0 / 30.0) { [weak self] in
            self?.pollZoomRamp(device, base: base, target: target, requestID: requestID, generation: generation, attempts: attempts + 1)
        }
    }

    private func readProState(_ device: AVCaptureDevice, fps: Int) -> ProCaptureState {
        let fmt = device.activeFormat
        // Never convert live white-balance gains during startup or format switches.
        // Some devices temporarily return gains that AVFoundation rejects.
        var state = ProCaptureState()
        state.exposureMode = device.exposureMode == .custom ? .manual : device.exposureMode == .locked ? .locked : .auto
        state.focusMode = device.focusMode == .locked ? .locked : .auto
        state.whiteBalanceMode = device.whiteBalanceMode == .locked ? .locked : .auto
        state.iso = Double(device.iso)
        state.minISO = Double(fmt.minISO)
        state.maxISO = Double(fmt.maxISO)
        state.shortestShutter = max(0.000001, CMTimeGetSeconds(fmt.minExposureDuration))
        state.longestShutter = max(state.shortestShutter, min(1.0 / Double(fps), CMTimeGetSeconds(fmt.maxExposureDuration)))
        state.shutterSeconds = min(state.longestShutter, max(state.shortestShutter, CMTimeGetSeconds(device.exposureDuration)))
        state.lensPosition = Double(device.lensPosition)
        state.exposureManualAvailable = device.isExposureModeSupported(.custom)
        state.exposureLockAvailable = device.isExposureModeSupported(.locked)
        state.focusManualAvailable = device.isLockingFocusWithCustomLensPositionSupported
        state.focusLockAvailable = device.isFocusModeSupported(.locked)
        state.whiteBalanceAvailable = device.isWhiteBalanceModeSupported(.locked)
        state.whiteBalanceManualAvailable = state.whiteBalanceAvailable && device.isLockingWhiteBalanceWithCustomDeviceGainsSupported
        state.torchAvailable = device.hasTorch && device.isTorchAvailable
        state.torchLevel = device.isTorchActive ? Double(device.torchLevel) : 0
        return state
    }

    // All hardware mutations are serialized on the capture-session queue.
    private func adjustDevice(_ body: @escaping (AVCaptureDevice) throws -> Void) {
        guard ready, !working else { return }
        queue.async {
            guard let device = self.videoInput?.device else { return }
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                try body(device)
            } catch {
                DispatchQueue.main.async { self.alert = error.localizedDescription }
            }
        }
    }

    func setExposureMode(_ choice: ExposureControlMode) {
        let fps = mode.fps
        adjustDevice { device in
            let state = self.readProState(device, fps: fps)
            switch choice {
            case .auto:
                guard device.isExposureModeSupported(.continuousAutoExposure) else { return }
                device.exposureMode = .continuousAutoExposure
            case .locked:
                guard device.isExposureModeSupported(.locked) else { return }
                device.exposureMode = .locked
            case .manual:
                guard state.exposureManualAvailable else { return }
                device.setExposureModeCustom(duration: CMTime(seconds: state.shutterSeconds, preferredTimescale: 1_000_000),
                                             iso: Float(min(state.maxISO, max(state.minISO, state.iso))), completionHandler: nil)
            }
            DispatchQueue.main.async {
                self.pro.exposureMode = choice
                self.pro.iso = state.iso
                self.pro.shutterSeconds = state.shutterSeconds
            }
        }
    }

    func setManualExposure(iso: Double? = nil, seconds: Double? = nil) {
        let fps = mode.fps
        let requestedISO = iso ?? pro.iso
        let requestedSeconds = seconds ?? pro.shutterSeconds
        guard requestedISO.isFinite, requestedSeconds.isFinite else { return }
        // Optimistic UI values keep rapid independent slider adjustments coherent.
        if let iso { pro.iso = iso }
        if let seconds { pro.shutterSeconds = seconds }
        adjustDevice { device in
            guard device.isExposureModeSupported(.custom) else { return }
            let format = device.activeFormat
            let minimum = CMTimeGetSeconds(format.minExposureDuration)
            let maximum = min(1.0 / Double(fps), CMTimeGetSeconds(format.maxExposureDuration))
            guard minimum <= maximum else { return }
            let duration = min(maximum, max(minimum, requestedSeconds))
            let gain = min(Double(format.maxISO), max(Double(format.minISO), requestedISO))
            device.setExposureModeCustom(duration: CMTime(seconds: duration, preferredTimescale: 1_000_000),
                                         iso: Float(gain), completionHandler: nil)
            DispatchQueue.main.async { self.pro.exposureMode = .manual; self.pro.iso = gain; self.pro.shutterSeconds = duration }
        }
    }

    func setExposureBias(_ requested: Float) {
        guard pro.exposureMode == .auto, requested.isFinite else { return }
        adjustDevice { device in
            guard device.exposureMode == .continuousAutoExposure || device.exposureMode == .autoExpose else { return }
            let value = max(device.minExposureTargetBias, min(requested, device.maxExposureTargetBias))
            device.setExposureTargetBias(value, completionHandler: nil)
            DispatchQueue.main.async { self.exposureBias = value }
        }
    }

    func setFocusMode(_ choice: FocusControlMode) {
        adjustDevice { device in
            switch choice {
            case .auto:
                guard device.isFocusModeSupported(.continuousAutoFocus) else { return }
                device.focusMode = .continuousAutoFocus
            case .locked:
                guard device.isFocusModeSupported(.locked) else { return }
                device.focusMode = .locked
            case .manual:
                guard device.isLockingFocusWithCustomLensPositionSupported else { return }
                device.setFocusModeLocked(lensPosition: device.lensPosition, completionHandler: nil)
            }
            let position = Double(device.lensPosition)
            DispatchQueue.main.async { self.pro.focusMode = choice; self.pro.lensPosition = position }
        }
    }

    func setManualFocus(_ position: Double) {
        guard position.isFinite else { return }
        let clamped = min(1, max(0, position))
        adjustDevice { device in
            guard device.isLockingFocusWithCustomLensPositionSupported else { return }
            device.setFocusModeLocked(lensPosition: Float(clamped), completionHandler: nil)
            DispatchQueue.main.async { self.pro.focusMode = .manual; self.pro.lensPosition = clamped }
        }
    }

    func setWhiteBalanceMode(_ choice: WhiteBalanceControlMode) {
        // Lock the current hardware balance without reading/converting RGB gains.
        // Manual mode uses an explicit preset (or the user's last manual values).
        if choice == .manual {
            setManualWhiteBalance(temperature: pro.temperature, tint: pro.tint)
            return
        }
        adjustDevice { device in
            switch choice {
            case .auto:
                guard device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) else { return }
                device.whiteBalanceMode = .continuousAutoWhiteBalance
            case .locked:
                guard device.isWhiteBalanceModeSupported(.locked) else { return }
                device.whiteBalanceMode = .locked
            case .manual:
                return
            }
            DispatchQueue.main.async { self.pro.whiteBalanceMode = choice }
        }
    }

    func setManualWhiteBalance(temperature: Double? = nil, tint: Double? = nil) {
        guard ready, !working, pro.whiteBalanceManualAvailable else { return }
        let desiredTemperature = temperature ?? pro.temperature
        let desiredTint = tint ?? pro.tint
        guard desiredTemperature.isFinite, desiredTint.isFinite else { return }
        let kelvin = min(10000, max(2500, desiredTemperature))
        let tintValue = min(150, max(-150, desiredTint))
        adjustDevice { device in
            guard device.isWhiteBalanceModeSupported(.locked),
                  device.isLockingWhiteBalanceWithCustomDeviceGainsSupported else { return }
            let largest = device.maxWhiteBalanceGain
            guard largest.isFinite, largest >= 1 else { return }
            let requested = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature: Float(kelvin), tint: Float(tintValue))
            var gains = device.deviceWhiteBalanceGains(for: requested)
            // Reject invalid or sentinel gains, rather than passing them to a setter
            // which raises an Objective-C exception instead of a Swift error.
            guard gains.redGain.isFinite, gains.greenGain.isFinite, gains.blueGain.isFinite,
                  gains.redGain > 0, gains.greenGain > 0, gains.blueGain > 0 else { return }
            gains.redGain = min(largest, max(1, gains.redGain))
            gains.greenGain = min(largest, max(1, gains.greenGain))
            gains.blueGain = min(largest, max(1, gains.blueGain))
            device.setWhiteBalanceModeLocked(with: gains, completionHandler: nil)
            DispatchQueue.main.async {
                self.pro.whiteBalanceMode = .manual
                self.pro.temperature = kelvin
                self.pro.tint = tintValue
            }
        }
    }

    func setTorch(_ level: Double) {
        guard level.isFinite else { return }
        let value = min(1, max(0, level))
        adjustDevice { device in
            guard device.hasTorch, device.isTorchAvailable else { return }
            if value <= 0 {
                guard device.isTorchModeSupported(.off) else { return }
                device.torchMode = .off
            } else {
                guard device.isTorchModeSupported(.on) else { return }
                try device.setTorchModeOn(level: Float(max(0.01, value)))
            }
            DispatchQueue.main.async { self.pro.torchLevel = value }
        }
    }

    func focus(at point: CGPoint) {
        // A screen tap exclusively focuses. It never changes exposure or metering.
        adjustDevice { device in
            guard device.isFocusPointOfInterestSupported, device.isFocusModeSupported(.autoFocus) else { return }
            device.focusPointOfInterest = point
            device.focusMode = .autoFocus
            DispatchQueue.main.async { self.pro.focusMode = .auto }
        }
    }

    func toggleRecording() {
        guard !working else { return }
        if recording {
            working = true
            queue.async { if self.movie.isRecording { self.movie.stopRecording() } }
            return
        }
        guard ready, !working else { return }
        working = true
        let config = (ratio, mode, codec)
        let stabilize = stabilization
        let mirror = front
        let mute = muteAudio
        queue.async {
            guard self.session.isRunning, let connection = self.movie.connection(with: .video) else {
                self.fail("Camera is not running."); return
            }
            self.movie.connection(with: .audio)?.isEnabled = !mute
            if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = mirror
            }
            if connection.isVideoStabilizationSupported {
                connection.preferredVideoStabilizationMode = stabilize ? .standard : .off
            }
            let requested: AVVideoCodecType = config.2 == .hevc ? .hevc : .h264
            guard self.movie.availableVideoCodecTypes.contains(requested) else {
                self.fail("Selected codec is not available."); return
            }
            self.movie.setOutputSettings([AVVideoCodecKey: requested], for: connection)
            let folder = FileManager.default.temporaryDirectory
            if let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
               let capacity = values.volumeAvailableCapacityForImportantUsage, capacity < 500_000_000 {
                self.fail("Not enough free storage to start recording. Free at least 500 MB.")
                return
            }
            self.movie.minFreeDiskSpaceLimit = 250_000_000
            let url = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
            self.recordingConfig = config
            self.movie.startRecording(to: url, recordingDelegate: self)
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        DispatchQueue.main.async {
            self.recording = true; self.working = false; self.elapsed = 0
            self.startedAt = Date()
            self.timer?.invalidate()
            self.timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                guard let self, let start = self.startedAt else { return }
                let seconds = Int(Date().timeIntervalSince(start))
                if self.elapsed != seconds { self.elapsed = seconds }
                if self.showAudioMeter {
                    self.queue.async {
                        let channels = self.movie.connection(with: .audio)?.audioChannels ?? []
                        let power = channels.map(\.averagePowerLevel).max() ?? -60
                        DispatchQueue.main.async { self.audioPower = power }
                    }
                }
            }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        queue.async {
            let config = self.recordingConfig
            self.recordingConfig = nil
            DispatchQueue.main.async {
                self.timer?.invalidate(); self.timer = nil
                self.audioPower = -60
                self.recording = false; self.working = true
            }
            if let error = error as NSError?, (error.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) != true {
                self.fail(error.localizedDescription); return
            }
            guard let config else { self.fail("Recording settings were lost."); return }
            Task {
                do {
                    let exported = try await VideoExporter.export(source: outputFileURL, ratio: config.0, mode: config.1, codec: config.2)
                    let result = try self.storeLatest(exported)
                    if exported != outputFileURL { try? FileManager.default.removeItem(at: outputFileURL) }
                    await MainActor.run {
                        self.latestVideo = result; self.saved = false; self.working = false; self.completedRecordings += 1
                        UserDefaults.standard.set(false, forKey: "lastRecordingSaved")
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    }
                } catch {
                    let original = (try? self.storeLatest(outputFileURL)) ?? outputFileURL
                    await MainActor.run {
                        self.latestVideo = original; self.saved = false; self.working = false; self.completedRecordings += 1
                        UserDefaults.standard.set(false, forKey: "lastRecordingSaved")
                        self.alert = "The aspect-ratio export failed. Your original recording is available in Preview. \(error.localizedDescription)"
                    }
                }
            }
        }
    }

    func saveLatest() {
        guard let url = latestVideo, !saved else { return }
        Task {
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                await MainActor.run { self.alert = "Enable Photos access to save videos." }; return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
                }
                await MainActor.run { self.saved = true; UserDefaults.standard.set(true, forKey: "lastRecordingSaved"); UINotificationFeedbackGenerator().notificationOccurred(.success) }
            } catch { await MainActor.run { self.alert = error.localizedDescription } }
        }
    }

    func deleteLatest() {
        if let url = latestVideo { try? FileManager.default.removeItem(at: url) }
        latestVideo = nil; saved = false
        UserDefaults.standard.set(false, forKey: "lastRecordingSaved")
    }

    private func fail(_ message: String) {
        DispatchQueue.main.async {
            self.working = false
            if self.ready { self.alert = message }
            else {
                self.startupFailed = true
                self.startupMessage = message
            }
        }
    }
}

enum CameraError: LocalizedError {
    case invalidMode
    var errorDescription: String? { "The requested resolution and frame rate are unavailable on this camera." }
}
