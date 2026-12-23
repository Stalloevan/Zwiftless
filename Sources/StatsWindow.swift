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
    /// The app is in front and in use.
    private var isFrontmost = false
    private var openedForLeaving = false
    /// Drives the window's timeline. iOS greys out the skip buttons unless there's a normal timeline.
    private var timebase: CMTimebase?
    private var lastState: ZwiftlessActivityAttributes.ContentState?
    private var lastDraw = Date.distantPast

    private var autoEnabled: Bool {
        UserDefaults.standard.object(forKey: Self.autoKey) as? Bool ?? true
    }

    private override init() {
        super.init()
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor.black.cgColor
        CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault, sourceClock: CMClockGetHostTimeClock(),
                                        timebaseOut: &timebase)
        if UserDefaults.standard.bool(forKey: "notb") { timebase = nil }
        if let timebase {
            CMTimebaseSetTime(timebase, time: CMTime(value: 0, timescale: 600))
            CMTimebaseSetRate(timebase, rate: 1)
            displayLayer.controlTimebase = timebase
        }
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
            isFrontmost = true
            activateAudio()
            draw(force: true)
            // Back in Zwiftless, so the floating copy isn't needed.
            if openedForLeaving { stop() }
        case .inactive:
            // On the way out of the app. This is the last moment iOS accepts a request to open the window,
            // so ask now as well as relying on its own automatic start.
            if isFrontmost { openForLeaving() }
            isFrontmost = false
        case .background:
            isFrontmost = false
            onScreen = false
            openedForLeaving = true
        @unknown default:
            break
        }
        updateAutoStart()
    }

    private func openForLeaving() {
        guard autoEnabled, RideTracker.shared.state != .idle, !isFloating, let pip else { return }
        openedForLeaving = true
        draw(force: true)
        MainActor.assumeIsolated {
            if pip.isPictureInPicturePossible { pip.startPictureInPicture() }
        }
    }

    func start() {
        guard let pip else { return }
        openedForLeaving = false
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

    private var currentTime: CMTime {
        timebase.map { CMTimebaseGetTime($0) } ?? CMClockGetTime(CMClockGetHostTimeClock())
    }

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
        guard let frame = StatsFrame.sampleBuffer(for: state, at: currentTime) else { return }
        if displayLayer.status == .failed || displayLayer.requiresFlushToResumeDecoding {
            displayLayer.flush()
        }
        displayLayer.enqueue(frame)
        let line = "\(Date()) floating=\(isFloating) status=\(displayLayer.status.rawValue) err=\(String(describing: displayLayer.error)) flush=\(displayLayer.requiresFlushToResumeDecoding) ready=\(displayLayer.isReadyForMoreMediaData) frame=\(displayLayer.frame) t=\(currentTime.seconds) state=\(UIApplication.shared.applicationState.rawValue)\n"
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("pip.txt")
        let old = (try? String(contentsOf: url)) ?? ""
        try? (old + line).write(to: url, atomically: true, encoding: .utf8)
    }
}

// MARK: - Picture-in-picture callbacks

extension StatsWindow: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        isFloating = true
        draw(force: true)
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        BikeController.shared.addLog("Floating window opened")
        // Came straight back (Control Center, say) before it had finished opening.
        if openedForLeaving && isFrontmost { stop() }
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        isFloating = false
        openedForLeaving = false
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
        // A day-long timeline with "now" always in the middle, so both skip buttons stay available.
        let half = CMTime(value: 12 * 3600, timescale: 1)
        return CMTimeRange(start: CMTimeSubtract(currentTime, half), duration: CMTimeAdd(half, half))
    }

    func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool {
        false
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

    func pictureInPictureController(_ controller: AVPictureInPictureController, skipByInterval skipInterval: CMTime,
                                    completion completionHandler: @escaping () -> Void) {
        // Forward shifts harder, back shifts easier. This goes straight to the trainer, no Click needed.
        let direction: Shift = skipInterval.seconds >= 0 ? .up : .down
        DispatchQueue.main.async {
            BikeController.shared.shift(direction)
            completionHandler()
        }
    }
}

// MARK: - Frame

/// Draws the stats as one video frame. Text is large because the window is only about half a phone wide.
enum StatsFrame {
    static let width = 800
    static let height = 450

    static func sampleBuffer(for state: ZwiftlessActivityAttributes.ContentState, at time: CMTime) -> CMSampleBuffer? {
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
            presentationTimeStamp: time,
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

    private static let orange = UIColor(Brand.orange)
    private static let deep = UIColor(Brand.deep)

    private static func pill(_ rect: CGRect, radius: CGFloat, color: UIColor) {
        color.setFill()
        UIBezierPath(roundedRect: rect, cornerRadius: radius).fill()
    }

    private static func draw(_ state: ZwiftlessActivityAttributes.ContentState) {
        let dim = UIColor(white: 0.68, alpha: 1)
        UIColor(white: 0.07, alpha: 1).setFill()
        UIRectFill(CGRect(x: 0, y: 0, width: width, height: height))

        text("GEAR", in: CGRect(x: 30, y: 16, width: 230, height: 46), size: 38, color: dim, align: .center)
        text("\(state.gear)", in: CGRect(x: 30, y: 54, width: 230, height: 190), size: 178,
             weight: .bold, color: orange, align: .center)
        text("\(state.power) W", in: CGRect(x: 290, y: 18, width: 480, height: 130), size: 124,
             weight: .bold, color: .white)
        text("\(state.cadence) rpm", in: CGRect(x: 290, y: 160, width: 225, height: 72), size: 56, color: .white)
        text("\(state.speedValue) \(state.speedUnit)", in: CGRect(x: 530, y: 160, width: 240, height: 72),
             size: 56, color: .white, align: .right)

        // Middle band: the hill now and the next change, or the ride so far.
        let band = CGRect(x: 24, y: 256, width: 752, height: 92)
        if !state.trainerConnected {
            pill(band, radius: 20, color: deep)
            text("Trainer disconnected", in: band.insetBy(dx: 20, dy: 0), size: 56, color: .white, align: .center)
        } else if let nextGrade = state.nextGrade, let nextIn = state.nextIn {
            let soon = state.nextSoon ?? false
            text(Brand.grade(state.grade), in: CGRect(x: 30, y: 256, width: 190, height: 92), size: 56, color: .white)
            let next = CGRect(x: 236, y: 256, width: 540, height: 92)
            pill(next, radius: 20, color: soon ? deep : UIColor(white: 0.2, alpha: 1))
            let arrow = (state.nextHarder ?? true) ? "▲ " : "▼ "
            text(arrow + Brand.grade(nextGrade) + " in " + nextIn, in: next.insetBy(dx: 18, dy: 0), size: 56,
                 weight: .bold, color: soon ? .white : orange, align: .center)
        } else if state.routeProgress != nil {
            text(Brand.grade(state.grade), in: CGRect(x: 30, y: 256, width: 190, height: 92), size: 56, color: .white)
            text("Steady to the finish", in: CGRect(x: 236, y: 256, width: 534, height: 92), size: 52, color: dim, align: .right)
        } else {
            pill(band, radius: 20, color: UIColor(white: 0.2, alpha: 1))
            text(state.grade == 0 ? "Flat road" : Brand.grade(state.grade) + " hill", in: band.insetBy(dx: 20, dy: 0),
                 size: 56, color: orange, align: .center)
        }

        if let progress = state.routeProgress {
            let track = CGRect(x: 30, y: 362, width: 740, height: 14)
            pill(track, radius: 7, color: UIColor(white: 0.28, alpha: 1))
            var done = track
            done.size.width = max(14, track.width * CGFloat(progress))
            pill(done, radius: 7, color: orange)
        }

        let bottom = CGRect(x: 30, y: 380, width: 740, height: 62)
        if state.riding {
            text(state.paused ? "Paused" : state.elapsed, in: CGRect(x: 30, y: 380, width: 350, height: 62), size: 46,
                 color: state.paused ? orange : .white)
            text(state.remaining ?? state.distance, in: CGRect(x: 390, y: 380, width: 380, height: 62), size: 46,
                 color: dim, align: .right)
        } else {
            text("Not recording", in: bottom, size: 46, color: dim, align: .center)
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

// MARK: - Source view

/// Hosts the video layer. The system copies this view's picture into the floating window.
struct StatsSource: UIViewRepresentable {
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
        host.isUserInteractionEnabled = false
        host.layer.addSublayer(StatsWindow.shared.displayLayer)
        return host
    }

    func updateUIView(_ host: Host, context: Context) {}
}
