import SwiftUI
import AVFoundation
import WebRTC

@main
struct UgoCamsApp: App {
    @StateObject private var model = AppModel()

    init() {
        // Picture-in-picture needs an active playback audio session, even though the feeds have no audio.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        // Keep WebRTC from taking over the audio session.
        let rtcAudio = RTCAudioSession.sharedInstance()
        rtcAudio.useManualAudio = true
        rtcAudio.isAudioEnabled = false
    }

    var body: some Scene {
        WindowGroup {
            ContentView().environmentObject(model)
        }
    }
}
