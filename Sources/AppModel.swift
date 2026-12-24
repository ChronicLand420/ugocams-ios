import Foundation
import SwiftUI

struct Camera: Identifiable, Hashable {
    let id: String
    let name: String
    /// Rotated (90 degrees left) stream from go2rtc on the Mini, so the app needs no rotation of its own.
    var stream: String { "rot_\(id)" }
}

/// Subset of the Mini's /status (frame ages are seconds since the last frame from each camera).
struct ServerStatus: Decodable {
    struct Cam: Decodable { let age_now_s: Double? }
    let needs_login: Bool?
    let attached: Bool?
    let status_file_age_s: Double?
    let cameras: [String: Cam]?
}

struct Liveness {
    let isLive: Bool
    let text: String
}

@MainActor
final class AppModel: ObservableObject {
    static let cameras = [
        Camera(id: "1009325243", name: "Bedroom"),
        Camera(id: "1009315666", name: "Living room"),
        Camera(id: "1009313837", name: "3D printer"),
    ]

    /// The private viewer link from the Mini (with its token), entered on the phone only, never in the code.
    @Published var baseURLString: String {
        didSet { UserDefaults.standard.set(baseURLString, forKey: "baseURL") }
    }
    @Published var showAllInOne = false

    let players: [String: StreamPlayer]
    let allPlayer: StreamPlayer

    init() {
        baseURLString = UserDefaults.standard.string(forKey: "baseURL") ?? ""
        // Launch argument "-showAllInOne YES" (used by the simulator check) opens the combined view.
        showAllInOne = UserDefaults.standard.bool(forKey: "showAllInOne")
        var p: [String: StreamPlayer] = [:]
        for c in Self.cameras {
            p[c.id] = StreamPlayer(stream: c.stream, aspect: 9.0 / 16.0, audioID: c.id, sdStream: "rot_sd_\(c.id)")
        }
        players = p
        allPlayer = StreamPlayer(stream: "all3", aspect: 1620.0 / 960.0)
    }

    var baseURL: URL? {
        var s = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasSuffix("/cams") { s.removeLast(5) }
        while s.hasSuffix("/") { s.removeLast() }
        guard s.hasPrefix("http://") || s.hasPrefix("https://"), let u = URL(string: s) else { return nil }
        return u
    }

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

    /// Same rules as the web grid: any doubt shows NOT LIVE, with the reason.
    func liveness(of player: StreamPlayer, cameraIDs: [String]) -> Liveness {
        var why: [String] = []
        if Date().timeIntervalSince(serverAt) > 6 || server == nil {
            why.append("can't reach the Mini")
        } else if let s = server {
            if s.needs_login == true {
                why.append("UGOHome signed out")
            } else if s.attached != true || (s.status_file_age_s ?? 99) > 5 {
                why.append("camera bridge down")
            }
            for id in cameraIDs {
                let name = Self.cameras.first { $0.id == id }?.name ?? id
                let prefix = cameraIDs.count > 1 ? "\(name): " : ""
                if let age = s.cameras?[id]?.age_now_s {
                    if age > 3 { why.append("\(prefix)camera stopped \(Int(age))s ago") }
                } else {
                    why.append("\(prefix)no frames from camera")
                }
            }
        }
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

    /// Pan a camera left/right (drives the UGOHome app's own Pan-Tilt control on the Mini). Returns a short result.
    func pan(cameraID: String, right: Bool) async -> String {
        guard let base = baseURL,
              var comps = URLComponents(url: base.appendingPathComponent("ptz"), resolvingAgainstBaseURL: false)
        else { return "no link" }
        comps.queryItems = [URLQueryItem(name: "cam", value: cameraID),
                            URLQueryItem(name: "dir", value: right ? "right" : "left"),
                            URLQueryItem(name: "ms", value: "700")]
        guard let url = comps.url else { return "bad link" }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        guard let result = try? await URLSession.shared.data(for: req) else { return "pan failed" }
        let (data, resp) = result
        let ok = (resp as? HTTPURLResponse)?.statusCode == 200
        return ok ? "panned" : "pan failed: " + (String(data: data, encoding: .utf8) ?? "")
    }

    /// Change night vision on a camera (pauses all feeds ~1 minute while the Mini drives the camera's settings).
    /// setting: "mode=bw", "mode=color", "ir=on" or "ir=off".
    func nightVision(cameraID: String, setting: String) async -> String {
        guard let base = baseURL,
              var comps = URLComponents(url: base.appendingPathComponent("nightvision"), resolvingAgainstBaseURL: false)
        else { return "no link" }
        let parts = setting.split(separator: "=").map(String.init)
        guard parts.count == 2 else { return "bad setting" }
        comps.queryItems = [URLQueryItem(name: "cam", value: cameraID), URLQueryItem(name: parts[0], value: parts[1])]
        guard let url = comps.url else { return "bad link" }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 150
        guard let result = try? await URLSession.shared.data(for: req) else { return "Night vision: no answer from the Mini" }
        let (data, resp) = result
        let ok = (resp as? HTTPURLResponse)?.statusCode == 200
        var bits: [String] = []
        if let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let m = j["mode"] as? String { bits.append("mode " + (m == "bw" ? "Black & White" : "Colour")) }
            if let i = j["ir"] as? String { bits.append("IR light " + i.uppercased()) }
            if let e = j["error"] as? String { bits.append(e) }
            if let e = j["ir_error"] as? String { bits.append(e) }
        }
        return (ok ? "Night vision now: " : "Night vision change failed: ") + bits.joined(separator: " · ")
    }

    @Published private(set) var restarting = false

    /// Restart the camera group on the Mini, for a camera that was offline and is back. Pauses all feeds briefly.
    func restartFeeds() async -> String {
        guard !restarting else { return "A restart is already running" }
        guard let base = baseURL else { return "no link" }
        restarting = true
        defer { restarting = false }
        var req = URLRequest(url: base.appendingPathComponent("restart"))
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        guard let result = try? await URLSession.shared.data(for: req) else { return "Restart failed: no answer from the Mini" }
        let (data, resp) = result
        let text = String(data: data, encoding: .utf8) ?? ""
        return (resp as? HTTPURLResponse)?.statusCode == 200 ? "Feeds restarted: " + text : "Restart failed: " + text
    }

    /// Connect what is on screen; stop the rest (except a stream that is floating in PiP).
    func connectVisible() {
        guard let base = baseURL else { return }
        if showAllInOne {
            allPlayer.start(base: base)
            for p in players.values where !p.isInPiP { p.stop() }
        } else {
            for p in players.values { p.start(base: base) }
            if !allPlayer.isInPiP { allPlayer.stop() }
        }
    }
}
