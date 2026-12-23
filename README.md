# Cams: native iPhone viewer for the Mini's camera feeds

A small SwiftUI app that plays the three camera feeds from the Mini over WebRTC (Tailscale only)
and can float any of them, or the combined view, in iOS picture-in-picture with WebRTC latency.

- Streams: `rot_<camera id>` (one camera, rotated 90° left, 720x1280) and `all3` (all three side by side),
  served by go2rtc on the Mini and signalled through the private viewer (`POST <link>/webrtc?src=...`).
- The private link (with its token) is typed into the app's settings on the phone. It is **not** in this code,
  so the repository holds no secrets.
- PiP uses `AVSampleBufferDisplayLayer` + `AVPictureInPictureController` (iOS 16+).

## Building without a Mac

The code is turned into an app on a free macOS machine in GitHub Actions:

1. `project.yml` is an XcodeGen spec; the runner generates `UgoCams.xcodeproj` from it.
2. `xcodebuild` builds it **unsigned** (no Apple developer account needed for this step).
3. The workflow uploads `UgoCams-unsigned.ipa` as a build artifact.

## What you need to set up (one time)

1. A GitHub account and a **private** repository for this folder.
   Private repos on the free plan get 2,000 Actions minutes a month; macOS minutes count 10×, so about
   200 macOS minutes, and one build takes roughly 5–10.
2. Push this folder to the repo (`main` branch). The workflow runs on every push, or by hand from the
   repo's **Actions** tab → *Build unsigned IPA* → *Run workflow*.
3. Download the artifact **UgoCams-unsigned-ipa** from the finished run and unzip it to get the `.ipa`.

## Installing on the iPhone from Windows (every 7 days)

1. On the Windows PC install **Sideloadly**, plus **iTunes** and **iCloud** from Apple's website
   (not the Microsoft Store versions; Sideloadly needs their drivers).
2. Connect the iPhone by USB, open Sideloadly, drop in `UgoCams-unsigned.ipa`, sign in with your
   (free) Apple ID, and press Start.
3. On the iPhone: Settings → General → VPN & Device Management → trust your Apple ID's developer profile.
   On iOS 16+ also turn on Settings → Privacy & Security → Developer Mode (one-time, needs a restart).
4. Open **Cams**, tap the gear, paste the private viewer link from the Mini, Save.
5. Free Apple ID signing lasts 7 days. Re-sign with Sideloadly before then (its auto-refresh can do it
   over Wi-Fi while the PC is on).

## Live warnings

- Each tile shows a red **NOT LIVE** banner (with the reason) when the picture has not changed for 3 s,
  when the Mini reports a camera has sent no frames for 3 s, when UGOHome has signed the VM out,
  or when the Mini cannot be reached. The status under each tile turns red.
- Picture-in-picture cannot show banners, so the floating streams carry the Mini's clock burned into the
  top-right corner. If that clock is behind your phone's clock, the floating picture is frozen or delayed.
- This is a home-made pipeline with several links that can drop (UGOHome sign-outs, the Mini restarting,
  a stalled stream). Keep the official app or a baby monitor as a backup.

## Using it

- Grid shows all three cameras; tap a tile to enlarge, tap again to go back.
- The PiP button on a tile floats that camera; *All in one* floats all three as one window.
- Only one PiP window at a time (an iOS rule).
- Sound is off by default; the speaker button on a tile plays that camera's live audio (8 kHz, from the
  camera's own microphone). It keeps playing in PiP and when the app is in the background.
- Tailscale must be connected on the iPhone.
