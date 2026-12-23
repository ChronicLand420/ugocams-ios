import Foundation
import WebRTC

enum SessionError: LocalizedError {
    case setup
    case signaling(Int)

    var errorDescription: String? {
        switch self {
        case .setup: return "WebRTC setup failed"
        case .signaling(let code): return "server answered \(code)"
        }
    }
}

/// One receive-only WebRTC connection to a go2rtc stream, signalled through the Mini's viewer
/// (POST <base>/webrtc?src=<stream> with the SDP offer; the answer comes back as the body).
final class WebRTCSession: NSObject {
    static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(),
                                        decoderFactory: RTCDefaultVideoDecoderFactory())
    }()

    var onState: ((RTCPeerConnectionState) -> Void)?

    private let renderer: RTCVideoRenderer
    private var pc: RTCPeerConnection?
    private var track: RTCVideoTrack?
    private let lock = NSLock()
    private var gatheringDone: CheckedContinuation<Void, Never>?

    init(renderer: RTCVideoRenderer) {
        self.renderer = renderer
    }

    func start(base: URL, stream: String) async throws {
        let config = RTCConfiguration()
        config.iceServers = []                       // Tailscale only: no STUN/TURN servers
        config.sdpSemantics = .unifiedPlan
        config.continualGatheringPolicy = .gatherOnce
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let pc = Self.factory.peerConnection(with: config, constraints: constraints, delegate: self) else {
            throw SessionError.setup
        }
        self.pc = pc
        let tinit = RTCRtpTransceiverInit()
        tinit.direction = .recvOnly
        _ = pc.addTransceiver(of: .video, init: tinit)

        let offer: RTCSessionDescription = try await withCheckedThrowingContinuation { cont in
            pc.offer(for: constraints) { sdp, err in
                if let sdp { cont.resume(returning: sdp) } else { cont.resume(throwing: err ?? SessionError.setup) }
            }
        }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            pc.setLocalDescription(offer) { err in
                if let err { cont.resume(throwing: err) } else { cont.resume() }
            }
        }
        await waitForGathering(timeout: 2.0)
        guard let local = pc.localDescription?.sdp else { throw SessionError.setup }

        var comps = URLComponents(url: base.appendingPathComponent("webrtc"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "src", value: stream)]
        var req = URLRequest(url: comps.url!)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("application/sdp", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(local.utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard (200...299).contains(code), let answer = String(data: data, encoding: .utf8) else {
            throw SessionError.signaling(code)
        }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            pc.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: answer)) { err in
                if let err { cont.resume(throwing: err) } else { cont.resume() }
            }
        }
    }

    func close() {
        if let t = track { t.remove(renderer) }
        track = nil
        pc?.close()
        pc = nil
        finishGathering()
    }

    private func waitForGathering(timeout: Double) async {
        if pc?.iceGatheringState == .complete { return }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            lock.lock(); gatheringDone = cont; lock.unlock()
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
                self?.finishGathering()
            }
        }
    }

    private func finishGathering() {
        lock.lock()
        let c = gatheringDone
        gatheringDone = nil
        lock.unlock()
        c?.resume()
    }

    private func attach(_ t: RTCVideoTrack?) {
        guard let t, track == nil else { return }
        track = t
        t.add(renderer)
    }
}

extension WebRTCSession: RTCPeerConnectionDelegate {
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {
        attach(stream.videoTracks.first)
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {
        if newState == .complete { finishGathering() }
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCPeerConnectionState) {
        onState?(newState)
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver,
                        streams mediaStreams: [RTCMediaStream]) {
        attach(rtpReceiver.track as? RTCVideoTrack)
    }
}
