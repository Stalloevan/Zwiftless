import SwiftUI
import UIKit
import AVFoundation
import AVKit
import Combine

/// Refreshes everything that shows stats outside the main screen.
enum StatsDisplays {
    static func refresh(urgent: Bool) {
        LiveActivityManager.shared.refresh(urgent: urgent)
        StatsWindow.shared.refresh(urgent: urgent)
    }
}

/// Shows live stats in a picture-in-picture window that floats over other apps.
/// Each update is drawn as a video frame. The audio session is silent and mixes with other apps,
/// so it shouldn't stop their video.
final class StatsWindow: NSObject, ObservableObject {
    static let shared = StatsWindow()
    static let autoKey = "statsWindowAuto"

    @Published private(set) var isFloating = false
    @Published private(set) var isPossible = false

    let isSupported = AVPictureInPictureController.isPictureInPictureSupported()
    let displayLayer = AVSampleBufferDisplayLayer()

    private var pip: AVPictureInPictureController?
    private var possibleObservation: NSKeyValueObservation?
    private var onScreen = false
    private var wasInBackground = false
    private var lastState: ZwiftlessActivityAttributes.ContentState?
    private var lastDraw = Date.distantPast

    private var autoEnabled: Bool {
        UserDefaults.standard.object(forKey: Self.autoKey) as? Bool ?? true
    }

    private override init() {
        super.init()
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor.black.cgColor
    }

    // MARK: Lifecycle

    /// Call once the preview is on screen: iOS needs a visible source before it allows picture-in-picture.
    func prepare() {
        onScreen = true
        activateAudio()
        draw(force: true)
        guard pip == nil, isSupported else { return }
        MainActor.assumeIsolated {
            let source = AVPictureInPictureController.ContentSource(
                sampleBufferDisplayLayer: displayLayer,
                playbackDelegate: self
            )
            let controller = AVPictureInPictureController(contentSource: source)
            controller.delegate = self
            controller.requiresLinearPlayback = true    // hides the skip buttons
            possibleObservation = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] _, change in
                let possible = change.newValue ?? false
                DispatchQueue.main.async { self?.isPossible = possible }
            }
            pip = controller
        }
        updateAutoStart()
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .active:
            onScreen = true
            activateAudio()
            draw(force: true)
            // Back in Zwiftless, so the floating copy isn't needed.
            if wasInBackground { stop() }
            wasInBackground = false
        case .background:
            onScreen = false
            wasInBackground = true
        default:
            break
        }
        updateAutoStart()
    }

    func start() {
        guard let pip else { return }
        activateAudio()
        draw(force: true)
        guard isPossible else {
            BikeController.shared.addLog("iOS isn't allowing the floating window right now")
            return
        }
        MainActor.assumeIsolated { pip.startPictureInPicture() }
    }

    func stop() {
        guard isFloating, let pip else { return }
        MainActor.assumeIsolated { pip.stopPictureInPicture() }
    }

    /// Lets iOS open the window by itself when you leave the app during a ride.
    func updateAutoStart() {
        guard let pip else { return }
        let wanted = autoEnabled && RideTracker.shared.state != .idle
        MainActor.assumeIsolated {
            if pip.canStartPictureInPictureAutomaticallyFromInline != wanted {
                pip.canStartPictureInPictureAutomaticallyFromInline = wanted
            }
        }
    }

    private func activateAudio() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            BikeController.shared.addLog("Floating window audio setup failed: \(error.localizedDescription)")
        }
    }

    // MARK: Drawing

    func refresh(urgent: Bool) {
        updateAutoStart()
        guard isFloating || onScreen else { return }
        if urgent || Date().timeIntervalSince(lastDraw) >= 0.9 { draw(force: false) }
    }

    private func draw(force: Bool) {
        let state = LiveActivityManager.shared.makeState(bike: .shared, ride: .shared)
        let now = Date()
        // Unchanged stats are still redrawn now and then, in case iOS dropped the picture.
        guard force || state != lastState || now.timeIntervalSince(lastDraw) > 5 else { return }
        lastState = state
        lastDraw = now
        guard let frame = StatsFrame.sampleBuffer(for: state) else { return }
        if displayLayer.status == .failed || displayLayer.requiresFlushToResumeDecoding {
            displayLayer.flush()
        }
        displayLayer.enqueue(frame)
    }
}

// MARK: - Picture-in-picture callbacks

extension StatsWindow: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        isFloating = true
        draw(force: true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        isFloating = false
        BikeController.shared.addLog("Floating window closed")
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    failedToStartPictureInPictureWithError error: Error) {
        isFloating = false
        BikeController.shared.addLog("Floating window failed: \(error.localizedDescription)")
    }

    func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(true)
    }
}

extension StatsWindow: AVPictureInPictureSampleBufferPlaybackDelegate {
    // The stats are live, so play and pause do nothing. They don't touch the ride, because iOS can
    // also send a pause when another app starts playing.
    func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated { controller.invalidatePlaybackState() }
        }
    }

    func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool {
        false
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

    func pictureInPictureController(_ controller: AVPictureInPictureController, skipByInterval skipInterval: CMTime,
                                    completion completionHandler: @escaping () -> Void) {
        completionHandler()
    }
}

// MARK: - Frame

/// Draws the stats as one video frame. Text is large because the window is only about half a phone wide.
enum StatsFrame {
    static let width = 800
    static let height = 400

    static func sampleBuffer(for state: ZwiftlessActivityAttributes.ContentState) -> CMSampleBuffer? {
        var created: CVPixelBuffer?
        let attributes: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ]
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                            attributes as CFDictionary, &created)
        guard let buffer = created else { return nil }

        CVPixelBufferLockBaseAddress(buffer, [])
        if let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) {
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(context)
            draw(state)
            UIGraphicsPopContext()
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])

        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer,
                                                     formatDescriptionOut: &format)
        guard let format else { return nil }
        var timing = CMSampleTimingInfo(
            duration: .invalid,
            presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer,
                                                 formatDescription: format, sampleTiming: &timing,
                                                 sampleBufferOut: &sample)
        guard let sample else { return nil }
        if let list = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(list) > 0 {
            let entry = unsafeBitCast(CFArrayGetValueAtIndex(list, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                entry,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }
        return sample
    }

    private static func draw(_ state: ZwiftlessActivityAttributes.ContentState) {
        let dim = UIColor(white: 0.68, alpha: 1)
        UIColor(white: 0.07, alpha: 1).setFill()
        UIRectFill(CGRect(x: 0, y: 0, width: width, height: height))

        text("GEAR", in: CGRect(x: 30, y: 24, width: 230, height: 50), size: 40, color: dim, align: .center)
        text("\(state.gear)", in: CGRect(x: 30, y: 66, width: 230, height: 210), size: 190,
             weight: .bold, color: .systemOrange, align: .center)

        text("\(state.power) W", in: CGRect(x: 290, y: 24, width: 480, height: 140), size: 128,
             weight: .bold, color: .white)
        text("\(state.cadence) rpm", in: CGRect(x: 290, y: 184, width: 225, height: 76), size: 58, color: .white)
        text("\(state.speedValue) \(state.speedUnit)", in: CGRect(x: 530, y: 184, width: 240, height: 76),
             size: 58, color: .white, align: .right)

        if let progress = state.routeProgress {
            let track = CGRect(x: 30, y: 292, width: 740, height: 16)
            UIColor(white: 0.28, alpha: 1).setFill()
            UIBezierPath(roundedRect: track, cornerRadius: 8).fill()
            var done = track
            done.size.width = max(16, track.width * CGFloat(progress))
            UIColor.systemOrange.setFill()
            UIBezierPath(roundedRect: done, cornerRadius: 8).fill()
        }

        let bottom = CGRect(x: 30, y: 318, width: 740, height: 68)
        if !state.trainerConnected {
            text("Trainer disconnected", in: bottom, size: 50, color: .systemOrange, align: .center)
        } else if state.riding {
            let left = CGRect(x: 30, y: 318, width: 270, height: 68)
            let right = CGRect(x: 310, y: 318, width: 460, height: 68)
            text(state.paused ? "Paused" : state.elapsed, in: left, size: 50,
                 color: state.paused ? .systemOrange : .white)
            var detail = state.distance
            if let remaining = state.remaining {
                detail = String(format: "%+.1f%%", state.grade) + " · " + remaining
            }
            text(detail, in: right, size: 50, color: dim, align: .right)
        } else {
            text("Not recording", in: bottom, size: 50, color: dim, align: .center)
        }
    }

    /// Draws one line, vertically centred, shrinking it if it's too wide.
    private static func text(_ string: String, in rect: CGRect, size: CGFloat, weight: UIFont.Weight = .semibold,
                             color: UIColor, align: NSTextAlignment = .left) {
        func line(_ pointSize: CGFloat) -> NSAttributedString {
            NSAttributedString(string: string, attributes: [
                .font: UIFont.monospacedDigitSystemFont(ofSize: pointSize, weight: weight),
                .foregroundColor: color,
            ])
        }
        var attributed = line(size)
        var measured = attributed.size()
        if measured.width > rect.width {
            attributed = line(size * rect.width / measured.width * 0.98)
            measured = attributed.size()
        }
        var x = rect.minX
        if align == .center { x = rect.midX - measured.width / 2 }
        if align == .right { x = rect.maxX - measured.width }
        attributed.draw(at: CGPoint(x: x, y: rect.midY - measured.height / 2))
    }
}

// MARK: - Main screen card

/// Hosts the video layer. The system copies this view's picture into the floating window.
private struct StatsPreview: UIViewRepresentable {
    final class Host: UIView {
        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.sublayers?.forEach { $0.frame = bounds }
            CATransaction.commit()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { StatsWindow.shared.prepare() }
        }
    }

    func makeUIView(context: Context) -> Host {
        let host = Host()
        host.clipsToBounds = true
        host.layer.addSublayer(StatsWindow.shared.displayLayer)
        return host
    }

    func updateUIView(_ host: Host, context: Context) {}
}

struct FloatingStatsCard: View {
    @EnvironmentObject var floating: StatsWindow

    var body: some View {
        if floating.isSupported {
            HStack(spacing: 14) {
                StatsPreview()
                    .frame(width: 150, height: 75)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Floating stats").font(.headline)
                    Button {
                        if floating.isFloating { floating.stop() } else { floating.start() }
                    } label: {
                        Label(floating.isFloating ? "Close" : "Float",
                              systemImage: floating.isFloating ? "pip.exit" : "pip.enter")
                    }
                    .buttonStyle(.bordered)
                    .disabled(!floating.isFloating && !floating.isPossible)
                }
                Spacer(minLength: 0)
            }
            .padding()
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        }
    }
}
