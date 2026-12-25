import SwiftUI
import UIKit

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if model.baseURL == nil {
                NavigationStack {
                    SettingsForm().navigationTitle("Cams setup")
                }
            } else {
                NavigationStack(path: $model.path) {
                    DashboardView()
                        .navigationDestination(for: Route.self) { route in
                            LiveView(route: route)
                        }
                }
            }
        }
        .onAppear { model.connectVisible(); model.startPolling() }
        .onChange(of: model.path) { _ in model.connectVisible() }
        .onChange(of: model.baseURLString) { _ in model.connectVisible() }
        .onChange(of: phase) { p in if p == .active { model.connectVisible() } }
    }
}

/// Keeps the hosted video view exactly the host's size on every layout pass (fixes black/oversized video
/// after the view moves between tiles, screens and full screen).
final class SurfaceHost: UIView {
    override func layoutSubviews() {
        super.layoutSubviews()
        for v in subviews { v.frame = bounds }
    }
}

/// Hosts the player's single SampleBufferView; moving it between hosts keeps PiP tied to one layer.
struct PlayerSurface: UIViewRepresentable {
    let player: StreamPlayer

    func makeUIView(context: Context) -> UIView {
        let host = SurfaceHost()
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
        host.setNeedsLayout()
        v.displayLayer.flush()          // a moved display layer can stall until flushed
    }
}

struct SettingsForm: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        Form {
            Section(header: Text("Viewer link"),
                    footer: Text("Paste the private link from the Mini (with or without /cams), e.g. http://100.126.48.68:8765/<token>. Tailscale must be connected on this iPhone.")) {
                TextField("http://100.126.48.68:8765/…", text: $text)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Button("Save") {
                model.baseURLString = text
                dismiss()
            }
            .tint(Theme.teal)
        }
        .onAppear { text = model.baseURLString }
    }
}
