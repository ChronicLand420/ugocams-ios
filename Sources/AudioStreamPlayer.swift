import AVFoundation

/// Plays one camera's live sound: raw G.711 A-law (8 kHz mono) streamed from the Mini's
/// `<link>/audio/<camera id>`, decoded here and played through AVAudioEngine with ~0.25 s of buffer.
/// Uses the app's .playback audio session, so it keeps working in picture-in-picture and in the
/// background, and needs no microphone permission.
final class AudioStreamPlayer: NSObject, URLSessionDataDelegate {
    private static let engine = AVAudioEngine()
    private static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 8000,
                                              channels: 1, interleaved: false)!

    /// G.711 A-law to linear, scaled to -1...1.
    private static let alaw: [Float] = (0..<256).map { i -> Float in
        let a = UInt8(i) ^ 0x55
        var t = Int(a & 0x0F) << 4
        let seg = Int((a & 0x70) >> 4)
        switch seg {
        case 0: t += 8
        case 1: t += 0x108
        default: t = (t + 0x108) << (seg - 1)
        }
        return Float((a & 0x80) != 0 ? t : -t) / 32768.0
    }

    private let lock = NSLock()
    private var samples: [Float] = []
    private var received = 0
    /// Gain for quiet rooms (room audio from these cameras is around -40 dB).
    private let gain: Float = 4.0
    private(set) var lastError: String?

    /// Short status for the tile: bytes received so far, engine state, last error.
    var statusText: String {
        lock.lock(); let kb = received / 1024; lock.unlock()
        if let e = lastError { return "sound error: \(e)" }
        return "sound: \(kb) KB received, engine \(Self.engine.isRunning ? "running" : "stopped")"
    }
    private var node: AVAudioSourceNode?
    private var task: URLSessionDataTask?
    private var url: URL?
    private var wanted = false
    private lazy var session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)

    func start(url: URL) {
        self.url = url
        wanted = true
        if node == nil {
            let n = AVAudioSourceNode(format: Self.format) { [weak self] _, _, frameCount, abl -> OSStatus in
                let list = UnsafeMutableAudioBufferListPointer(abl)
                guard let out = list.first?.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
                let count = Int(frameCount)
                if let self {
                    self.fill(out, count)
                } else {
                    for i in 0..<count { out[i] = 0 }
                }
                return noErr
            }
            Self.engine.attach(n)
            Self.engine.connect(n, to: Self.engine.mainMixerNode, format: Self.format)
            node = n
        }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try AVAudioSession.sharedInstance().setActive(true)
            if !Self.engine.isRunning { try Self.engine.start() }
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
        connect()
    }

    func stop() {
        wanted = false
        task?.cancel()
        task = nil
        if let n = node {
            Self.engine.detach(n)
            node = nil
        }
        lock.lock(); samples.removeAll(); lock.unlock()
    }

    private func connect() {
        guard wanted, let url else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        let t = session.dataTask(with: req)
        task = t
        t.resume()
    }

    private func fill(_ out: UnsafeMutablePointer<Float>, _ count: Int) {
        lock.lock()
        let n = min(count, samples.count)
        for i in 0..<n { out[i] = samples[i] }
        if n > 0 { samples.removeFirst(n) }
        lock.unlock()
        if n < count { for i in n..<count { out[i] = 0 } }
    }

    // MARK: URLSessionDataDelegate

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let g = gain
        let decoded = data.map { max(-1, min(1, Self.alaw[Int($0)] * g)) }
        lock.lock()
        received += data.count
        samples.append(contentsOf: decoded)
        if samples.count > 4000 {                 // keep latency low: drop to ~0.25 s if we fall behind
            samples.removeFirst(samples.count - 2000)
        }
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error, (error as NSError).code != NSURLErrorCancelled { lastError = error.localizedDescription }
        guard wanted, task === self.task else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.connect() }
    }
}
