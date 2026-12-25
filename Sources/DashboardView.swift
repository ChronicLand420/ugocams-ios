import SwiftUI
import UIKit

/// Home screen in the style of UGOHome's Dashboard: light background, white cards with still pictures
/// and a round play button; a camera-group card at the top, then one card per camera.
struct DashboardView: View {
    @EnvironmentObject var model: AppModel
    @State private var showSettings = false
    @State private var note = ""

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 16) {
                    if !note.isEmpty {
                        Text(note).font(.footnote).foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .onTapGesture { note = "" }
                    }
                    GroupCard { model.path.append(.group) }
                    ForEach(AppModel.cameras) { cam in
                        CameraCard(cam: cam) { model.path.append(.single(cam.id)) }
                    }
                }
                .padding(16)
            }
            tabBar
        }
        .background(Theme.dashboard.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .preferredColorScheme(.light)
        .sheet(isPresented: $showSettings) { NavigationStack { SettingsForm().navigationTitle("Settings") } }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Text("Dashboard").font(.system(size: 24, weight: .semibold))
            Spacer()
            circleButton(model.restarting ? "hourglass" : "arrow.clockwise") {
                note = "Reconnecting cameras…"
                Task { note = await model.restartFeeds() }
            }
            .accessibilityLabel("Reconnect cameras")
            circleButton("gearshape.fill") { showSettings = true }
                .accessibilityLabel("Settings")
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    private func circleButton(_ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Color(white: 0.62)))
        }
    }

    private var tabBar: some View {
        HStack {
            tab("house.fill", "Home", active: true) {}
            tab("person.crop.circle", "Settings", active: false) { showSettings = true }
        }
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background(Color.white.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Divider() }
    }

    private func tab(_ symbol: String, _ label: String, active: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 22))
                Text(label).font(.caption2)
            }
            .foregroundColor(active ? Theme.teal : Color(white: 0.6))
            .frame(maxWidth: .infinity)
        }
    }
}

/// White rounded card with a title row on top of a picture.
struct CardShell<Content: View, Accessory: View>: View {
    let title: String
    @ViewBuilder let accessory: () -> Accessory
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                Text(title).font(.system(size: 18, weight: .medium)).foregroundColor(.black)
                Spacer()
                accessory()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            content()
        }
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
    }
}

/// UGOHome-style round white play button with a teal triangle.
struct PlayBadge: View {
    var body: some View {
        Image(systemName: "play.fill")
            .font(.system(size: 22))
            .foregroundColor(Theme.teal)
            .offset(x: 2)
            .frame(width: 58, height: 58)
            .background(Circle().fill(Color.white))
            .shadow(color: .black.opacity(0.18), radius: 4, y: 1)
    }
}

/// The three cameras side by side (portrait, like the feeds) with one play button for the group view.
struct GroupCard: View {
    let open: () -> Void

    var body: some View {
        CardShell(title: "All cameras", accessory: { EmptyView() }) {
            HStack(spacing: 2) {
                ForEach(AppModel.cameras) { cam in
                    SnapshotView(cameraID: cam.id)
                        .aspectRatio(9.0 / 16.0, contentMode: .fit)
                        .overlay(alignment: .top) {
                            Text(cam.name).font(.caption).foregroundColor(.white)
                                .shadow(color: .black, radius: 2).padding(.top, 6)
                        }
                }
            }
            .overlay { PlayBadge() }
            .contentShape(Rectangle())
            .onTapGesture(perform: open)
        }
    }
}

/// One camera: name, Wi-Fi style live indicator, still picture, play button.
struct CameraCard: View {
    @EnvironmentObject var model: AppModel
    let cam: Camera
    let open: () -> Void

    var body: some View {
        CardShell(title: cam.name, accessory: {
            TimelineView(.periodic(from: .now, by: 2.0)) { _ in
                let problems = model.serverProblems(cam.id)
                HStack(spacing: 4) {
                    if !problems.isEmpty {
                        Text("Offline").font(.caption).foregroundColor(.red)
                    }
                    Image(systemName: problems.isEmpty ? "wifi" : "wifi.slash")
                        .foregroundColor(problems.isEmpty ? .green : .red)
                }
            }
        }) {
            SnapshotView(cameraID: cam.id, fill: true)
                .frame(height: 230)
                .clipped()
                .overlay { PlayBadge() }
                .contentShape(Rectangle())
                .onTapGesture(perform: open)
        }
    }
}

/// Still picture from the Mini, refreshed every 4 s while on screen (no video stream is used here).
struct SnapshotView: View {
    @EnvironmentObject var model: AppModel
    let cameraID: String
    var fill = false
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color(white: 0.85)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: fill ? .fill : .fit)
            }
        }
        .task(id: cameraID) {
            while !Task.isCancelled {
                if let url = model.snapshotURL(cameraID) {
                    var req = URLRequest(url: url)
                    req.timeoutInterval = 10
                    req.cachePolicy = .reloadIgnoringLocalCacheData
                    if let r = try? await URLSession.shared.data(for: req),
                       (r.1 as? HTTPURLResponse)?.statusCode == 200, let img = UIImage(data: r.0) {
                        image = img
                    }
                }
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
    }
}
