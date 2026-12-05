import AppKit
import AVFoundation
import CoreLocation
import SwiftUI

/// Hardware Test: check the keyboard, trackpad, mouse, Touch ID, camera, microphone, speakers,
/// display and sensors, plus a trackpad scale for fun. Every test starts only when you start it
/// and stops when you leave the page. Nothing is recorded or saved.
///
/// Keyboard, trackpad and scale tests open in a sheet that blocks the rest of the window, so
/// touches and keys only reach the test. Each card watches its own engine, so a live reading
/// redraws only that card.
struct HardwareTestPage: View {
    /// Screenshots: show sample readings instead of live ones.
    var sample = false

    @State private var keyboard = KeyboardTester()
    @State private var pointer = PointerTester()
    @State private var sensors = SensorFeed()
    @State private var camera = CameraTester()
    @State private var mic = MicrophoneTester()
    @State private var speakers = SpeakerTester()
    @State private var location = LocationTester()
    @State private var focus: FocusTest?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            KeyboardCard(keyboard: keyboard, sample: sample, live: false, start: { focus = .keyboard })
            HStack(alignment: .top, spacing: 18) {
                TrackpadCard(pointer: pointer, live: false, sample: sample, start: { focus = .trackpad })
                ScaleCard(live: false, sample: sample, start: { focus = .scale })
            }
            .frame(height: 390)
            HStack(alignment: .top, spacing: 18) {
                TouchIDCard(sample: sample)
                SensorsCard(feed: sensors, sample: sample)
            }
            .frame(height: 330)
            HStack(alignment: .top, spacing: 18) {
                CameraCard(camera: camera)
                MicrophoneCard(mic: mic, sample: sample)
            }
            .frame(height: 300)
            HStack(alignment: .top, spacing: 18) {
                SpeakersCard(speakers: speakers)
                DisplayCard()
                LocationCard(location: location)
            }
            .frame(height: 250)
            Label("Macs have no GPS chip, barometer or compass, so those can't be tested. Location comes from nearby Wi-Fi through macOS.",
                  systemImage: "info.circle")
                .font(.caption).foregroundStyle(Theme.tertiaryText)
        }
        .sheet(item: $focus) { test in
            FocusSheet(test: test, keyboard: keyboard, pointer: pointer, done: { focus = nil })
        }
        .onAppear {
            guard !sample else { return }
            sensors.start()
        }
        .onDisappear {
            guard !sample else { return }
            focus = nil
            keyboard.stop()
            sensors.stop()
            camera.stop()
            mic.stop()
            speakers.stop()
        }
    }
}

enum FocusTest: String, Identifiable {
    case keyboard, trackpad, scale
    var id: String { rawValue }
}

/// A test on its own, in a sheet. The sheet blocks the rest of the window, so clicks, scrolls
/// and keys only reach this test until Done.
private struct FocusSheet: View {
    let test: FocusTest
    let keyboard: KeyboardTester
    let pointer: PointerTester
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                if test != .keyboard && pointer.blocking {
                    EscHint(secondsLeft: pointer.secondsLeft)
                } else {
                    Label(test == .keyboard ? "Only this test gets your input. Press Done to finish."
                          : "Only this window gets your input. Press Done or esc to finish.", systemImage: "lock.fill")
                        .font(.callout).foregroundStyle(Theme.secondaryText)
                    Spacer()
                    if test != .keyboard && !InputBlocker.isAllowed {
                        Button("Block whole Mac") { InputBlocker.askForPermission() }
                            .buttonStyle(.plain).foregroundStyle(Theme.accent).font(.callout.weight(.medium))
                            .help("Needs Accessibility. Stops swipes, Mission Control and the cursor during the test.")
                    }
                    Button("Done", action: done).buttonStyle(AccentButtonStyle())
                        .keyboardShortcut(test == .keyboard ? nil : .cancelAction)
                }
            }
            switch test {
            case .keyboard:
                KeyboardCard(keyboard: keyboard, sample: false, live: true, start: {})
            case .trackpad:
                TrackpadCard(pointer: pointer, live: true, sample: false, start: {}).frame(height: 500)
            case .scale:
                ScaleCard(live: true, sample: false, start: {}).frame(height: 440)
            }
        }
        .padding(24)
        .frame(width: test == .keyboard ? 1100 : 760)
        .background(Theme.background)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .onAppear {
            switch test {
            case .keyboard:
                keyboard.onExit = done
                keyboard.start()
            case .trackpad, .scale:
                TrackpadReader.shared.tare = 0
                TrackpadReader.shared.retain()
                pointer.onExit = done
                pointer.startBlocking(feedsTest: test == .trackpad)
            }
        }
        .onDisappear {
            switch test {
            case .keyboard: keyboard.stop()
            case .trackpad, .scale:
                pointer.stopBlocking()
                TrackpadReader.shared.release()
            }
        }
    }
}

// MARK: - Shared pieces

private struct CardHeader: View {
    let title: String
    let icon: String
    var subtitle: String? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 32, height: 32)
                .background(Theme.accentDim, in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

private struct TestCard<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        DashCard(padding: 20) {
            VStack(alignment: .leading, spacing: 14) { content }
                .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(maxHeight: .infinity)
    }
}

private struct TestStatusPill: View {
    let text: String
    var color: Color = Theme.accent
    var pulsing = false
    @State private var on = false

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
                .opacity(pulsing ? (on ? 1 : 0.25) : 1)
                .animation(pulsing ? .easeInOut(duration: 0.7).repeatForever() : .default, value: on)
            Text(text).font(.caption.weight(.medium))
        }
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(color.opacity(0.14), in: Capsule())
        .foregroundStyle(color)
        .onAppear { on = true }
    }
}

// MARK: - Keyboard

private struct KeyboardCard: View {
    let keyboard: KeyboardTester
    let sample: Bool
    /// In the focus sheet, listening for keys.
    let live: Bool
    let start: () -> Void

    private var down: Set<UInt16> { sample ? [0, 55] : keyboard.down }
    private var tested: Set<UInt16> {
        sample ? Set(KeyboardLayout.rows[1...3].flatMap { $0.map(\.code) }).union([0, 55, 49, 56]) : keyboard.tested
    }

    var body: some View {
        let count = tested.intersection(KeyboardLayout.allCodes).count
        let total = KeyboardLayout.allCodes.count
        DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center) {
                    CardHeader(title: "Keyboard", icon: "keyboard",
                               subtitle: "Press every key. Keys you've pressed stay lit. Shortcuts like ⌘Q are caught, so nothing runs.")
                    Spacer()
                    if live {
                        TestStatusPill(text: "Listening", pulsing: true)
                    }
                    Text("\(count) of \(total)")
                        .font(.callout.monospacedDigit().weight(.semibold))
                        .contentTransition(.numericText(value: Double(count)))
                        .animation(.snappy, value: count)
                    if !live {
                        Button("Start test", action: start).buttonStyle(AccentButtonStyle())
                    }
                    Button("Reset") { withAnimation(.snappy) { keyboard.reset() } }
                        .buttonStyle(.plain).foregroundStyle(Theme.secondaryText)
                        .disabled(keyboard.tested.isEmpty)
                }
                ProgressView(value: Double(count), total: Double(total))
                    .tint(Theme.accent)
                    .animation(.snappy, value: count)
                if live {
                    KeyBlockBanner(keyboard: keyboard)
                }
                KeyboardDiagram(down: down, tested: tested, active: live || sample)
                    .frame(height: 262)
                HStack {
                    Text(keyboard.lastKey.isEmpty ? (live ? "Waiting for a key…" : "Press Start test, then type.")
                         : "Last key: \(keyboard.lastKey)")
                        .font(.caption).foregroundStyle(Theme.secondaryText)
                        .contentTransition(.opacity)
                        .animation(.easeOut(duration: 0.15), value: keyboard.lastKey)
                    Spacer()
                    Text("The Touch ID button and some function keys go straight to macOS, so they may not light up.")
                        .font(.caption).foregroundStyle(Theme.tertiaryText)
                }
            }
        }
    }
}

/// While the keyboard test runs: says what's blocked and how to get out.
private struct KeyBlockBanner: View {
    let keyboard: KeyboardTester

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: keyboard.blocksSystemKeys ? "lock.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(keyboard.blocksSystemKeys ? Theme.accent : GaugeColorScale.yellow)
            Text(keyboard.blocksSystemKeys
                 ? "Every key is blocked, including brightness, volume and ⌘Tab. The mouse still works."
                 : "Brightness, volume and other F keys still work, because macOS handles them first. Allow Accessibility to block them too.")
                .font(.callout).foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if keyboard.blocksSystemKeys {
                EscapeHold(progress: keyboard.escapeHold)
            } else {
                Button("Block all keys") {
                    if InputBlocker.isAllowed {
                        keyboard.stop()
                        keyboard.start()
                    } else {
                        InputBlocker.askForPermission()
                    }
                }
                .buttonStyle(AccentButtonStyle())
            }
        }
        .padding(12)
        .background((keyboard.blocksSystemKeys ? Theme.accent : GaugeColorScale.yellow).opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .animation(.snappy, value: keyboard.blocksSystemKeys)
    }
}

/// Big "Press esc to finish" banner while the whole Mac's trackpad and mouse are blocked.
private struct EscHint: View {
    let secondsLeft: Int

    var body: some View {
        HStack(spacing: 16) {
            Text("esc")
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(.black.opacity(0.85))
                .frame(width: 64, height: 44)
                .background(Theme.accent.gradient, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.35), lineWidth: 1))
                .phaseAnimator([false, true]) { key, pressed in
                    key.scaleEffect(pressed ? 0.92 : 1)
                        .offset(y: pressed ? 2 : 0)
                        .shadow(color: Theme.accent.opacity(pressed ? 0.25 : 0.7), radius: pressed ? 4 : 16)
                } animation: { pressed in
                    pressed ? .easeIn(duration: 0.18) : .spring(response: 0.4, dampingFraction: 0.5).delay(0.9)
                }
            VStack(alignment: .leading, spacing: 3) {
                Text("Press esc to finish").font(.title2.weight(.bold))
                Text("Trackpad, mouse and keys are blocked for the whole Mac while you test.")
                    .font(.callout).foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(secondsLeft / 60):\(String(format: "%02d", secondsLeft % 60))")
                    .font(.title3.monospacedDigit().weight(.semibold))
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.snappy, value: secondsLeft)
                Text("ends by itself").font(.caption).foregroundStyle(Theme.tertiaryText)
            }
        }
        .padding(16)
        .background(Theme.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.accent.opacity(0.45), lineWidth: 1.5))
    }
}

/// "Hold esc to finish", filling while esc is held.
private struct EscapeHold: View {
    let progress: Double

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle().stroke(.white.opacity(0.12), lineWidth: 3)
                Circle().trim(from: 0, to: progress)
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("esc").font(.system(size: 8, weight: .bold)).foregroundStyle(progress > 0 ? Theme.accent : Theme.secondaryText)
            }
            .frame(width: 26, height: 26)
            .scaleEffect(progress > 0 ? 1.1 : 1)
            Text(progress > 0 ? "Keep holding…" : "Hold esc 2 s to finish")
                .font(.caption.weight(.medium)).foregroundStyle(Theme.secondaryText)
                .contentTransition(.opacity)
        }
        .animation(.linear(duration: 1 / 30), value: progress)
        .animation(.snappy, value: progress > 0)
    }
}

private struct KeyboardDiagram: View {
    let down: Set<UInt16>
    let tested: Set<UInt16>
    let active: Bool

    private let gap = 6.0

    var body: some View {
        GeometryReader { g in
            let rowHeight = (g.size.height - gap * 5 - 26) / 5
            VStack(spacing: gap) {
                row(KeyboardLayout.rows[0] + [KeyboardLayout.Key(code: 9999, label: "")], width: g.size.width, height: 26)
                ForEach(1..<KeyboardLayout.rows.count, id: \.self) { i in
                    row(KeyboardLayout.rows[i], width: g.size.width, height: rowHeight)
                }
                bottomRow(width: g.size.width, height: rowHeight)
            }
        }
        .opacity(active ? 1 : 0.75)
        .animation(.easeOut(duration: 0.25), value: active)
    }

    private func row(_ keys: [KeyboardLayout.Key], width: Double, height: Double) -> some View {
        let unit = (width - gap * Double(keys.count - 1)) / keys.reduce(0) { $0 + $1.width }
        return HStack(spacing: gap) {
            ForEach(keys) { key in
                if key.code == 9999 {
                    TouchIDKey().frame(width: unit * key.width, height: height)
                } else {
                    KeyCap(label: key.label, isDown: down.contains(key.code), tested: tested.contains(key.code))
                        .frame(width: unit * key.width, height: height)
                }
            }
        }
    }

    private func bottomRow(width: Double, height: Double) -> some View {
        let keys = KeyboardLayout.bottom
        let units = keys.reduce(0) { $0 + $1.width } + 3
        let unit = (width - gap * Double(keys.count + 2)) / units
        let a = KeyboardLayout.arrows
        return HStack(alignment: .bottom, spacing: gap) {
            ForEach(keys) { key in
                KeyCap(label: key.label, isDown: down.contains(key.code), tested: tested.contains(key.code))
                    .frame(width: unit * key.width, height: height)
            }
            KeyCap(label: a.left.label, isDown: down.contains(123), tested: tested.contains(123))
                .frame(width: unit, height: height / 2 - 1)
            VStack(spacing: 2) {
                KeyCap(label: a.up.label, isDown: down.contains(126), tested: tested.contains(126))
                KeyCap(label: a.down.label, isDown: down.contains(125), tested: tested.contains(125))
            }
            .frame(width: unit, height: height)
            KeyCap(label: a.right.label, isDown: down.contains(124), tested: tested.contains(124))
                .frame(width: unit, height: height / 2 - 1)
        }
    }
}

private struct KeyCap: View {
    let label: String
    let isDown: Bool
    let tested: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(isDown ? AnyShapeStyle(Theme.accent.gradient) : AnyShapeStyle(tested ? Theme.accent.opacity(0.2) : .white.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(tested ? Theme.accent.opacity(0.55) : Theme.border))
            .overlay(
                Text(label)
                    .font(.system(size: label.count > 2 ? 10 : 13, weight: .medium))
                    .foregroundStyle(isDown ? .black : tested ? Theme.accent : Theme.secondaryText)
                    .lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 3)
            )
            .shadow(color: Theme.accent.opacity(isDown ? 0.7 : 0), radius: isDown ? 10 : 0)
            .scaleEffect(isDown ? 0.88 : 1)
            .offset(y: isDown ? 1.5 : 0)
            .animation(.spring(response: 0.22, dampingFraction: 0.55), value: isDown)
            .animation(.easeOut(duration: 0.35), value: tested)
    }
}

private struct TouchIDKey: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(.white.opacity(0.03))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border))
            .overlay(Image(systemName: "touchid").font(.system(size: 13)).foregroundStyle(Theme.tertiaryText))
            .help("Touch ID: test it in the Touch ID card below")
    }
}

// MARK: - Trackpad and mouse

@Observable final class PointerTester {
    struct Ripple: Identifiable { let id = UUID(); let point: CGPoint; let button: Int; let word: String }
    struct ForceBurst: Identifiable { let id = UUID(); let point: CGPoint }
    struct Swipe: Identifiable { let id = UUID(); let direction: String }

    var buttonsDown: Set<Int> = []
    var tested: Set<String> = []
    var clickCount = 0
    var ripples: [Ripple] = []
    var scrollDirection: String?
    var forceStage = 0
    var pressure = 0.0
    var bursts: [ForceBurst] = []
    var swipes: [Swipe] = []
    private var lastPoint: CGPoint = .zero
    private var swipeFired = false
    private var lastSwipeAt = Date.distantPast
    /// A tap-to-click presses the trackpad far more lightly than a real click.
    private static let tapGrams = 80.0

    // MARK: Blocking the whole Mac

    /// Size of the test pad, to place click ripples under the finger.
    var padSize: CGSize = .zero
    /// True while the trackpad and mouse are blocked for the rest of the Mac.
    private(set) var blocking = false
    /// Failsafe: the block ends by itself after this, even if esc never arrives.
    static let blockSeconds = 120
    private(set) var secondsLeft = 0
    var onExit: (() -> Void)?
    private var blocker: InputBlocker?
    private var countdown: Timer?

    /// Blocks the cursor, clicks, scrolls, gestures and keys for the whole Mac. Clicks, scrolls
    /// and force clicks feed this test when `feedsTest`; esc ends it.
    func startBlocking(feedsTest: Bool) {
        guard blocker == nil else { return }
        blocker = InputBlocker(types: InputBlocker.pointerTypes + InputBlocker.keyTypes) { [weak self] _, event in
            self?.blocked(event, feedsTest: feedsTest)
        }
        blocking = blocker != nil
        guard blocking else { return }
        secondsLeft = Self.blockSeconds
        countdown = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in
                guard let self else { return }
                self.secondsLeft -= 1
                if self.secondsLeft <= 0 { self.finish() }
            }
        }
    }

    func stopBlocking() {
        blocker?.stop()
        blocker = nil
        countdown?.invalidate()
        countdown = nil
        blocking = false
        buttonsDown = []
        forceStage = 0
    }

    private func finish() {
        guard blocking else { return }
        stopBlocking()
        onExit?()
    }

    /// Where a blocked click lands on the pad: under the first finger, or the middle for a mouse.
    private var ripplePoint: CGPoint {
        if let f = TrackpadReader.shared.fingers.first {
            return CGPoint(x: f.x * padSize.width, y: (1 - f.y) * padSize.height)
        }
        return CGPoint(x: padSize.width / 2, y: padSize.height / 2)
    }

    private func blocked(_ e: NSEvent, feedsTest: Bool) {
        if e.type == .keyDown, e.keyCode == 53 { finish(); return }
        guard feedsTest else { return }
        switch e.type {
        case .leftMouseDown: down(0, at: ripplePoint, clicks: e.clickCount)
        case .leftMouseUp: up(0)
        case .rightMouseDown: down(1, at: ripplePoint, clicks: e.clickCount)
        case .rightMouseUp: up(1)
        case .otherMouseDown: down(e.buttonNumber, at: ripplePoint, clicks: e.clickCount)
        case .otherMouseUp: up(e.buttonNumber)
        case .scrollWheel: scroll(e)
        case .pressure: force(stage: e.stage, pressure: Double(e.pressure))
        default: break
        }
    }

    func down(_ button: Int, at point: CGPoint, clicks: Int) {
        buttonsDown.insert(button)
        tested.insert(Self.name(button))
        clickCount = clicks
        if clicks >= 2 { tested.insert("double") }
        lastPoint = point
        let reader = TrackpadReader.shared
        let tap = button == 0 && clicks == 1 && reader.running && !reader.fingers.isEmpty && reader.grams < Self.tapGrams
        if tap { tested.insert("tap") }
        let word = switch (button, clicks) {
        case (0, 1): tap ? "Tap!" : "Click!"
        case (0, 2): "Double!"
        case (0, _): "Triple!"
        case (1, _): "Right-click!"
        default: "Button \(button + 1)!"
        }
        let ripple = Ripple(point: point, button: button, word: word)
        ripples.append(ripple)
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            ripples.removeAll { $0.id == ripple.id }
        }
    }

    func up(_ button: Int) {
        buttonsDown.remove(button)
        forceStage = 0
        pressure = 0
    }

    /// Records the way the fingers moved (natural scrolling or not).
    /// One swipe animation per gesture: a trackpad swipe from first touch to lift-off (momentum
    /// ignored), or a mouse wheel turn after a short pause.
    func scroll(_ e: NSEvent) {
        if e.phase.contains(.began) || e.phase.contains(.mayBegin) { swipeFired = false }
        guard e.momentumPhase.isEmpty else { return }
        let dx = e.scrollingDeltaX, dy = e.scrollingDeltaY
        guard abs(dx) > 0.5 || abs(dy) > 0.5 else { return }
        let natural = e.isDirectionInvertedFromDevice
        let x = natural ? dx : -dx, y = natural ? dy : -dy // > 0: fingers moved right / down
        let dir = abs(y) >= abs(x) ? (y > 0 ? "down" : "up") : (x > 0 ? "right" : "left")
        tested.insert("scroll-\(dir)")
        let fire = e.phase.isEmpty ? Date.now.timeIntervalSince(lastSwipeAt) > 0.6 : !swipeFired
        guard fire else { return }
        swipeFired = true
        lastSwipeAt = .now
        scrollDirection = dir
        let swipe = Swipe(direction: dir)
        swipes.append(swipe)
        Task {
            try? await Task.sleep(for: .milliseconds(750))
            swipes.removeAll { $0.id == swipe.id }
        }
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            if scrollDirection == dir { scrollDirection = nil }
        }
    }

    func force(stage: Int, pressure: Double) {
        if stage >= 2 { tested.insert("force") }
        if stage >= 2, forceStage < 2 {
            let burst = ForceBurst(point: lastPoint)
            bursts.append(burst)
            Task {
                try? await Task.sleep(for: .milliseconds(900))
                bursts.removeAll { $0.id == burst.id }
            }
        }
        forceStage = stage
        self.pressure = pressure
    }

    static func name(_ button: Int) -> String {
        switch button {
        case 0: "left"
        case 1: "right"
        case 2: "middle"
        default: "button\(button)"
        }
    }
}

/// Catches clicks, scrolls and force clicks inside the test pad.
private struct PointerCapture: NSViewRepresentable {
    let tester: PointerTester

    func makeNSView(context: Context) -> CaptureView {
        let view = CaptureView()
        view.tester = tester
        return view
    }

    func updateNSView(_ view: CaptureView, context: Context) { view.tester = tester }

    final class CaptureView: NSView {
        var tester: PointerTester?
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        private func point(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }
        override func mouseDown(with e: NSEvent) { tester?.down(0, at: point(e), clicks: e.clickCount) }
        override func mouseUp(with e: NSEvent) { tester?.up(0) }
        override func rightMouseDown(with e: NSEvent) { tester?.down(1, at: point(e), clicks: e.clickCount) }
        override func rightMouseUp(with e: NSEvent) { tester?.up(1) }
        override func otherMouseDown(with e: NSEvent) { tester?.down(e.buttonNumber, at: point(e), clicks: e.clickCount) }
        override func otherMouseUp(with e: NSEvent) { tester?.up(e.buttonNumber) }
        override func scrollWheel(with e: NSEvent) { tester?.scroll(e) }
        override func pressureChange(with e: NSEvent) { tester?.force(stage: e.stage, pressure: Double(e.pressure)) }
    }
}

private struct TrackpadCard: View {
    let pointer: PointerTester
    /// In the focus sheet: reads the trackpad and catches clicks.
    let live: Bool
    let sample: Bool
    let start: () -> Void

    private static let sampleFingers = [TrackpadFinger(id: 1, x: 0.34, y: 0.42, size: 1.6),
                                        TrackpadFinger(id: 2, x: 0.62, y: 0.58, size: 1.1)]

    var body: some View {
        let fingers = sample ? Self.sampleFingers : live ? TrackpadReader.shared.fingers : []
        TestCard {
            HStack(alignment: .top) {
                CardHeader(title: "Trackpad & mouse", icon: "hand.point.up.left",
                           subtitle: "Touch, click, right-click, force click, and swipe with two fingers in every direction.")
                Spacer()
                if !live {
                    Button("Start test", action: start).buttonStyle(AccentButtonStyle())
                }
            }
            GeometryReader { g in
                ZStack {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(LinearGradient(colors: [.white.opacity(0.07), .white.opacity(0.03)], startPoint: .top, endPoint: .bottom))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.accent.opacity(fingers.isEmpty ? 0.15 : 0.6), lineWidth: 1.5))
                        .animation(.easeOut(duration: 0.2), value: fingers.isEmpty)
                    if fingers.isEmpty && pointer.ripples.isEmpty {
                        Text(live ? (TrackpadReader.shared.isSupported ? "Touch here" : "Click or scroll here") : "Press Start test to try the trackpad")
                            .font(.callout).foregroundStyle(Theme.tertiaryText)
                            .transition(.opacity)
                    }
                    ForEach(fingers) { f in
                        Circle()
                            .fill(RadialGradient(colors: [Theme.accent, Theme.accent.opacity(0.2)], center: .center, startRadius: 2, endRadius: 26))
                            .frame(width: 26 + f.size * 10, height: 26 + f.size * 10)
                            .shadow(color: Theme.accent.opacity(0.7), radius: 12)
                            .position(x: f.x * g.size.width, y: (1 - f.y) * g.size.height)
                            .transition(.scale(scale: 0.2).combined(with: .opacity))
                    }
                    ForEach(pointer.swipes) { sw in
                        SwipeTrail(direction: sw.direction, size: g.size)
                    }
                    ForEach(pointer.ripples) { r in
                        RippleView(color: r.button == 1 ? Theme.accent2 : Theme.accent, word: r.word).position(r.point)
                    }
                    ForEach(pointer.bursts) { b in
                        ForceBurstView().position(b.point)
                    }
                    if live {
                        PointerCapture(tester: pointer)
                    }
                }
                .animation(.spring(response: 0.18, dampingFraction: 0.8), value: fingers)
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { pointer.padSize = $0 }
            .clipShape(RoundedRectangle(cornerRadius: 14))
            // The pad gives a little under a force click.
            .scaleEffect(pointer.forceStage >= 2 ? 0.98 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.45), value: pointer.forceStage >= 2)
            HStack(spacing: 8) {
                check("Click", "left")
                check("Tap", "tap")
                check("Right-click", "right")
                check("Double", "double")
                check("Force", "force")
                swipes
                Spacer(minLength: 0)
                Text(fingers.isEmpty ? "" : "\(fingers.count) finger\(fingers.count == 1 ? "" : "s")")
                    .font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
            }
            Label("Tip: to right-click, rest two fingers on the trackpad, then tap or click with both. Force click: click, then keep pressing harder.",
                  systemImage: "lightbulb")
                .font(.caption).foregroundStyle(Theme.tertiaryText)
                .lineLimit(2)
        }
    }

    /// "Swipe" with an arrow per direction; each lights up once swiped that way.
    private var swipes: some View {
        let dirs = [("up", "arrow.up"), ("down", "arrow.down"), ("left", "arrow.left"), ("right", "arrow.right")]
        let all = dirs.allSatisfy { pointer.tested.contains("scroll-\($0.0)") }
        return HStack(spacing: 4) {
            Image(systemName: all ? "checkmark.circle.fill" : "circle")
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(all ? Theme.accent : Theme.tertiaryText)
            Text("Swipe").foregroundStyle(all ? Theme.accent : Theme.tertiaryText)
            ForEach(dirs, id: \.0) { dir, icon in
                let done = pointer.tested.contains("scroll-\(dir)")
                let now = pointer.scrollDirection == dir
                Image(systemName: icon)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(done ? Theme.accent : Theme.tertiaryText.opacity(0.7))
                    .scaleEffect(now ? 1.35 : 1)
                    .animation(.spring(response: 0.25, dampingFraction: 0.5), value: now)
                    .animation(.easeOut(duration: 0.25), value: done)
            }
        }
        .font(.caption.weight(.medium))
        .lineLimit(1)
        .fixedSize()
    }

    private func check(_ title: String, _ key: String) -> some View {
        let done = pointer.tested.contains(key)
        let live = (key == "left" && pointer.buttonsDown.contains(0)) || (key == "right" && pointer.buttonsDown.contains(1))
            || (key == "force" && pointer.forceStage >= 2) || pointer.scrollDirection.map { "scroll-\($0)" == key } == true
        return HStack(spacing: 4) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .contentTransition(.symbolEffect(.replace))
            Text(title)
        }
        .font(.caption.weight(.medium))
        .lineLimit(1)
        .fixedSize()
        .foregroundStyle(done ? Theme.accent : Theme.tertiaryText)
        .scaleEffect(live ? 1.12 : 1)
        .animation(.spring(response: 0.25, dampingFraction: 0.5), value: live)
        .animation(.easeOut(duration: 0.25), value: done)
    }
}

/// Force click: a heavier shockwave in the theme's second color, with "Force click!" floating up.
private struct ForceBurstView: View {
    @State private var go = false

    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [Theme.accent2.opacity(0.75), Theme.accent.opacity(0)],
                                     center: .center, startRadius: 0, endRadius: 60))
                .frame(width: 120, height: 120)
                .scaleEffect(go ? 1.5 : 0.3)
                .opacity(go ? 0 : 1)
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .stroke(i == 1 ? Theme.accent : Theme.accent2, lineWidth: 4 - Double(i))
                    .frame(width: 56, height: 56)
                    .scaleEffect(go ? 1.6 + 0.55 * Double(i) : 0.2)
                    .opacity(go ? 0 : 1)
                    .animation(.easeOut(duration: 0.75).delay(0.07 * Double(i)), value: go)
            }
            Text("Force click!")
                .font(.system(size: 15, weight: .black, design: .rounded))
                .foregroundStyle(Theme.accent2)
                .shadow(color: Theme.accent2.opacity(0.8), radius: 6)
                .offset(y: go ? -72 : -24)
                .scaleEffect(go ? 1.15 : 0.6)
                .opacity(go ? 0 : 1)
        }
        .allowsHitTesting(false)
        .onAppear { withAnimation(.easeOut(duration: 0.85)) { go = true } }
    }
}

/// Two-finger swipe: chevrons sweep across the pad the way the fingers moved.
private struct SwipeTrail: View {
    let direction: String
    let size: CGSize
    @State private var go = false

    var body: some View {
        let (vx, vy, angle): (Double, Double, Double) = switch direction {
        case "left": (-1, 0, 180)
        case "up": (0, -1, -90)
        case "down": (0, 1, 90)
        default: (1, 0, 0)
        }
        let span = (vx != 0 ? size.width : size.height) * 0.32
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                Image(systemName: "chevron.right")
                    .font(.system(size: 44, weight: .heavy))
                    .foregroundStyle(Theme.accent.opacity(0.95 - 0.28 * Double(i)))
                    .rotationEffect(.degrees(angle))
                    .offset(x: vx * ((go ? span : -span) - Double(i) * 30),
                            y: vy * ((go ? span : -span) - Double(i) * 30))
            }
        }
        .shadow(color: Theme.accent.opacity(0.6), radius: 10)
        .opacity(go ? 0 : 1)
        .allowsHitTesting(false)
        .onAppear { withAnimation(.easeIn(duration: 0.7)) { go = true } }
    }
}

/// Click ring plus a word ("Click!", "Tap!", "Double!", "Right-click!") that pops and floats up.
private struct RippleView: View {
    let color: Color
    let word: String
    @State private var grow = false

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(color, lineWidth: 3)
                .frame(width: 90, height: 90)
                .scaleEffect(grow ? 1 : 0.1)
                .opacity(grow ? 0 : 1)
            Text(word)
                .font(.system(size: 15, weight: .black, design: .rounded))
                .foregroundStyle(color)
                .shadow(color: color.opacity(0.7), radius: 6)
                .scaleEffect(grow ? 1.1 : 0.5)
                .offset(y: grow ? -62 : -30)
                .opacity(grow ? 0 : 1)
                .animation(.easeOut(duration: 0.9), value: grow)
        }
        .onAppear { withAnimation(.easeOut(duration: 0.6)) { grow = true } }
        .allowsHitTesting(false)
    }
}

// MARK: - Scale

private struct ScaleCard: View {
    /// In the focus sheet: reads the trackpad.
    let live: Bool
    let sample: Bool
    let start: () -> Void

    private var reader: TrackpadReader { .shared }

    private static let maxGrams = 600.0

    var body: some View {
        let touching = sample || (live && !reader.fingers.isEmpty)
        let supported = sample || reader.isSupported
        let shown = sample ? 186 : touching ? reader.net : 0
        let f = min(shown / Self.maxGrams, 1)
        TestCard {
            HStack(alignment: .top) {
                CardHeader(title: "Trackpad scale", icon: "scalemass",
                           subtitle: "Just for fun. Keep one finger resting on the trackpad, press Zero, then set something light on the trackpad.")
                Spacer()
                if live {
                    Button("Zero") { reader.tare = reader.grams }
                        .buttonStyle(AccentButtonStyle())
                        .disabled(!touching)
                } else {
                    Button("Start scale", action: start).buttonStyle(AccentButtonStyle())
                }
            }
            if supported {
                ZStack {
                    ScaleDial(fraction: f)
                        .frame(width: 230, height: 130)
                        .offset(y: -36)
                    VStack(spacing: 2) {
                        Text("\(Int(shown.rounded()))")
                            .font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                            .contentTransition(.numericText(value: shown))
                            .animation(.snappy(duration: 0.2), value: Int(shown.rounded()))
                        Text("grams").font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                    .offset(y: 46)
                    // Weighing platform sinks a little under load.
                    Capsule()
                        .fill(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom))
                        .frame(width: 220, height: 10)
                        .offset(y: 104 + f * 8)
                        .shadow(color: Theme.accent.opacity(touching ? 0.3 + 0.4 * f : 0), radius: 10)
                        .animation(.spring(response: 0.3, dampingFraction: 0.55), value: f)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Text(touching ? "Rough estimate, around ±20 g. Only for small things; don't press hard on the glass."
                     : live ? "Rest a finger on the trackpad to start." : "Press Start scale, then rest a finger on the trackpad.")
                    .font(.caption).foregroundStyle(Theme.tertiaryText)
            } else {
                Label("This Mac's trackpad doesn't report force.", systemImage: "hand.raised.slash")
                    .font(.callout).foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

private struct ScaleDial: View {
    let fraction: Double

    var body: some View {
        ZStack {
            Circle()
                .trim(from: 0.5, to: 1)
                .stroke(.white.opacity(0.08), style: StrokeStyle(lineWidth: 12, lineCap: .round))
            Circle()
                .trim(from: 0.5, to: 0.5 + 0.5 * fraction)
                .stroke(AngularGradient(stops: [.init(color: Theme.accent, location: 0.5), .init(color: Theme.accent2, location: 1)],
                                        center: .center),
                        style: StrokeStyle(lineWidth: 12, lineCap: .round))
            ForEach(0..<7) { i in
                Capsule().fill(.white.opacity(0.25)).frame(width: 2, height: 8)
                    .offset(y: -100)
                    .rotationEffect(.degrees(-90 + Double(i) * 30))
            }
            Capsule()
                .fill(.white)
                .frame(width: 4, height: 92)
                .offset(y: -46)
                .rotationEffect(.degrees(-90 + 180 * fraction))
                .shadow(color: .black.opacity(0.4), radius: 3)
            Circle().fill(.white).frame(width: 12, height: 12)
        }
        .frame(width: 230, height: 230)
        .frame(width: 230, height: 130, alignment: .top)
        .animation(.spring(response: 0.35, dampingFraction: 0.6), value: fraction)
    }
}

// MARK: - Touch ID

private struct TouchIDCard: View {
    let sample: Bool

    enum Phase: Equatable { case idle, scanning, passed, failed(String) }
    @State private var phase: Phase = .idle
    @State private var shake = 0
    @State private var scanStart = Date.now

    var body: some View {
        let available = sample || TouchIDTester.isAvailable
        TestCard {
            CardHeader(title: "Touch ID", icon: "touchid",
                       subtitle: "Press Test, then touch the Touch ID button on your keyboard. Statsly only learns whether it matched.")
            VStack(spacing: 16) {
                TouchIDSensor(phase: phase, scanStart: scanStart)
                    .frame(width: 150, height: 150)
                    .keyframeAnimator(initialValue: 0.0, trigger: shake) { view, x in view.offset(x: x) } keyframes: { _ in
                        KeyframeTrack {
                            SpringKeyframe(-12, duration: 0.07)
                            SpringKeyframe(10, duration: 0.07)
                            SpringKeyframe(-6, duration: 0.07)
                            SpringKeyframe(0, duration: 0.1)
                        }
                    }
                HStack(spacing: 12) {
                    statusPill
                    if available {
                        Button(phase == .scanning ? "Waiting…" : phase == .idle ? "Test Touch ID" : "Test again") { run() }
                            .buttonStyle(AccentButtonStyle())
                            .disabled(phase == .scanning)
                    }
                }
                .animation(.snappy, value: phase)
                if !available {
                    Text(TouchIDTester.unavailableReason).font(.caption).foregroundStyle(Theme.secondaryText)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { if sample { phase = .passed } }
    }

    private var statusPill: some View {
        let (text, icon, color): (String, String, Color) = switch phase {
        case .idle: ("Not tested", "circle.dashed", Theme.secondaryText)
        case .scanning: ("Touch the sensor", "hand.point.up", Theme.accent)
        case .passed: ("Fingerprint read", "checkmark.circle.fill", Theme.accent)
        case .failed(let why): (why, "xmark.circle.fill", GaugeColorScale.red)
        }
        return Label(text, systemImage: icon)
            .font(.callout.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(color.opacity(0.13), in: Capsule())
    }

    private func run() {
        scanStart = .now
        withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { phase = .scanning }
        Task {
            let result = await TouchIDTester.run()
            withAnimation(.spring(response: 0.45, dampingFraction: 0.6)) {
                switch result {
                case .passed: phase = .passed
                case .failed(let why), .unavailable(let why): phase = .failed(why)
                }
            }
            if case .failed = phase { shake += 1 }
        }
    }
}

/// The sensor drawing: fingerprint in a ring. While scanning, the ring spins, pulses spread out
/// and the ridges light up and fade; on a match it fills green, on a miss red.
private struct TouchIDSensor: View {
    let phase: TouchIDCard.Phase
    let scanStart: Date

    private var color: Color {
        if case .failed = phase { return GaugeColorScale.red }
        return Theme.accent
    }

    var body: some View {
        TimelineView(.animation(paused: phase != .scanning)) { context in
            let t = phase == .scanning ? context.date.timeIntervalSince(scanStart) : 0
            let lit: Double = switch phase {
            case .idle: 0
            case .scanning: 0.35 + 0.45 * (0.5 - 0.5 * cos(t * 3))
            case .passed, .failed: 1
            }
            ZStack {
                // Pulses spreading out while scanning.
                if phase == .scanning {
                    ForEach(0..<2, id: \.self) { i in
                        let p = (t / 1.4 + Double(i) * 0.5).truncatingRemainder(dividingBy: 1)
                        Circle().stroke(color.opacity(0.5 * (1 - p)), lineWidth: 2)
                            .scaleEffect(0.82 + 0.3 * p)
                    }
                }
                Circle().fill(color.opacity(0.06 + 0.1 * lit))
                    .padding(10)
                // Track and progress ring.
                Circle().stroke(.white.opacity(0.08), lineWidth: 5).padding(10)
                Circle()
                    .trim(from: 0, to: phase == .scanning ? 0.28 : (phase == .idle ? 0 : 1))
                    .stroke(color.gradient, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90 + t * 240))
                    .padding(10)
                    .shadow(color: color.opacity(0.5 * lit), radius: 8)
                fingerprint(lit: lit)
                    .frame(width: 70, height: 70)
            }
        }
    }

    private func fingerprint(lit: Double) -> some View {
        let glyph = Image(systemName: "touchid").resizable().scaledToFit().fontWeight(.light)
        return ZStack {
            glyph.foregroundStyle(.white.opacity(0.16))
            glyph.foregroundStyle(color.gradient)
                .mask(alignment: .bottom) {
                    GeometryReader { g in
                        Rectangle().frame(height: g.size.height * lit).frame(maxHeight: .infinity, alignment: .bottom)
                    }
                }
                .shadow(color: color.opacity(0.6 * lit), radius: 10)
        }
    }
}

// MARK: - Sensors

private struct SensorsCard: View {
    let feed: SensorFeed
    let sample: Bool

    private var lux: Double? { sample ? 43 : feed.lux }
    private var angle: Int? { sample ? 118 : feed.lidAngle }
    private var hasLight: Bool { sample || feed.hasLight }
    private var hasLid: Bool { sample || feed.hasLid }

    var body: some View {
        TestCard {
            CardHeader(title: "Sensors", icon: "sensor", subtitle: "Live readings. Cover the camera area or tilt the screen to see them move.")
            HStack(spacing: 18) {
                VStack(spacing: 10) {
                    LightBulb(level: lightLevel)
                        .frame(width: 96, height: 96)
                    Text(hasLight ? lux.map { "\(Int($0.rounded())) lux" } ?? "—" : "Not available")
                        .font(.title3.weight(.semibold)).monospacedDigit()
                        .contentTransition(.numericText(value: lux ?? 0))
                        .animation(.snappy, value: Int(lux ?? 0))
                    Text("Ambient light").font(.caption).foregroundStyle(Theme.secondaryText)
                }
                .frame(maxWidth: .infinity)
                Divider().overlay(Theme.border)
                VStack(spacing: 10) {
                    LidDrawing(angle: Double(angle ?? 0), live: angle != nil)
                        .frame(width: 140, height: 96)
                    Text(hasLid ? angle.map { "\($0)°" } ?? "—" : "Not available")
                        .font(.title3.weight(.semibold)).monospacedDigit()
                        .contentTransition(.numericText(value: Double(angle ?? 0)))
                        .animation(.snappy, value: angle)
                    Text("Lid angle").font(.caption).foregroundStyle(Theme.secondaryText)
                }
                .frame(maxWidth: .infinity)
            }
            .frame(maxHeight: .infinity)
        }
    }

    /// Lux on a log scale: 1 lux dim room … 10,000 lux daylight.
    private var lightLevel: Double {
        guard let lux else { return 0 }
        return min(log10(max(lux, 1)) / 4, 1)
    }
}

private struct LightBulb: View {
    let level: Double

    var body: some View {
        ZStack {
            Circle().fill(Theme.accent2.opacity(0.08 + 0.3 * level))
                .scaleEffect(0.6 + 0.5 * level)
                .blur(radius: 10)
            ForEach(0..<8) { i in
                Capsule().fill(Theme.accent2.opacity(0.2 + 0.8 * level))
                    .frame(width: 3, height: 10 + 8 * level)
                    .offset(y: -30 - 6 * level)
                    .rotationEffect(.degrees(Double(i) * 45))
            }
            Image(systemName: "sun.max.fill")
                .font(.system(size: 30))
                .foregroundStyle(Theme.accent2.opacity(0.4 + 0.6 * level))
                .symbolEffect(.pulse, options: .repeating, isActive: level > 0.05)
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.7), value: level)
    }
}

private struct LidDrawing: View {
    let angle: Double
    let live: Bool

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            // Base
            RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.25))
                .frame(width: 100, height: 7)
                .offset(x: 40, y: 0)
            // Lid swings around the hinge.
            RoundedRectangle(cornerRadius: 3)
                .fill(Theme.accent.gradient)
                .frame(width: 96, height: 6)
                .rotationEffect(.degrees(-min(max(angle, 0), 180)), anchor: .leading)
                .offset(x: 40, y: 0)
                .shadow(color: Theme.accent.opacity(live ? 0.5 : 0), radius: 8)
            Circle().fill(.white).frame(width: 9, height: 9).offset(x: 36, y: 1)
        }
        .frame(width: 140, height: 96, alignment: .bottomLeading)
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: angle)
    }
}

// MARK: - Camera

private struct CameraCard: View {
    let camera: CameraTester

    var body: some View {
        TestCard {
            HStack {
                CardHeader(title: "Camera", icon: "camera", subtitle: camera.state == .running ? camera.cameraName : "Live preview only. Nothing is recorded.")
                Spacer()
                Button(camera.state == .running ? "Stop" : "Start") {
                    if camera.state == .running { camera.stop() } else { Task { await camera.start() } }
                }
                .buttonStyle(AccentButtonStyle())
                .disabled(camera.state == .asking)
            }
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(.black.opacity(0.35))
                if camera.state == .running {
                    CameraPreview(session: camera.session)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: camera.state == .denied ? "video.slash" : "video")
                            .font(.system(size: 28)).foregroundStyle(Theme.tertiaryText)
                            .symbolEffect(.pulse, isActive: camera.state == .asking)
                        Text(message).font(.caption).foregroundStyle(Theme.secondaryText).multilineTextAlignment(.center)
                        if camera.state == .denied {
                            Button("Open System Settings") {
                                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
                            }
                            .buttonStyle(.plain).foregroundStyle(Theme.accent).font(.caption.weight(.medium))
                        }
                    }
                    .padding()
                }
            }
            .animation(.easeOut(duration: 0.3), value: camera.state)
        }
    }

    private var message: String {
        switch camera.state {
        case .denied: "Statsly isn't allowed to use the camera."
        case .none: "No camera found."
        case .asking: "Waiting for permission…"
        default: "Press Start to see the camera."
        }
    }
}

private struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

// MARK: - Microphone

private struct MicrophoneCard: View {
    let mic: MicrophoneTester
    let sample: Bool

    var body: some View {
        let levels = sample ? (0..<48).map { 0.25 + 0.5 * abs(sin(Double($0) / 3)) } : mic.levels
        let running = sample || mic.state == .running
        TestCard {
            HStack {
                CardHeader(title: "Microphone", icon: "mic", subtitle: running && !sample ? mic.deviceName : "Speak or clap. Nothing is recorded.")
                Spacer()
                Button(mic.state == .running ? "Stop" : "Start") {
                    if mic.state == .running { mic.stop() } else { Task { await mic.start() } }
                }
                .buttonStyle(AccentButtonStyle())
                .disabled(mic.state == .asking)
            }
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(.black.opacity(0.25))
                HStack(alignment: .center, spacing: 3) {
                    ForEach(levels.indices, id: \.self) { i in
                        Capsule()
                            .fill(Theme.accent.mix(with: Theme.accent2, by: levels[i]).gradient)
                            .frame(width: 5, height: max(4, levels[i] * 150))
                    }
                }
                .animation(.linear(duration: 0.05), value: levels)
                .opacity(running ? 1 : 0.3)
                if mic.state == .denied {
                    VStack(spacing: 6) {
                        Text("Statsly isn't allowed to use the microphone.").font(.caption)
                        Button("Open System Settings") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                        }
                        .buttonStyle(.plain).foregroundStyle(Theme.accent).font(.caption.weight(.medium))
                    }
                    .padding(10).background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
                } else if mic.state == .failed {
                    Text("Couldn't open the microphone.").font(.caption).foregroundStyle(Theme.secondaryText)
                }
            }
        }
    }
}

// MARK: - Speakers

private struct SpeakersCard: View {
    let speakers: SpeakerTester

    var body: some View {
        TestCard {
            CardHeader(title: "Speakers", icon: "speaker.wave.2", subtitle: "Plays a short tone. Check the volume first.")
            HStack(spacing: 10) {
                ForEach(SpeakerTester.Side.allCases) { side in
                    let on = speakers.playing == side
                    Button { speakers.play(side) } label: {
                        VStack(spacing: 8) {
                            Image(systemName: icon(side))
                                .font(.system(size: 24))
                                .symbolEffect(.variableColor.iterative, options: .repeating, isActive: on)
                                .scaleEffect(x: side == .left ? -1 : 1)
                                .frame(height: 30)
                            Text(side.rawValue).font(.caption.weight(.medium))
                        }
                        .frame(maxWidth: .infinity, minHeight: 84)
                        .background(on ? Theme.accent.opacity(0.18) : .white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(on ? Theme.accent : Theme.border))
                        .foregroundStyle(on ? Theme.accent : Theme.secondaryText)
                        .scaleEffect(on ? 1.04 : 1)
                        .contentShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .animation(.spring(response: 0.3, dampingFraction: 0.6), value: on)
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func icon(_ side: SpeakerTester.Side) -> String {
        switch side {
        case .left: "speaker.wave.3.fill"
        case .right: "speaker.wave.3.fill"
        case .both: "hifispeaker.2.fill"
        }
    }
}

// MARK: - Display

private struct DisplayCard: View {
    @State private var hover = false

    var body: some View {
        TestCard {
            CardHeader(title: "Display", icon: "display", subtitle: "Full-screen colors to spot dead or stuck pixels.")
            HStack(spacing: 5) {
                ForEach(DisplayTester.colors.indices, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 5)
                        .fill(Color(nsColor: DisplayTester.colors[i].0))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.border))
                        .frame(height: hover ? 46 : 34)
                        .offset(y: hover ? Double(i % 2 == 0 ? -3 : 3) : 0)
                        .animation(.spring(response: 0.35, dampingFraction: 0.55).delay(Double(i) * 0.03), value: hover)
                }
            }
            .frame(maxHeight: .infinity)
            Button("Start color test") {
                DisplayTester.show(on: NSApp.keyWindow?.screen ?? NSScreen.main)
            }
            .buttonStyle(AccentButtonStyle())
        }
        .onHover { hover = $0 }
    }
}

// MARK: - Location

private struct LocationCard: View {
    let location: LocationTester
    @State private var reveal = false
    @State private var ping = false

    var body: some View {
        TestCard {
            CardHeader(title: "Location", icon: "location", subtitle: "Checks Location Services can find this Mac. Shown here only, never saved.")
            HStack(spacing: 14) {
                ZStack {
                    ForEach(0..<2) { i in
                        Circle().stroke(Theme.accent.opacity(0.6), lineWidth: 1.5)
                            .scaleEffect(ping ? 1 : 0.2)
                            .opacity(location.state == .locating || location.state == .asking ? (ping ? 0 : 1) : 0)
                            .animation(location.state == .locating || location.state == .asking
                                       ? .easeOut(duration: 1.4).repeatForever(autoreverses: false).delay(Double(i) * 0.7) : .default, value: ping)
                    }
                    Image(systemName: location.state == .found ? "location.fill" : "location")
                        .font(.system(size: 22))
                        .foregroundStyle(location.state == .found ? Theme.accent : Theme.secondaryText)
                        .contentTransition(.symbolEffect(.replace))
                }
                .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.callout.weight(.semibold))
                    if let loc = location.location, location.state == .found {
                        Text("Accurate to about \(Int(loc.horizontalAccuracy.rounded())) m").font(.caption).foregroundStyle(Theme.secondaryText)
                        HStack(spacing: 6) {
                            Text(reveal ? String(format: "%.4f, %.4f", loc.coordinate.latitude, loc.coordinate.longitude) : "•••••, •••••")
                                .font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
                                .textSelection(.enabled)
                            Button { reveal.toggle() } label: { Image(systemName: reveal ? "eye.slash" : "eye") }
                                .buttonStyle(.plain).foregroundStyle(Theme.tertiaryText).help(reveal ? "Hide" : "Show")
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity)
            HStack {
                Button(location.state == .found ? "Check again" : "Find this Mac") {
                    reveal = false
                    ping = false
                    location.locate()
                    Task { try? await Task.sleep(for: .milliseconds(30)); ping = true }
                }
                .buttonStyle(AccentButtonStyle())
                .disabled(location.state == .locating || location.state == .asking)
                if location.state == .denied {
                    Button("Open System Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!)
                    }
                    .buttonStyle(.plain).foregroundStyle(Theme.accent).font(.caption.weight(.medium))
                }
            }
        }
        .onDisappear { location.clear() }
    }

    private var title: String {
        switch location.state {
        case .idle: "Not checked yet"
        case .asking: "Waiting for permission…"
        case .locating: "Finding this Mac…"
        case .found: "Location Services work"
        case .denied: "Statsly isn't allowed to use Location"
        case .off: "Location Services are off"
        case .failed: "Couldn't find this Mac"
        }
    }
}
