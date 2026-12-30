// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import WatchLink

/// The whole display as a trackpad.
struct TrackpadView: View {
    let trackpad: Trackpad
    @State private var crown = 0.0
    /// Where the crown was at its last event.
    @State private var lastCrown = 0.0
    @FocusState private var hasCrown: Bool
    /// When the finger landed. Falls back to `nil` also when the system takes the finger away, which
    /// ends no gesture.
    @GestureState private var landed: Date?

    var body: some View {
        GeometryReader { geometry in
            Color.black
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .updating($landed) { touch, landed, _ in landed = landed ?? touch.time }
                        .onChanged { trackpad.touch(at: $0.location, on: geometry.size, time: $0.time) }
                        .onEnded { trackpad.lift(time: $0.time) }
                )
                .onChange(of: landed) { gone, _ in
                    if let gone { trackpad.touchEnded(landed: gone) }
                }
                .accessibilityElement()
                .accessibilityLabel("Trackpad")
                .accessibilityValue(value)
                .accessibilityDirectTouch()
                .accessibilityIdentifier("trackpad")
        }
        .overlay(alignment: cornerAlignment) { cornerMark }
        .overlay(alignment: .bottom) { StatusLine(state: trackpad.isDragging ? .dragging : .ready) }
        .overlay(alignment: .topLeading) { wristButton }
        .ignoresSafeArea()
        .focusable()
        .focused($hasCrown)
        .digitalCrownRotation($crown) { event in
            trackpad.crownTurned(by: event.offset - lastCrown)
            lastCrown = event.offset
        } onIdle: {
            trackpad.crownRested()
        }
        .digitalCrownAccessory(.hidden)
        .focusEffectDisabled()
        .onAppear { hasCrown = true }
        // Nothing else here takes the crown, so it is only ever lost to the system.
        .onChange(of: hasCrown) { _, has in if !has { hasCrown = true } }
    }

    private var value: Text {
        #if DEBUG
        if !trackpad.link.sent.isEmpty { return Text(verbatim: String(describing: trackpad.link.sent)) }
        #endif
        return trackpad.isDragging ? Text("Dragging") : Text(verbatim: "")
    }

    private var cornerAlignment: Alignment {
        trackpad.link.settings.secondaryClick == .bottomLeftCorner ? .bottomLeading : .bottomTrailing
    }

    /// Marks the corner that is the secondary button: nothing can be felt there.
    @ViewBuilder
    private var cornerMark: some View {
        switch trackpad.link.settings.secondaryClick {
        case .bottomRightCorner, .bottomLeftCorner:
            Circle()
                .fill(.white.opacity(Style.quiet))
                .frame(width: Style.lineHeight, height: Style.lineHeight)
                .padding(Style.cornerInset)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        case .touchAndHold, .off:
            EmptyView()
        }
    }

    @ViewBuilder
    private var wristButton: some View {
        if trackpad.link.settings.wristControl != .off {
            Button {
                trackpad.setWristActive(!trackpad.isWristActive)
            } label: {
                Image(systemName: "gyroscope")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(trackpad.isWristActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.white.opacity(Style.quiet)))
                    .frame(width: 48, height: 48)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Wrist Control")
            .accessibilityAddTraits(trackpad.isWristActive ? .isSelected : [])
            .accessibilityIdentifier("wrist-control")
        }
    }
}

/// What stands in for the trackpad while there is nothing to control.
struct StatusView: View {
    let status: PhoneLink.Status

    var body: some View {
        text
            .font(.body)
            .foregroundStyle(.white.opacity(Style.readable))
            .multilineTextAlignment(.center)
            .padding(.horizontal)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("status")
            .overlay(alignment: .bottom) { if isWaiting { StatusLine(state: .waiting) } }
            .ignoresSafeArea()
    }

    private var isWaiting: Bool {
        switch status {
        case .searching, .lost, .phone(.connecting), .phone(.reconnecting): true
        default: false
        }
    }

    private var text: Text {
        switch status {
        case .searching, .phone(.connecting), .phone(.ready): Text("Connecting…")
        case .lost, .phone(.reconnecting): Text("Reconnecting…")
        case .unavailable, .phone(.inactive): Text("Open Marionette on iPhone")
        case .phone(.noSession): Text("No Session")
        case .phone(.viewOnly): Text("View Only")
        case .phone(.off): Text("Turned off in Marionette’s settings on iPhone")
        }
    }
}

/// The one mark the app has: short and quiet when the trackpad is ready, long and in the accent colour
/// while something is dragged, breathing while it waits.
struct StatusLine: View {
    enum State: Hashable {
        case waiting
        case ready
        case dragging
    }

    let state: State
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    var body: some View {
        Capsule()
            .fill(state == .dragging ? AnyShapeStyle(.tint) : AnyShapeStyle(.white.opacity(Style.quiet)))
            .frame(width: state == .dragging ? Style.dragLineWidth : Style.lineWidth, height: Style.lineHeight)
            .phaseAnimator(breathes ? [1.0, 0.3] : [1.0]) { line, opacity in
                line.opacity(opacity)
            } animation: { _ in .easeInOut(duration: 0.9) }
            .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: state)
            .padding(.bottom, Style.lineInset)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var breathes: Bool { state == .waiting && !reduceMotion && !isLuminanceReduced }
}

/// White on black at two strengths, one accent colour, one line.
private enum Style {
    /// Opacity of marks that are there to be found, not read.
    static let quiet = 0.4
    /// Opacity of text and symbols, 9:1 against black.
    static let readable = 0.72
    static let lineHeight = 4.0
    static let lineWidth = 20.0
    static let dragLineWidth = 64.0
    static let lineInset = 8.0
    /// Clear of the display's round corners.
    static let cornerInset = 16.0
}
