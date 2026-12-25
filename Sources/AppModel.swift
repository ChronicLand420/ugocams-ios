import Foundation
import SwiftUI

struct Camera: Identifiable, Hashable {
    let id: String
    let name: String
}

/// Screens of the app (Dashboard is the root).
enum Route: Hashable {
    case group                 // all three cameras, like UGOHome's camera-group live view
    case single(String)        // one camera
}

/// Subset of the Mini's /status (frame ages are seconds since the last frame from each camera).
struct ServerStatus: Decodable {
    struct Cam: Decodable { let age_now_s: Double? }
    let status_file_age_s: Double?
    let cameras: [String: Cam]?
}

struct Liveness {
    let isLive: Bool
    let text: String
}

enum Theme {
    static let teal = Color(red: 61 / 255, green: 199 / 255, blue: 189 / 255)
    static let bar = Color(red: 27 / 255, green: 28 / 255, blue: 29 / 255)
    static let dashboard = Color(red: 247 / 255, green: 247 / 255, blue: 247 / 255)
    static let panPad = Color(red: 238 / 255, green: 238 / 255, blue: 240 / 255)
}

@MainActor
final class AppModel: ObservableObject {
    /// Order matches the UGOHome camera group: Bedroom, 3D printer, Living room.
    static let cameras = [
        Camera(id: "1009325243", name: "Bedroom"),
        Camera(id: "1009313837", name: "3D printer"),
        Camera(id: "1009315666", name: "Living room"),
    ]
    static func name(_ id: String) -> String { cameras.first { $0.id == id }?.name ?? id }

    /// The private viewer link from the Mini (with its token), entered on the phone only, never in the code.
    @Published var baseURLString: String {
        didSet { UserDefaults.standard.set(baseURLString, forKey: "baseURL") }
    }
    @Published var path: [Route] = []

    /// One player per camera; each has HD (720x1280) and SD (360x640) rotated streams and its own PiP.
    let players: [String: StreamPlayer]

    init() {
        baseURLString = UserDefaults.standard.string(forKey: "baseURL") ?? ""
        var p: [String: StreamPlayer] = [:]
        for c in Self.cameras {
            p[c.id] = StreamPlayer(stream: "rot_\(c.id)", aspect: 9.0 / 16.0, sdStream: "rot_sd_\(c.id)", audioID: c.id)
        }
        players = p
        // Launch argument "-openRoute group|single" (used by the simulator check) opens a live view directly.
        switch UserDefaults.standard.string(forKey: "openRoute") {
        case "group": path = [.group]
        case "single": path = [.single(Self.cameras[0].id)]
        default: break
        }
    }

    var baseURL: URL? {
        var s = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasSuffix("/cams") { s.removeLast(5) }
        while s.hasSuffix("/") { s.removeLast() }
        guard s.hasPrefix("http://") || s.hasPrefix("https://"), let u = URL(string: s) else { return nil }
        return u
    }

    func snapshotURL(_ id: String) -> URL? { baseURL?.appendingPathComponent("snap").appendingPathComponent(id) }

    // MARK: - Status polling

    @Published private(set) var server: ServerStatus?
    private var serverAt: Date = .distantPast
    private var pollTask: Task<Void, Never>?

    func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollOnce()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private func pollOnce() async {
        guard let base = baseURL else { return }
        var req = URLRequest(url: base.appendingPathComponent("status"))
        req.timeoutInterval = 4
        req.cachePolicy = .reloadIgnoringLocalCacheData
        guard let result = try? await URLSession.shared.data(for: req) else { return }
        let (data, resp) = result
        guard (resp as? HTTPURLResponse)?.statusCode == 200,
              let s = try? JSONDecoder().decode(ServerStatus.self, from: data) else { return }
        server = s
        serverAt = Date()
    }

    /// Mini-side reasons a camera is not live (empty = fine).
    func serverProblems(_ id: String) -> [String] {
        guard let s = server, Date().timeIntervalSince(serverAt) <= 6 else { return ["can't reach the Mini"] }
        if (s.status_file_age_s ?? 99) > 5 { return ["camera service down on the Mini"] }
        guard let age = s.cameras?[id]?.age_now_s else { return ["no picture from camera"] }
        return age > 3 ? ["camera stopped \(Int(age))s ago"] : []
    }

    /// Any doubt shows NOT LIVE, with the reason (two cameras watch a child: never show a stale picture as live).
    func liveness(of player: StreamPlayer, cameraID: String) -> Liveness {
        var why = serverProblems(cameraID)
        let last = player.view.renderer.lastFrameTime
        if last == 0 {
            why.append("waiting for picture")
        } else {
            let frozen = Date().timeIntervalSince1970 - last
            if frozen > 3 { why.append("picture frozen \(Int(frozen))s") }
        }
        return why.isEmpty ? Liveness(isLive: true, text: "LIVE")
                           : Liveness(isLive: false, text: "NOT LIVE · " + why.joined(separator: " · "))
    }

    // MARK: - Camera control

    /// Press-and-hold pan over ONVIF via the Mini: "left" / "right" starts moving, "stop" stops
    /// (the Mini also stops by itself after 6 s).
    func ptz(_ id: String, _ dir: String) {
        guard let base = baseURL,
              var comps = URLComponents(url: base.appendingPathComponent("ptzmove"), resolvingAgainstBaseURL: false)
        else { return }
        comps.queryItems = [URLQueryItem(name: "cam", value: id), URLQueryItem(name: "dir", value: dir)]
        guard let url = comps.url else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        Task { _ = try? await URLSession.shared.data(for: req) }
    }

    /// Listen to one camera at a time (like UGOHome): unmuting one mutes the others.
    func toggleSound(_ id: String) {
        guard let p = players[id] else { return }
        let turnOn = p.isMuted
        for (other, q) in players where other != id { q.setSound(on: false, base: nil) }
        p.setSound(on: turnOn, base: baseURL)
    }

    @Published private(set) var restarting = false

    /// Reconnect all cameras on the Mini (a few seconds), e.g. after a camera was unplugged.
    func restartFeeds() async -> String {
        guard !restarting else { return "Already reconnecting" }
        guard let base = baseURL else { return "no link" }
        restarting = true
        defer { restarting = false }
        var req = URLRequest(url: base.appendingPathComponent("restart"))
        req.httpMethod = "POST"
        req.timeoutInterval = 40
        guard let result = try? await URLSession.shared.data(for: req) else { return "Reconnect failed: no answer from the Mini" }
        let (data, resp) = result
        let text = String(data: data, encoding: .utf8) ?? ""
        if (resp as? HTTPURLResponse)?.statusCode == 200 {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            for p in players.values { p.stop() }
            connectVisible()
            return "Cameras reconnected"
        }
        return "Reconnect failed: " + text
    }

    // MARK: - Which streams run

    /// Group view: all three in SD. Single view: that camera in HD. Dashboard: none (stills only).
    /// A stream floating in PiP always keeps running.
    func connectVisible() {
        guard let base = baseURL else { return }
        let top = path.last
        for c in Self.cameras {
            guard let p = players[c.id] else { continue }
            switch top {
            case .group?:
                p.start(base: base)
            case .single(let id)? where id == c.id:
                p.start(base: base)
            default:
                if !p.isInPiP { p.stop() }
            }
        }
    }
}
