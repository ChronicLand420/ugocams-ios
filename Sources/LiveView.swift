import SwiftUI
import UIKit

/// Live view in the style of UGOHome's player screen: black header with the camera name, date/time line,
/// video (three tiles for the group, one large picture for a single camera), a control row, the dark
/// function bar and the Pan-Tilt panel.
struct LiveView: View {
    @EnvironmentObject var model: AppModel
    let route: Route

    @State private var selected = AppModel.cameras[0].id
    @State private var panOpen = true
    @State private var fullscreen: String?
    @State private var note = ""
    @State private var holdTask: Task<Void, Never>?

    private var isGroup: Bool { if case .group = route { return true } else { return false } }
    private var shownIDs: [String] {
        if case .single(let id) = route { return [id] }
        return AppModel.cameras.map(\.id)
    }
    private var selectedPlayer: StreamPlayer? { model.players[selected] }

    var body: some View {
        VStack(spacing: 0) {
            header
            infoLine
            NotLiveBanner(ids: shownIDs)
            video.id(fullscreen == nil)          // re-attach the video after full screen closes
            if let p = selectedPlayer {
                Observe(player: p) {
                    controlRow
                    if !p.isMuted {
                        TimelineView(.periodic(from: .now, by: 1.0)) { _ in
                            Text("🔊 " + (p.soundStatus ?? "")).font(.caption2).foregroundColor(Color(white: 0.6))
                                .lineLimit(1).padding(.bottom, 6)
                        }
                    }
                    functionBar
                }
            }
            bottomPanel
        }
        .background(Color.black.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .preferredColorScheme(.dark)
        .onAppear {
            if case .single(let id) = route { selected = id }
            // Small group tiles use the SD stream, a single camera uses HD (the badge switches by hand).
            for id in shownIDs { model.players[id]?.setQuality(hd: !isGroup, base: model.baseURL) }
        }
        .onDisappear { stopPan() }
        .fullScreenCover(isPresented: Binding(get: { fullscreen != nil }, set: { if !$0 { fullscreen = nil } })) {
            if let id = fullscreen, let p = model.players[id] {
                FullscreenView(cameraID: id, player: p) { fullscreen = nil }
            }
        }
    }

    // MARK: header + info line

    private var header: some View {
        ZStack {
            Text(AppModel.name(selected)).font(.system(size: 20, weight: .semibold)).foregroundColor(.white)
            HStack {
                Button { if !model.path.isEmpty { model.path.removeLast() } } label: {
                    Image(systemName: "chevron.left").font(.system(size: 20, weight: .semibold))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Back")
                Spacer()
                Button {
                    note = "Reconnecting cameras…"
                    Task { note = await model.restartFeeds() }
                } label: {
                    Image(systemName: model.restarting ? "hourglass" : "arrow.clockwise")
                        .font(.system(size: 19, weight: .semibold)).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Reconnect cameras")
            }
            .foregroundColor(.white)
        }
        .padding(.horizontal, 8)
    }

    private var infoLine: some View {
        TimelineView(.periodic(from: .now, by: 1.0)) { ctx in
            HStack {
                Text(Self.clock.string(from: ctx.date)).font(.system(size: 13)).foregroundColor(Color(white: 0.6))
                Spacer()
                if let p = selectedPlayer {
                    let live = model.liveness(of: p, cameraID: selected).isLive
                    HStack(spacing: 5) {
                        Circle().fill(live ? Theme.teal : .red).frame(width: 7, height: 7)
                        Text(live ? "LIVE" : "NOT LIVE").font(.system(size: 12, weight: .bold))
                            .foregroundColor(live ? Theme.teal : .red)
                        Text(p.isHD ? "HD" : "SD").font(.system(size: 12)).foregroundColor(Color(white: 0.6))
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }
    }

    static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    // MARK: video

    @ViewBuilder private var video: some View {
        if isGroup {
            HStack(spacing: 2) {
                ForEach(AppModel.cameras) { cam in
                    if let p = model.players[cam.id] {
                        LiveTile(cameraID: cam.id, player: p, selected: selected == cam.id)
                            .onTapGesture(count: 2) { model.path[model.path.count - 1] = .single(cam.id) }
                            .onTapGesture { selected = cam.id }
                    }
                }
            }
        } else if let p = selectedPlayer {
            LiveTile(cameraID: selected, player: p, selected: false, showLabel: false)
                .frame(maxHeight: 430)
                .frame(maxWidth: .infinity)
                .background(Color.black)
                .onTapGesture(count: 2) { fullscreen = selected }
        }
        if !note.isEmpty {
            Text(note).font(.caption).foregroundColor(.orange).padding(.top, 4)
                .onTapGesture { note = "" }
        }
    }

    // MARK: control row (layout / quality / PiP / full screen)

    private var controlRow: some View {
        HStack {
            ctrl(isGroup ? "square" : "square.grid.2x2", label: isGroup ? "Single camera" : "All cameras") {
                model.path[model.path.count - 1] = isGroup ? .single(selected) : .group
            }
            ctrl(selectedPlayer?.isMuted == false ? "speaker.wave.2" : "speaker.slash",
                 label: selectedPlayer?.isMuted == false ? "Mute" : "Listen") { model.toggleSound(selected) }
            ctrlQuality
            ctrl(selectedPlayer?.isInPiP == true ? "pip.exit" : "pip.enter", label: "Picture in picture") {
                selectedPlayer?.togglePiP()
            }
            ctrl("viewfinder", label: "Full screen") { fullscreen = selected }
        }
        .padding(.vertical, 14)
    }

    private func ctrl(_ symbol: String, label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 22)).foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: 32)
        }
        .accessibilityLabel(label)
    }

    private var ctrlQuality: some View {
        Button {
            if let p = selectedPlayer { p.setQuality(hd: !p.isHD, base: model.baseURL) }
        } label: {
            Text(selectedPlayer?.isHD == true ? "HD" : "SD")
                .font(.system(size: 13, weight: .bold)).foregroundColor(.white)
                .frame(width: 38, height: 26)
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.white, lineWidth: 1.6))
                .frame(maxWidth: .infinity, minHeight: 32)
        }
        .accessibilityLabel("Switch HD / SD")
    }

    // MARK: function bar

    private var functionBar: some View {
        HStack {
            fn("arrow.up.and.down.and.arrow.left.and.right", "Pan-Tilt", active: panOpen) { panOpen.toggle() }
            fn("pip.enter", "PiP", active: selectedPlayer?.isInPiP == true) { selectedPlayer?.togglePiP() }
            fn("tv", selectedPlayer?.isHD == true ? "HD" : "SD", active: false) {
                if let p = selectedPlayer { p.setQuality(hd: !p.isHD, base: model.baseURL) }
            }
            fn("arrow.triangle.2.circlepath", "Reconnect", active: false) {
                note = "Reconnecting cameras…"
                Task { note = await model.restartFeeds() }
            }
        }
        .padding(.vertical, 12)
        .background(Theme.bar)
    }

    private func fn(_ symbol: String, _ label: String, active: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 24))
                Text(label).font(.system(size: 13))
            }
            .foregroundColor(active ? Theme.teal : .white)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: Pan-Tilt panel

    @ViewBuilder private var bottomPanel: some View {
        VStack(spacing: 0) {
            if panOpen {
                ZStack {
                    Text("Pan-Tilt").font(.system(size: 17, weight: .semibold)).foregroundColor(.black)
                    HStack {
                        Button { panOpen = false } label: {
                            Image(systemName: "chevron.down").font(.system(size: 18, weight: .semibold))
                                .foregroundColor(.black).frame(width: 44, height: 44)
                        }
                        Spacer()
                    }
                }
                .padding(.horizontal, 8)
                Text(isGroup ? AppModel.name(selected) : " ").font(.caption).foregroundColor(Theme.teal)
                PanTiltPad { dir in pan(dir) }
                    .padding(.vertical, 10)
                Spacer(minLength: 0)
            } else {
                Spacer()
                Text(isGroup ? "Tap a camera to select it · double-tap to open it" : "Double-tap the picture for full screen")
                    .font(.footnote).foregroundColor(.secondary)
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white.ignoresSafeArea(edges: .bottom))
    }

    /// Press-and-hold: start moving, repeat every 4 s while held (the Mini stops on its own after 6 s), stop on release.
    private func pan(_ dir: String) {
        holdTask?.cancel()
        holdTask = nil
        let cam = selected
        model.ptz(cam, dir)
        guard dir != "stop" else { return }
        holdTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if Task.isCancelled { break }
                model.ptz(cam, dir)
            }
        }
    }

    private func stopPan() {
        if holdTask != nil { pan("stop") }
    }
}

/// One video tile: teal camera name on top, teal border when selected, red NOT LIVE strip at the bottom.
struct LiveTile: View {
    @EnvironmentObject var model: AppModel
    let cameraID: String
    @ObservedObject var player: StreamPlayer
    let selected: Bool
    var showLabel = true

    var body: some View {
        PlayerSurface(player: player)
            .aspectRatio(9.0 / 16.0, contentMode: .fit)
            .overlay(alignment: .top) {
                if showLabel {
                    Text(AppModel.name(cameraID)).font(.system(size: 13)).foregroundColor(Theme.teal)
                        .shadow(color: .black, radius: 2).padding(.top, 6)
                }
            }
            .overlay(alignment: .bottom) {
                TimelineView(.periodic(from: .now, by: 1.0)) { _ in
                    let live = model.liveness(of: player, cameraID: cameraID)
                    if !live.isLive {
                        Text("NOT LIVE").font(.system(size: 11, weight: .bold)).foregroundColor(.white)
                            .frame(maxWidth: .infinity).padding(.vertical, 3).background(Color.red.opacity(0.9))
                    }
                }
            }
            .overlay {
                if player.isInPiP {
                    ZStack {
                        Color.black.opacity(0.7)
                        Label("Playing in PiP", systemImage: "pip").font(.caption).foregroundColor(.white)
                    }
                }
            }
            .overlay(Rectangle().stroke(selected ? Theme.teal : .clear, lineWidth: 2.5))
            .contentShape(Rectangle())
    }
}

/// Red warning under the header while any camera on screen is not live, with the reasons.
struct NotLiveBanner: View {
    @EnvironmentObject var model: AppModel
    let ids: [String]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0)) { _ in
            let bad = ids.compactMap { id -> String? in
                guard let p = model.players[id] else { return nil }
                let l = model.liveness(of: p, cameraID: id)
                return l.isLive ? nil : (ids.count > 1 ? "\(AppModel.name(id)): " : "") + l.text
            }
            if !bad.isEmpty {
                Text("⚠ " + bad.joined(separator: "\n"))
                    .font(.caption.bold()).foregroundColor(.white)
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.92))
            }
        }
    }
}

/// Round joystick like UGOHome's Pan-Tilt pad. The cameras only pan, so up/down are greyed out.
/// Drag (or press on an arrow) left/right to move; let go to stop.
struct PanTiltPad: View {
    let onDirection: (String) -> Void          // "left", "right" or "stop"
    @State private var knob: CGFloat = 0
    @State private var current = "stop"
    private let size: CGFloat = 196

    var body: some View {
        ZStack {
            Circle().fill(Theme.panPad)
            arrow(-90, active: true).offset(x: -size * 0.37)
            arrow(90, active: true).offset(x: size * 0.37)
            arrow(0, active: false).offset(y: -size * 0.37)
            arrow(180, active: false).offset(y: size * 0.37)
            Circle().fill(Color.white).frame(width: 72, height: 72)
                .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
                .offset(x: knob)
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { v in
                    let dx = v.location.x - size / 2
                    knob = max(-size * 0.28, min(size * 0.28, dx))
                    let d = dx < -18 ? "left" : (dx > 18 ? "right" : "stop")
                    if d != current {
                        current = d
                        onDirection(d)
                    }
                }
                .onEnded { _ in
                    withAnimation(.easeOut(duration: 0.15)) { knob = 0 }
                    if current != "stop" {
                        current = "stop"
                        onDirection("stop")
                    }
                }
        )
        .accessibilityLabel("Pan joystick")
    }

    private func arrow(_ degrees: Double, active: Bool) -> some View {
        Image(systemName: "triangle.fill")
            .font(.system(size: 12))
            .rotationEffect(.degrees(degrees))
            .foregroundColor(active ? Color(white: 0.3) : Color(white: 0.82))
    }
}

/// Full-screen picture (any orientation), with PiP and close.
struct FullscreenView: View {
    @EnvironmentObject var model: AppModel
    let cameraID: String
    @ObservedObject var player: StreamPlayer
    let close: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PlayerSurface(player: player)
                .aspectRatio(9.0 / 16.0, contentMode: .fit)
                .ignoresSafeArea()
            VStack {
                HStack {
                    Button(action: close) {
                        Image(systemName: "xmark").font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                            .frame(width: 40, height: 40).background(Circle().fill(Color.black.opacity(0.5)))
                    }
                    .accessibilityLabel("Close full screen")
                    Text(AppModel.name(cameraID)).foregroundColor(Theme.teal).font(.headline)
                    Spacer()
                    Button { player.togglePiP() } label: {
                        Image(systemName: player.isInPiP ? "pip.exit" : "pip.enter").font(.system(size: 18))
                            .foregroundColor(.white)
                            .frame(width: 40, height: 40).background(Circle().fill(Color.black.opacity(0.5)))
                    }
                    .accessibilityLabel("Picture in picture")
                }
                NotLiveBanner(ids: [cameraID])
                Spacer()
            }
            .padding(12)
        }
        .preferredColorScheme(.dark)
        .onAppear { player.setQuality(hd: true, base: model.baseURL) }
    }
}

/// Re-renders its content whenever the player publishes a change (HD/SD, PiP state).
struct Observe<Content: View>: View {
    @ObservedObject var player: StreamPlayer
    @ViewBuilder let content: () -> Content
    var body: some View { VStack(spacing: 0) { content() } }
}
