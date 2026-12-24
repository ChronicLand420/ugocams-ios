import SwiftUI

/// Position (top-left) and width of one floating camera window, and whether it is hidden.
struct WindowState: Codable, Equatable {
    var x: CGFloat
    var y: CGFloat
    var w: CGFloat
    var hidden: Bool
}

/// Free-floating, movable, resizable camera windows. Portrait and landscape each keep their own layout.
struct FloatingGrid: View {
    @EnvironmentObject var model: AppModel
    @Binding var fullscreen: String?
    @State private var states: [String: WindowState] = [:]
    @State private var order: [String] = AppModel.cameras.map(\.id)
    @State private var layoutKey = ""

    var body: some View {
        GeometryReader { geo0 in
            // "-previewLandscape YES" (simulator check only): lay out for landscape and show it turned sideways.
            let preview = UserDefaults.standard.bool(forKey: "previewLandscape")
            let size = preview ? CGSize(width: geo0.size.height, height: geo0.size.width) : geo0.size
            canvas(size: size)
                .frame(width: size.width, height: size.height)
                .rotationEffect(preview ? .degrees(90) : .zero)
                .frame(width: geo0.size.width, height: geo0.size.height)
        }
    }

    private func canvas(size: CGSize) -> some View {
        let key = size.width > size.height ? "landscape" : "portrait"
        return ZStack(alignment: .topLeading) {
                Color.black
                ForEach(order, id: \.self) { id in
                    if let cam = AppModel.cameras.first(where: { $0.id == id }),
                       let player = model.players[id],
                       let st = states[id], !st.hidden, fullscreen != id {
                        FloatingWindow(cam: cam, player: player, state: binding(for: id), bounds: size,
                                       onFront: { bringToFront(id) },
                                       onFull: { fullscreen = id },
                                       onHide: { setHidden(id, true) })
                    }
                }
                unhideButton(size: size)
            }
            // Runs on first appearance and again whenever the size changes (including 0 -> real size at launch).
            .task(id: "\(key)-\(Int(size.width))x\(Int(size.height))") { load(key, size: size) }
    }

    // MARK: floating unhide button

    @ViewBuilder private func unhideButton(size: CGSize) -> some View {
        let hidden = AppModel.cameras.filter { states[$0.id]?.hidden == true }
        Menu {
            ForEach(hidden) { cam in
                Button("Show \(cam.name)") { setHidden(cam.id, false) }
            }
            if hidden.count > 1 {
                Button("Show all") { for c in hidden { setHidden(c.id, false) } }
            }
            Divider()
            Button("Reset layout") { reset(size: size) }
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: hidden.isEmpty ? "rectangle.3.group" : "eye")
                    .font(.title3)
                    .foregroundColor(.white)
                    .frame(width: 52, height: 52)
                    .background(Circle().fill(Color.blue.opacity(0.85)))
                if !hidden.isEmpty {
                    Text("\(hidden.count)").font(.caption2.bold()).foregroundColor(.white)
                        .padding(5).background(Circle().fill(Color.red)).offset(x: 4, y: -4)
                }
            }
        }
        .position(x: size.width - 40, y: size.height - 40)
    }

    // MARK: state

    private func binding(for id: String) -> Binding<WindowState> {
        Binding(get: { states[id] ?? WindowState(x: 12, y: 12, w: 160, hidden: false) },
                set: { states[id] = $0; save() })
    }

    private func bringToFront(_ id: String) {
        order.removeAll { $0 == id }
        order.append(id)
    }

    private func setHidden(_ id: String, _ hidden: Bool) {
        guard var s = states[id] else { return }
        s.hidden = hidden
        states[id] = s
        if !hidden { bringToFront(id) }
        save()
    }

    private func load(_ key: String, size: CGSize) {
        guard size.width > 50, size.height > 50 else { return }
        if key == layoutKey && !states.isEmpty { return }     // same orientation: keep the current layout
        layoutKey = key
        if let data = UserDefaults.standard.data(forKey: "windows.\(key)"),
           let saved = try? JSONDecoder().decode([String: WindowState].self, from: data),
           Set(saved.keys) == Set(AppModel.cameras.map(\.id)) {
            states = saved
        } else {
            states = Self.defaults(key: key, size: size)
        }
    }

    private func reset(size: CGSize) {
        for c in AppModel.cameras { UserDefaults.standard.removeObject(forKey: "quality.\(c.id)") }
        states = Self.defaults(key: layoutKey, size: size)
        save()
    }

    private func save() {
        guard !layoutKey.isEmpty, let data = try? JSONEncoder().encode(states) else { return }
        UserDefaults.standard.set(data, forKey: "windows.\(layoutKey)")
    }

    /// Starting layout: landscape = three in a row filling the height; portrait = one large + two stacked.
    static func defaults(key: String, size: CGSize) -> [String: WindowState] {
        let ids = AppModel.cameras.map(\.id)
        let pad: CGFloat = 10, gap: CGFloat = 8
        var out: [String: WindowState] = [:]
        if key == "landscape" {
            let byHeight = (size.height - 2 * pad) * 9 / 16
            let byWidth = (size.width - 2 * pad - 2 * gap - 60) / 3
            let w = max(90, min(byHeight, byWidth))
            let total = 3 * w + 2 * gap
            let x0 = max(pad, (size.width - 60 - total) / 2)
            for (i, id) in ids.enumerated() {
                out[id] = WindowState(x: x0 + CGFloat(i) * (w + gap), y: pad, w: w, hidden: false)
            }
        } else {
            let inner = size.width - 2 * pad - gap
            var big = inner * 0.62
            let maxBig = (size.height - 2 * pad - 70) * 9 / 16        // leave room for the floating button
            big = min(big, maxBig)
            let small = min(inner - big, (big * 16 / 9 - gap) / 2 * 9 / 16)
            out[ids[0]] = WindowState(x: pad, y: pad, w: big, hidden: false)
            out[ids[1]] = WindowState(x: pad + big + gap, y: pad, w: small, hidden: false)
            out[ids[2]] = WindowState(x: pad + big + gap, y: pad + small * 16 / 9 + gap, w: small, hidden: false)
        }
        return out
    }
}

/// One camera as a floating window: drag to move, drag the corner grip to resize, double-tap for full screen.
struct FloatingWindow: View {
    @EnvironmentObject var model: AppModel
    let cam: Camera
    @ObservedObject var player: StreamPlayer
    @Binding var state: WindowState
    let bounds: CGSize
    let onFront: () -> Void
    let onFull: () -> Void
    let onHide: () -> Void

    @State private var dragOffset: CGSize = .zero
    @State private var resizeDelta: CGFloat = 0

    private var minW: CGFloat { 90 }
    private var maxW: CGFloat { max(minW, min(bounds.width, bounds.height * player.aspect)) }

    var body: some View {
        let w = min(maxW, max(minW, state.w + resizeDelta))
        let h = w / player.aspect
        CameraCard(cam: cam, player: player, compact: w < 240, autoHD: w >= 170, onHide: onHide, onFull: onFull)
            .frame(width: w, height: h)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.15), lineWidth: 1))
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.white.opacity(0.85))
                    .frame(width: 26, height: 26)
                    .background(Color.black.opacity(0.55))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .padding(3)
                    .gesture(
                        DragGesture(minimumDistance: 2)
                            .onChanged { v in resizeDelta = max(v.translation.width, v.translation.height * player.aspect) }
                            .onEnded { _ in
                                state.w = min(maxW, max(minW, state.w + resizeDelta))
                                resizeDelta = 0
                                state = clamped(state)
                                onFront()
                            }
                    )
            }
            .offset(x: state.x + dragOffset.width, y: state.y + dragOffset.height)
            .gesture(
                DragGesture(minimumDistance: 10)
                    .onChanged { v in dragOffset = v.translation }
                    .onEnded { v in
                        var s = state
                        s.x += v.translation.width
                        s.y += v.translation.height
                        dragOffset = .zero
                        state = clamped(s)
                        onFront()
                    }
            )
            .onTapGesture(count: 2) { onFull() }
    }

    /// Keep at least part of the window on screen.
    private func clamped(_ s: WindowState) -> WindowState {
        var s = s
        let w = min(maxW, max(minW, s.w))
        s.w = w
        s.x = min(max(s.x, -w + 60), bounds.width - 60)
        s.y = min(max(s.y, 0), bounds.height - 60)
        return s
    }
}

/// The video with its controls drawn on top: live warning, name, pan arrows, and a bottom control bar.
struct CameraCard: View {
    @EnvironmentObject var model: AppModel
    let cam: Camera
    @ObservedObject var player: StreamPlayer
    var compact = false
    var onHide: (() -> Void)?
    var onFull: (() -> Void)?
    /// Per-camera choice to hide the pan arrows on this window (remembered).
    @AppStorage private var panHidden: Bool
    /// "" = automatic (HD on large windows, SD on small ones), "hd" or "sd" = chosen by hand for this camera.
    @AppStorage private var qualityPref: String
    private var wantHD: Bool { qualityPref.isEmpty ? autoHD : qualityPref == "hd" }

    /// Automatic quality for this window size (HD when wide enough), used unless pinned by hand.
    var autoHD = true

    init(cam: Camera, player: StreamPlayer, compact: Bool = false, autoHD: Bool = true,
         onHide: (() -> Void)? = nil, onFull: (() -> Void)? = nil) {
        self.cam = cam
        self._player = ObservedObject(wrappedValue: player)
        self.compact = compact
        self.autoHD = autoHD
        self.onHide = onHide
        self.onFull = onFull
        self._panHidden = AppStorage(wrappedValue: false, "panHidden.\(cam.id)")
        self._qualityPref = AppStorage(wrappedValue: "", "quality.\(cam.id)")
    }

    var body: some View {
        ZStack {
            PlayerSurface(player: player)
            VStack(spacing: 0) {
                TimelineView(.periodic(from: .now, by: 1.0)) { _ in
                    let live = model.liveness(of: player, cameraIDs: [cam.id])
                    if live.isLive {
                        HStack(spacing: 4) {
                            Circle().fill(Color.green).frame(width: 7, height: 7)
                            Text(cam.name).font(.caption2.bold()).foregroundColor(.white).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 6).padding(.vertical, 4)
                        .background(LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom))
                    } else {
                        Text("\(cam.name) · \(live.text)")
                            .font(.caption2.bold()).foregroundColor(.white)
                            .lineLimit(compact ? 3 : 2)
                            .padding(5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.red.opacity(0.9))
                    }
                }
                Spacer(minLength: 0)
                if let s = player.soundStatus {
                    TimelineView(.periodic(from: .now, by: 1.0)) { _ in
                        Text(player.soundStatus ?? s).font(.system(size: 9)).foregroundColor(.white.opacity(0.85))
                            .lineLimit(1).padding(.horizontal, 4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.black.opacity(0.45))
                    }
                }
                controlBar
            }
            if !panHidden {
                HStack {
                    PanButton(symbol: "chevron.left") { await model.pan(cameraID: cam.id, right: false) }
                    Spacer()
                    PanButton(symbol: "chevron.right") { await model.pan(cameraID: cam.id, right: true) }
                }
                .padding(.horizontal, 4)
                .scaleEffect(compact ? 0.75 : 1)
            }
        }
        .overlay(alignment: .bottomLeading) {
            if player.hasSD {
                Text(wantHD ? "HD" : "SD")
                    .font(.system(size: compact ? 9 : 11, weight: .heavy))
                    .foregroundColor(qualityPref.isEmpty ? .white.opacity(0.75) : .yellow)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(Capsule().fill(Color.black.opacity(0.6)))
                    .padding(.leading, 4).padding(.bottom, compact ? 32 : 40)
                    .onTapGesture { qualityPref = wantHD ? "sd" : "hd" }        // pin this window by hand
                    .onLongPressGesture { qualityPref = "" }                     // back to automatic
                    .accessibilityLabel(wantHD ? "HD, tap for SD" : "SD, tap for HD")
            }
        }
        .background(Color.black)
        .clipped()
        .onAppear { player.setQuality(hd: wantHD, base: model.baseURL) }
        .onChange(of: wantHD) { hd in player.setQuality(hd: hd, base: model.baseURL) }
    }

    /// Small windows get a slimmer bar (sound, PiP, hide; double-tap opens full screen, where night vision is).
    private var controlBar: some View {
        HStack(spacing: compact ? 0 : 6) {
            if !compact { NightMenu(cameraID: cam.id) }
            iconButton(player.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill") {
                player.toggleSound(base: model.baseURL)
            }
            iconButton(player.isInPiP ? "pip.exit" : "pip.enter") { player.togglePiP() }
            // show / hide this window's pan arrows
            iconButton(panHidden ? "arrow.left.and.right.circle" : "arrow.left.and.right.circle.fill") {
                panHidden.toggle()
            }
            .accessibilityLabel(panHidden ? "Show pan arrows" : "Hide pan arrows")
            Spacer(minLength: 0)
            if !compact, let onFull { iconButton("arrow.up.left.and.arrow.down.right.circle") { onFull() } }
            if let onHide { iconButton("eye.slash") { onHide() } }
        }
        .padding(.horizontal, compact ? 2 : 4).padding(.vertical, 3)
        .frame(maxWidth: .infinity)
        .background(Color.black.opacity(0.55))
    }

    private func iconButton(_ name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: compact ? 12 : 15))
                .foregroundColor(.white)
                .frame(width: compact ? 24 : 32, height: compact ? 24 : 30)
        }
    }
}

/// Night vision menu with the "pauses all feeds" confirmation.
struct NightMenu: View {
    @EnvironmentObject var model: AppModel
    let cameraID: String
    @State private var pending: String?
    @State private var note = ""

    var body: some View {
        Menu {
            Button("Black & White") { pending = "mode=bw" }
            Button("Colour") { pending = "mode=color" }
            Button("IR light ON") { pending = "ir=on" }
            Button("IR light OFF") { pending = "ir=off" }
        } label: {
            Image(systemName: "moon.fill").font(.system(size: 14)).foregroundColor(.white)
                .frame(width: 30, height: 30)
        }
        .confirmationDialog(note.isEmpty ? "Changing night vision pauses all three camera feeds for about a minute." : note,
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible) {
            Button("Change it") {
                let setting = pending ?? ""
                pending = nil
                Task { note = await model.nightVision(cameraID: cameraID, setting: setting) }
            }
            Button("Cancel", role: .cancel) { pending = nil }
        }
    }
}

/// Full-screen view of one camera: the whole picture fitted to the screen, controls on top.
struct FullscreenCamera: View {
    @EnvironmentObject var model: AppModel
    let cam: Camera
    @ObservedObject var player: StreamPlayer
    let onClose: () -> Void

    var body: some View {
        GeometryReader { geo in
            let w = min(geo.size.width, geo.size.height * player.aspect)
            ZStack {
                Color.black.ignoresSafeArea()
                CameraCard(cam: cam, player: player)
                    .frame(width: w, height: w / player.aspect)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                VStack {
                    HStack {
                        Spacer()
                        Button(action: onClose) {
                            Image(systemName: "xmark").font(.headline).foregroundColor(.white)
                                .frame(width: 40, height: 40).background(Circle().fill(Color.black.opacity(0.6)))
                        }
                        .padding(10)
                    }
                    Spacer()
                }
            }
            .onTapGesture(count: 2) { onClose() }
        }
    }
}
