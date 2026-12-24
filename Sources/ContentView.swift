import SwiftUI
import UIKit

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.scenePhase) private var phase
    @State private var focused: String?
    @AppStorage("featuredCamera") private var featured = "1009325243"
    @State private var showSettings = false
    @State private var confirmRestart = false
    @State private var restartNote = ""

    var body: some View {
        NavigationStack {
            content
                .background(Color.black.ignoresSafeArea())
                .navigationTitle("Cameras")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        Picker("View", selection: $model.showAllInOne) {
                            Text("Grid").tag(false)
                            Text("All in one").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 210)
                    }
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button { confirmRestart = true } label: {
                            if model.restarting { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                        }
                        .disabled(model.restarting || model.baseURL == nil)
                        .accessibilityLabel("Restart feeds")
                    }
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button { showSettings = true } label: { Image(systemName: "gearshape") }
                    }
                }
                .sheet(isPresented: $showSettings) { SettingsForm() }
                .confirmationDialog("Restart the camera group? Use this when a camera that was unplugged or offline is back. All feeds pause for a few seconds.",
                                    isPresented: $confirmRestart, titleVisibility: .visible) {
                    Button("Restart feeds") {
                        restartNote = "Restarting the camera group…"
                        Task { restartNote = await model.restartFeeds() }
                    }
                    Button("Cancel", role: .cancel) {}
                }
                .safeAreaInset(edge: .bottom) {
                    if !restartNote.isEmpty {
                        Text(restartNote).font(.caption).foregroundColor(.orange)
                            .padding(8).frame(maxWidth: .infinity).background(Color.black.opacity(0.85))
                            .onTapGesture { restartNote = "" }
                    }
                }
        }
        .preferredColorScheme(.dark)
        .onAppear { model.connectVisible(); model.startPolling() }
        .onChange(of: model.showAllInOne) { _ in model.connectVisible() }
        .onChange(of: model.baseURLString) { _ in model.connectVisible() }
        .onChange(of: phase) { p in if p == .active { model.connectVisible() } }
    }

    @ViewBuilder private var content: some View {
        if model.baseURL == nil {
            SettingsForm()
        } else if model.showAllInOne {
            VStack {
                LiveBanner(cameraIDs: AppModel.cameras.map(\.id), player: model.allPlayer, pageLevel: true)
                PlayerTile(title: "Bedroom · Living room · 3D printer", player: model.allPlayer,
                           cameraIDs: AppModel.cameras.map(\.id))
                Spacer()
            }
            .padding(12)
        } else if let f = focused, let cam = AppModel.cameras.first(where: { $0.id == f }), let p = model.players[f] {
            VStack {
                PlayerTile(title: cam.name, player: p, cameraIDs: [cam.id])
                    .onTapGesture { focused = nil }
                Spacer()
            }
            .padding(12)
        } else {
            GeometryReader { geo in
                let pad: CGFloat = 12, gap: CGFloat = 10, caption: CGFloat = 84
                if geo.size.width > geo.size.height {
                    // Landscape: all three side by side, sized to the screen height (no scrolling, no cropping).
                    let byHeight = (geo.size.height - caption - 2 * pad) * 9.0 / 16.0
                    let byWidth = (geo.size.width - 2 * pad - 2 * gap) / 3
                    HStack(alignment: .top, spacing: gap) {
                        ForEach(AppModel.cameras) { cam in
                            gridTile(cam).frame(width: max(80, min(byHeight, byWidth)))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    // Portrait: one featured camera large on the left, the other two stacked on the right.
                    let inner = geo.size.width - 2 * pad - gap
                    let feature = AppModel.cameras.first { $0.id == featured } ?? AppModel.cameras[0]
                    let others = AppModel.cameras.filter { $0.id != feature.id }
                    ScrollView {
                        HStack(alignment: .top, spacing: gap) {
                            gridTile(feature).frame(width: inner * 2 / 3)
                            VStack(spacing: gap) {
                                ForEach(others) { cam in
                                    gridTile(cam, small: true).frame(width: inner / 3)
                                }
                            }
                        }
                        .padding(pad)
                    }
                }
            }
        }
    }

    /// A grid tile: tapping a small tile makes it the featured one; tapping a large tile opens it alone.
    @ViewBuilder private func gridTile(_ cam: Camera, small: Bool = false) -> some View {
        if let p = model.players[cam.id] {
            PlayerTile(title: cam.name, player: p, cameraIDs: [cam.id])
                .onTapGesture {
                    if small { withAnimation(.easeInOut(duration: 0.2)) { featured = cam.id } } else { focused = cam.id }
                }
        }
    }
}

/// Translucent arrow on the video edge; disabled while a pan command is running.
struct PanButton: View {
    let symbol: String
    let action: () async -> String
    @State private var busy = false
    @State private var note = ""

    var body: some View {
        Button {
            guard !busy else { return }
            busy = true
            Task {
                note = await action()
                try? await Task.sleep(nanoseconds: 800_000_000)
                busy = false
            }
        } label: {
            Image(systemName: symbol)
                .font(.title3.bold())
                .foregroundColor(.white)
                .frame(width: 40, height: 56)
                .background(Color.black.opacity(0.45))
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .opacity(busy ? 0.4 : 1)
        .accessibilityLabel(note.isEmpty ? symbol : note)
    }
}

/// Red page-level warning when any camera in view is not live (updates every second).
struct LiveBanner: View {
    @EnvironmentObject var model: AppModel
    let cameraIDs: [String]
    @ObservedObject var player: StreamPlayer
    var pageLevel = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0)) { _ in
            let live = model.liveness(of: player, cameraIDs: cameraIDs)
            if !live.isLive {
                Text(pageLevel ? "⚠ NOT ALL CAMERAS ARE LIVE. Don't rely on this view right now." : live.text)
                    .font(.caption.bold())
                    .foregroundColor(.white)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.92))
                    .clipShape(RoundedRectangle(cornerRadius: pageLevel ? 10 : 0))
            }
        }
    }
}

struct PlayerTile: View {
    @EnvironmentObject var model: AppModel
    let title: String
    @ObservedObject var player: StreamPlayer
    let cameraIDs: [String]
    @State private var pendingNight: String?
    @State private var nightNote = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !nightNote.isEmpty {
                Text(nightNote).font(.caption2).foregroundColor(.orange).padding(6)
                    .onTapGesture { nightNote = "" }
            }
            PlayerSurface(player: player)
                .aspectRatio(player.aspect, contentMode: .fit)
                .overlay(alignment: .top) {
                    LiveBanner(cameraIDs: cameraIDs, player: player)
                }
                .overlay {
                    if let cam = player.audioID {          // single cameras only, not the combined view
                        HStack {
                            PanButton(symbol: "chevron.left") { await model.pan(cameraID: cam, right: false) }
                            Spacer()
                            PanButton(symbol: "chevron.right") { await model.pan(cameraID: cam, right: true) }
                        }
                        .padding(.horizontal, 6)
                    }
                }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(title).font(.footnote).foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.7)
                    TimelineView(.periodic(from: .now, by: 1.0)) { _ in
                        let live = model.liveness(of: player, cameraIDs: cameraIDs).isLive
                        Text(live ? "live" : "NOT LIVE").font(.caption2.bold())
                            .foregroundColor(live ? .green : .red)
                    }
                    Spacer(minLength: 0)
                }
                if !player.isMuted {
                    TimelineView(.periodic(from: .now, by: 1.0)) { _ in
                        Text(player.soundStatus ?? "").font(.caption2).foregroundColor(.secondary).lineLimit(2)
                    }
                }
                HStack(spacing: 6) {
                if let cam = player.audioID {
                    Menu {
                        Button("Black & White") { pendingNight = "mode=bw" }
                        Button("Colour") { pendingNight = "mode=color" }
                        Button("IR light ON") { pendingNight = "ir=on" }
                        Button("IR light OFF") { pendingNight = "ir=off" }
                    } label: {
                        Image(systemName: "moon.fill")
                    }
                    .buttonStyle(.bordered)
                    .confirmationDialog("Changing night vision pauses all three camera feeds for about a minute.",
                                        isPresented: Binding(get: { pendingNight != nil },
                                                             set: { if !$0 { pendingNight = nil } }),
                                        titleVisibility: .visible) {
                        Button("Change it") {
                            let setting = pendingNight ?? ""
                            pendingNight = nil
                            nightNote = "Changing night vision… feeds will show NOT LIVE for about a minute."
                            Task { nightNote = await model.nightVision(cameraID: cam, setting: setting) }
                        }
                        Button("Cancel", role: .cancel) { pendingNight = nil }
                    }
                }
                if player.audioID != nil {
                    Button { player.toggleSound(base: model.baseURL) } label: {
                        Image(systemName: player.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    }
                    .buttonStyle(.bordered)
                }
                Button { player.togglePiP() } label: {
                    Image(systemName: player.isInPiP ? "pip.exit" : "pip.enter")
                }
                .buttonStyle(.bordered)
                Spacer(minLength: 0)
                }
                .controlSize(.small)
            }
            .padding(8)
        }
        .background(Color(white: 0.11))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

/// Hosts the player's single SampleBufferView; moving it between hosts keeps PiP tied to one layer.
struct PlayerSurface: UIViewRepresentable {
    let player: StreamPlayer

    func makeUIView(context: Context) -> UIView {
        let host = UIView()
        host.backgroundColor = .black
        attach(to: host)
        return host
    }

    func updateUIView(_ host: UIView, context: Context) {
        if player.view.superview !== host { attach(to: host) }
    }

    static func dismantleUIView(_ host: UIView, coordinator: ()) {
        for v in host.subviews where v is SampleBufferView { v.removeFromSuperview() }
    }

    private func attach(to host: UIView) {
        let v = player.view
        v.removeFromSuperview()
        v.frame = host.bounds
        v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(v)
    }
}

struct SettingsForm: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        Form {
            Section(header: Text("Viewer link"),
                    footer: Text("Paste the private grid link from the Mini (with or without /cams), e.g. http://100.126.48.68:8765/<token>. Tailscale must be connected on this iPhone.")) {
                TextField("http://100.126.48.68:8765/…", text: $text)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Button("Save") {
                model.baseURLString = text
                dismiss()
            }
        }
        .onAppear { text = model.baseURLString }
    }
}
