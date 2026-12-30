// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import MarionetteKit
import SwiftUI
import WatchLink

/// How the trackpad on Apple Watch behaves. The Watch has no settings of its own.
struct WatchSettingsView: View {
    @Bindable var trackpad: WatchTrackpad

    var body: some View {
        List {
            Section {
                Toggle("Use as Trackpad", isOn: $trackpad.settings.isEnabled)
                    .accessibilityIdentifier("watch-enabled")
                LabeledContent("Status", value: status)
                    .accessibilityIdentifier("watch-status")
            } footer: {
                Text("Open Marionette on Apple Watch during a session. Slide to move the pointer, tap to click, and turn the Digital Crown to scroll.")
            }
            if trackpad.settings.isEnabled {
                pointer
                clicking
                scrolling
                Section {
                    Toggle("Haptics", isOn: $trackpad.settings.playsHaptics)
                        .accessibilityIdentifier("watch-haptics")
                }
                wrist
                Section {
                    Button("Reset to Default") { withAnimation { trackpad.settings = WatchSettings() } }
                        .disabled(trackpad.settings == WatchSettings())
                        .accessibilityIdentifier("reset-watch")
                }
            }
        }
        .animation(.default, value: trackpad.settings.isEnabled)
        .animation(.default, value: trackpad.settings.wristControl)
        .navigationTitle("Apple Watch")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var status: String {
        switch WatchConnection.shared.state {
        case .notPaired: String(localized: "No Watch Paired")
        case .notInstalled: String(localized: "Not Installed")
        case .notConnected: String(localized: "Not Connected")
        case .connected: String(localized: "Connected")
        }
    }

    private var pointer: some View {
        Section("Pointer") {
            SpeedSlider("Pointer Speed", value: $trackpad.settings.pointerSpeed)
            Toggle("Pointer Acceleration", isOn: $trackpad.settings.acceleratesPointer)
                .accessibilityIdentifier("watch-acceleration")
        }
    }

    private var clicking: some View {
        Section {
            Toggle("Tap to Click", isOn: $trackpad.settings.tapToClick)
                .accessibilityIdentifier("watch-tap-to-click")
            Picker("Secondary Click", selection: $trackpad.settings.secondaryClick) {
                ForEach(WatchSettings.SecondaryClick.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .accessibilityIdentifier("watch-secondary-click")
            Stepper(value: $trackpad.settings.dragDelay, in: WatchSettings.dragDelayRange, step: 0.1) {
                LabeledContent("Drag Delay") {
                    Text(Duration.seconds(trackpad.settings.dragDelay), format: .units(allowed: [.seconds], width: .abbreviated, fractionalPart: .show(length: 1)))
                }
            }
            .accessibilityIdentifier("watch-drag-delay")
        } header: {
            Text("Clicking")
        } footer: {
            if trackpad.settings.secondaryClick == .touchAndHold {
                Text("Touch and hold until you feel a tap. Then slide to drag, or lift your finger for a secondary click.")
            } else {
                Text("Touch and hold until you feel a tap, then slide to drag.")
            }
        }
    }

    private var scrolling: some View {
        Section("Digital Crown") {
            SpeedSlider("Scrolling Speed", value: $trackpad.settings.scrollSpeed)
            Toggle("Natural Scrolling", isOn: $trackpad.settings.naturalScrolling)
                .accessibilityIdentifier("watch-natural-scrolling")
        }
    }

    private var wrist: some View {
        Section {
            Picker("Wrist Control", selection: $trackpad.settings.wristControl) {
                ForEach(WatchSettings.WristControl.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .accessibilityIdentifier("watch-wrist-control")
            if trackpad.settings.wristControl != .off {
                SpeedSlider("Wrist Speed", value: $trackpad.settings.wristSpeed)
            }
        } header: {
            Text("Experimental")
        } footer: {
            switch trackpad.settings.wristControl {
            case .off: Text("Moves the pointer with your wrist as well as your finger.")
            case .airMouse: Text("The pointer follows your wrist as it turns. Tap the button in the corner of the watch to start and stop.")
            case .tilt: Text("Tilt your wrist and the pointer moves that way until you level it. Tap the button in the corner of the watch to start, holding your wrist level.")
            }
        }
    }
}

/// A speed relative to the standard one.
private struct SpeedSlider: View {
    let title: LocalizedStringKey
    @Binding var value: Double

    init(_ title: LocalizedStringKey, value: Binding<Double>) {
        self.title = title
        _value = value
    }

    var body: some View {
        VStack(alignment: .leading) {
            // The slider says its own name; this one is for the eye.
            Text(title).accessibilityHidden(true)
            Slider(value: $value, in: WatchSettings.speedRange, step: 0.25) {
                Text(title)
            } minimumValueLabel: {
                Image(systemName: "tortoise").accessibilityLabel("Slow")
            } maximumValueLabel: {
                Image(systemName: "hare").accessibilityLabel("Fast")
            }
            .accessibilityValue(value.formatted(.percent))
        }
    }
}

private extension WatchSettings.SecondaryClick {
    var title: LocalizedStringKey {
        switch self {
        case .bottomRightCorner: "Bottom Right Corner"
        case .bottomLeftCorner: "Bottom Left Corner"
        case .touchAndHold: "Touch and Hold"
        case .off: "Off"
        }
    }
}

private extension WatchSettings.WristControl {
    var title: LocalizedStringKey {
        switch self {
        case .off: "Off"
        case .airMouse: "Air Mouse"
        case .tilt: "Tilt"
        }
    }
}
