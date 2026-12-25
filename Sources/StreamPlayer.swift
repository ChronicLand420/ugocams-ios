import AVKit
import UIKit
import WebRTC

/// One camera (or the combined view): owns its display view, its WebRTC session and its PiP controller.
@MainActor
final class StreamPlayer: NSObject, ObservableObject {
    private let hdStream: String
    private let sdStream: String?
    /// HD (720x1280) or SD (360x640) rotated stream from the Mini; windows pick this per size or by hand.
    @Published private(set) var isHD = true
    var stream: String { (isHD || sdStream == nil) ? hdStream : (sdStream ?? hdStream) }
    var hasSD: Bool { sdStream != nil }
    let aspect: CGFloat                       // width / height of the stream
    let view = SampleBufferView(frame: .zero)

    @Published private(set) var status = "idle"
    @Published private(set) var isInPiP = false
    @Published private(set) var isMuted = true

    /// Camera id whose sound can be played (listening only; the app has no microphone).
    let audioID: String?
    private let audio = AudioStreamPlayer()

    /// Live sound status (nil while muted).
    var soundStatus: String? { isMuted ? nil : audio.statusText }

    /// Sound is off by default; one tap turns it on.
    func setSound(on: Bool, base: URL?) {
        guard let audioID else { return }
        if on, isMuted, let base {
            audio.start(url: base.appendingPathComponent("audio").appendingPathComponent(audioID))
            isMuted = false
        } else if !on, !isMuted {
            audio.stop()
            isMuted = true
        }
    }

    private var session: WebRTCSession?
    private var base: URL?
    private var pip: AVPictureInPictureController?
    private var retryTask: Task<Void, Never>?

    init(stream: String, aspect: CGFloat, sdStream: String? = nil, audioID: String? = nil) {
        self.hdStream = stream
        self.sdStream = sdStream
        self.aspect = aspect
        self.audioID = audioID
        super.init()
        let source = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: view.displayLayer,
                                                                playbackDelegate: self)
        let controller = AVPictureInPictureController(contentSource: source)
        controller.requiresLinearPlayback = true
        controller.delegate = self
        pip = controller
    }

    func start(base: URL) {
        if session != nil && self.base == base { return }
        stop()
        self.base = base
        let s = WebRTCSession(renderer: view.renderer)
        session = s
        status = "connecting"
        s.onState = { [weak self] state in
            Task { @MainActor in self?.handle(state, from: s) }
        }
        Task {
            do {
                try await s.start(base: base, stream: stream)
            } catch {
                if self.session === s {
                    self.status = "error: \(error.localizedDescription)"
                    self.scheduleRetry()
                }
            }
        }
    }

    func stop() {
        retryTask?.cancel()
        retryTask = nil
        session?.close()
        session = nil
        if !isInPiP { status = "idle" }
        setSound(on: false, base: nil)          // leaving the camera also stops its sound
    }

    /// Switch between the HD and SD stream; reconnects only when the choice actually changes.
    func setQuality(hd: Bool, base: URL?) {
        guard hasSD, hd != isHD else { return }
        isHD = hd
        guard session != nil, let b = base ?? self.base else { return }
        session?.close()
        session = nil
        start(base: b)
    }

    func togglePiP() {
        guard let pip, AVPictureInPictureController.isPictureInPictureSupported() else {
            status = "PiP not supported"
            return
        }
        if pip.isPictureInPictureActive {
            pip.stopPictureInPicture()
        } else {
            pip.startPictureInPicture()
        }
    }

    private func handle(_ state: RTCPeerConnectionState, from s: WebRTCSession) {
        guard session === s else { return }
        switch state {
        case .connected:
            status = "live"
        case .failed, .disconnected, .closed:
            status = "reconnecting"
            scheduleRetry()
        default:
            break
        }
    }

    private func scheduleRetry() {
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self, !Task.isCancelled, let base = self.base else { return }
            self.session?.close()
            self.session = nil
            self.start(base: base)
        }
    }
}

extension StreamPlayer: AVPictureInPictureSampleBufferPlaybackDelegate {
    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                                setPlaying playing: Bool) {}

    nonisolated func pictureInPictureControllerTimeRangeForPlayback(
        _ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)   // live stream
    }

    nonisolated func pictureInPictureControllerIsPlaybackPaused(
        _ pictureInPictureController: AVPictureInPictureController) -> Bool { false }

    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                                didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                                skipByInterval skipInterval: CMTime,
                                                completion completionHandler: @escaping () -> Void) {
        completionHandler()
    }
}

extension StreamPlayer: AVPictureInPictureControllerDelegate {
    nonisolated func pictureInPictureControllerDidStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in self.isInPiP = true }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in self.isInPiP = false }
    }

    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                                failedToStartPictureInPictureWithError error: Error) {
        Task { @MainActor in self.status = "PiP failed: \(error.localizedDescription)" }
    }
}
