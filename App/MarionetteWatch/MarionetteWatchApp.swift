// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import WatchLink

@main
struct MarionetteWatchApp: App {
    @State private var trackpad = Trackpad(link: PhoneLink())
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                if trackpad.link.status == .phone(.ready) {
                    TrackpadView(trackpad: trackpad)
                } else {
                    StatusView(status: trackpad.link.status)
                }
            }
            .background(.black)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { trackpad.link.appear() } else { trackpad.stop() }
        }
    }
}
