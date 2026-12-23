import SwiftUI
import UIKit

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.scenePhase) private var phase
    @State private var focused: String?
    @State private var showSettings = false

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
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button { showSettings = true } label: { Image(systemName: "gearshape") }
                    }
                }
                .sheet(isPresented: $showSettings) { SettingsForm() }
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
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                          spacing: 10) {
                    ForEach(AppModel.cameras) { cam in
                        if let p = model.players[cam.id] {
                            PlayerTile(title: cam.name, player: p, cameraIDs: [cam.id])
                                .onTapGesture { focused = cam.id }
                        }
                    }
                }
                .padding(12)
            }
        }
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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PlayerSurface(player: player)
                .aspectRatio(player.aspect, contentMode: .fit)
                .overlay(alignment: .top) {
                    LiveBanner(cameraIDs: cameraIDs, player: player)
                }
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.footnote).foregroundColor(.white)
                    TimelineView(.periodic(from: .now, by: 1.0)) { _ in
                        let live = model.liveness(of: player, cameraIDs: cameraIDs).isLive
                        Text(live ? "live" : "NOT LIVE").font(.caption2.bold())
                            .foregroundColor(live ? .green : .red)
                    }
                }
                Spacer()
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
