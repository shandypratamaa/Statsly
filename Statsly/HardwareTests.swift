import AppKit
import ApplicationServices
import AVFoundation
import CoreLocation
import IOKit.hid
import LocalAuthentication
import Synchronization

// Hardware Test engines. Each one starts only when the user starts its test, stops when the
// Hardware Test page goes away, and keeps nothing: no recordings, no saved readings.

// MARK: - Trackpad (fingers and force)

/// One finger on the trackpad. Position is 0...1 with y going up.
struct TrackpadFinger: Identifiable, Equatable, Sendable {
    let id: Int32
    var x: Double
    var y: Double
    var size: Double
}

private struct TrackpadFrame: Sendable {
    var fingers: [TrackpadFinger] = []
    /// Force on the whole trackpad, in grams (as the trackpad reports it).
    var grams: Double = 0
    var time: Double = 0
}

nonisolated private let trackpadFrame = Mutex(TrackpadFrame())

/// Contact-frame callback from MultitouchSupport (runs on its own thread).
/// Touch layout (96 bytes): id at 16, state at 20, normalized x/y at 32/36, total at 48, force at 52.
private nonisolated func trackpadCallback(_ device: UnsafeMutableRawPointer?, _ touches: UnsafeMutableRawPointer?,
                                          _ count: Int32, _ timestamp: Double, _ frame: Int32) -> Int32 {
    var next = TrackpadFrame(time: ProcessInfo.processInfo.systemUptime)
    if let touches, count > 0 {
        for i in 0..<Int(min(count, 11)) {
            let t = touches.advanced(by: i * 96)
            let state = t.load(fromByteOffset: 20, as: Int32.self)
            guard (3...5).contains(state) else { continue } // hovering, touching, still touching
            let grams = Double(t.load(fromByteOffset: 52, as: Float.self))
            next.grams = max(next.grams, grams.isFinite ? grams : 0)
            next.fingers.append(TrackpadFinger(id: t.load(fromByteOffset: 16, as: Int32.self),
                                               x: Double(t.load(fromByteOffset: 32, as: Float.self)),
                                               y: Double(t.load(fromByteOffset: 36, as: Float.self)),
                                               size: Double(t.load(fromByteOffset: 48, as: Float.self))))
        }
    }
    trackpadFrame.withLock { $0 = next }
    return 0
}

/// Reads the built-in trackpad through Apple's private MultitouchSupport framework (loaded with
/// dlopen, so nothing breaks if it changes). Gives finger positions without clicking and the
/// force on the pad, which also drives the trackpad scale.
@Observable final class TrackpadReader {
    static let shared = TrackpadReader()

    private(set) var fingers: [TrackpadFinger] = []
    /// Raw force in grams, including the finger itself.
    private(set) var grams: Double = 0
    /// Grams to subtract (Zero button on the scale).
    var tare: Double = 0
    private(set) var running = false

    var isSupported: Bool { api != nil }
    var net: Double { max(grams - tare, 0) }

    private typealias Callback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
    private struct API {
        let device: UnsafeMutableRawPointer
        let register: @convention(c) (UnsafeMutableRawPointer, Callback) -> Void
        let unregister: @convention(c) (UnsafeMutableRawPointer, Callback) -> Void
        let start: @convention(c) (UnsafeMutableRawPointer, Int32) -> Int32
        let stop: @convention(c) (UnsafeMutableRawPointer) -> Int32
    }

    private let api: API? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW),
              let create = dlsym(handle, "MTDeviceCreateDefault"),
              let register = dlsym(handle, "MTRegisterContactFrameCallback"),
              let unregister = dlsym(handle, "MTUnregisterContactFrameCallback"),
              let start = dlsym(handle, "MTDeviceStart"),
              let stop = dlsym(handle, "MTDeviceStop"),
              let device = unsafeBitCast(create, to: (@convention(c) () -> UnsafeMutableRawPointer?).self)()
        else { return nil }
        return API(device: device,
                   register: unsafeBitCast(register, to: (@convention(c) (UnsafeMutableRawPointer, Callback) -> Void).self),
                   unregister: unsafeBitCast(unregister, to: (@convention(c) (UnsafeMutableRawPointer, Callback) -> Void).self),
                   start: unsafeBitCast(start, to: (@convention(c) (UnsafeMutableRawPointer, Int32) -> Int32).self),
                   stop: unsafeBitCast(stop, to: (@convention(c) (UnsafeMutableRawPointer) -> Int32).self))
    }()

    private var users = 0
    private var timer: Timer?

    /// Start reading; balanced by `release()`. Several cards can share one reader.
    func retain() {
        users += 1
        guard users == 1, let api else { return }
        api.register(api.device, trackpadCallback)
        _ = api.start(api.device, 0)
        running = true
        timer = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { _ in
            MainActor.assumeIsolated { TrackpadReader.shared.pull() }
        }
    }

    func release() {
        users = max(users - 1, 0)
        guard users == 0, let api, running else { return }
        timer?.invalidate()
        timer = nil
        api.unregister(api.device, trackpadCallback)
        _ = api.stop(api.device)
        running = false
        fingers = []
        grams = 0
    }

    private func pull() {
        let frame = trackpadFrame.withLock { $0 }
        // No frame for a moment means every finger lifted.
        let fresh = ProcessInfo.processInfo.systemUptime - frame.time < 0.2
        let newFingers = fresh ? frame.fingers : []
        let newGrams = fresh && !newFingers.isEmpty ? frame.grams : 0
        if newFingers != fingers { fingers = newFingers }
        if abs(newGrams - grams) > 0.5 || (newGrams == 0 && grams != 0) { grams = newGrams }
    }
}

// MARK: - Sensors: ambient light and lid angle

/// Ambient light sensor (IOHID event system, private SPI via dlsym) and the lid angle sensor
/// on newer MacBooks (HID feature report). Both read-only.
nonisolated final class MacSensors: @unchecked Sendable {
    private typealias CreateFn = @convention(c) (CFAllocator?) -> UnsafeMutableRawPointer?
    private typealias SetMatchingFn = @convention(c) (UnsafeMutableRawPointer, CFDictionary) -> Int32
    private typealias CopyServicesFn = @convention(c) (UnsafeMutableRawPointer) -> Unmanaged<CFArray>?
    private typealias CopyEventFn = @convention(c) (UnsafeRawPointer, Int64, Int32, Int64) -> UnsafeMutableRawPointer?
    private typealias GetFloatFn = @convention(c) (UnsafeMutableRawPointer, Int32) -> Double

    private static let lightEventType: Int64 = 12 // kIOHIDEventTypeAmbientLightSensor

    private var lightService: AnyObject?
    private var copyEvent: CopyEventFn?
    private var getFloat: GetFloatFn?
    private var client: UnsafeMutableRawPointer?
    private var lidDevice: IOHIDDevice?
    private var manager: IOHIDManager?

    init() {
        func symbol<T>(_ name: String, as: T.Type) -> T? {
            guard let pointer = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
            return unsafeBitCast(pointer, to: T.self)
        }
        if let create = symbol("IOHIDEventSystemClientCreate", as: CreateFn.self),
           let setMatching = symbol("IOHIDEventSystemClientSetMatching", as: SetMatchingFn.self),
           let copyServices = symbol("IOHIDEventSystemClientCopyServices", as: CopyServicesFn.self),
           let client = create(kCFAllocatorDefault) {
            // Apple vendor usage page 0xff00, usage 4 = ambient light sensor.
            _ = setMatching(client, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 4] as CFDictionary)
            self.client = client
            lightService = (copyServices(client)?.takeRetainedValue() as? [AnyObject])?.first
            copyEvent = symbol("IOHIDServiceClientCopyEvent", as: CopyEventFn.self)
            getFloat = symbol("IOHIDEventGetFloatValue", as: GetFloatFn.self)
        }

        // Lid angle sensor: Apple vendor 0x05AC, product 0x8104, sensor page 0x20, usage 0x8A.
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: 0x05AC, kIOHIDProductIDKey: 0x8104,
                                                "PrimaryUsagePage": 0x20, "PrimaryUsage": 0x8A] as CFDictionary)
        if IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess,
           let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> {
            lidDevice = devices.first
            self.manager = manager
        }
    }

    deinit {
        if let manager { IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone)) }
        if let client { Unmanaged<AnyObject>.fromOpaque(client).release() }
    }

    var hasLight: Bool { lightService != nil }
    var hasLid: Bool { lidDevice != nil }

    /// Ambient light in lux, roughly.
    func lux() -> Double? {
        guard let lightService, let copyEvent, let getFloat else { return nil }
        let ref = UnsafeRawPointer(Unmanaged.passUnretained(lightService).toOpaque())
        guard let event = copyEvent(ref, Self.lightEventType, 0, 0) else { return nil }
        defer { Unmanaged<AnyObject>.fromOpaque(event).release() }
        let value = getFloat(event, Int32(Self.lightEventType << 16))
        return value.isFinite ? max(value, 0) : nil
    }

    /// Lid opening in degrees (0 = closed).
    func lidAngle() -> Int? {
        guard let lidDevice else { return nil }
        var report = [UInt8](repeating: 0, count: 8)
        var length = report.count
        guard IOHIDDeviceGetReport(lidDevice, kIOHIDReportTypeFeature, 1, &report, &length) == kIOReturnSuccess,
              length >= 3 else { return nil }
        return Int(report[1]) | Int(report[2]) << 8
    }
}

/// Polls the sensors a few times a second while the page is open.
@Observable final class SensorFeed {
    private(set) var lux: Double?
    private(set) var lidAngle: Int?
    private(set) var hasLight = false
    private(set) var hasLid = false
    private var sensors: MacSensors?
    private var timer: Timer?

    func start() {
        guard timer == nil else { return }
        let sensors = sensors ?? MacSensors()
        self.sensors = sensors
        hasLight = sensors.hasLight
        hasLid = sensors.hasLid
        read()
        timer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.read() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func read() {
        guard let sensors else { return }
        let l = sensors.lux(), a = sensors.lidAngle()
        if l != lux { lux = l }
        if a != lidAngle { lidAngle = a }
    }
}

// MARK: - Keyboard

/// The system-wide input tap while a test blocks input (main run loop only).
nonisolated(unsafe) private var inputTapPort: CFMachPort?

/// Event-tap callback. Runs on the main run loop; hands the event to the active test and
/// swallows it so nothing else on the Mac reacts.
private nonisolated func inputTapCallback(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent,
                                          _ info: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let port = inputTapPort { CGEvent.tapEnable(tap: port, enable: true) }
        return Unmanaged.passUnretained(event)
    }
    nonisolated(unsafe) let cgEvent = event
    let swallow = MainActor.assumeIsolated { InputBlocker.active?.receive(type, cgEvent) ?? false }
    return swallow ? nil : Unmanaged.passUnretained(event)
}

/// Blocks input for the whole Mac with a system event tap (needs Accessibility) and passes
/// each blocked event to a test. Only one at a time. If Statsly hangs, macOS turns the tap
/// off by itself; if Statsly quits, it goes away.
final class InputBlocker {
    static weak var active: InputBlocker?

    static var isAllowed: Bool { AXIsProcessTrusted() }

    /// Shows the macOS Accessibility prompt (or opens the setting if it was turned down).
    static func askForPermission() {
        let asked = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        if !asked {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        }
    }

    static let keyTypes: [UInt32] = [10, 11, 12, 14] // key down/up, modifiers, system-defined (media keys)
    /// Clicks, drags, moves, scrolls, force clicks and trackpad gestures (swipe, pinch, rotate).
    static let pointerTypes: [UInt32] = [1, 2, 3, 4, 5, 6, 7, 18, 19, 20, 22, 25, 26, 27, 29, 30, 31, 32, 33, 34]

    private let handler: (CGEventType, NSEvent) -> Void
    private var source: CFRunLoopSource?

    init?(types: [UInt32], handler: @escaping (CGEventType, NSEvent) -> Void) {
        guard Self.isAllowed, InputBlocker.active == nil else { return nil }
        self.handler = handler
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << CGEventMask($1)) }
        guard let port = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: inputTapCallback, userInfo: nil),
              let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        else { return nil }
        inputTapPort = port
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        InputBlocker.active = self
    }

    fileprivate func receive(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if let ns = NSEvent(cgEvent: event) { handler(type, ns) }
        return true
    }

    func stop() {
        if let port = inputTapPort {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        inputTapPort = nil
        source = nil
        if InputBlocker.active === self { InputBlocker.active = nil }
    }
}

/// Watches key presses while the keyboard test is on.
///
/// With Accessibility allowed, a system event tap catches every key before macOS acts on it,
/// so brightness, volume, Mission Control, Spotlight and shortcuts like ⌘Q or ⌘Tab do nothing.
/// Without it, only keys meant for Statsly's window are caught. The mouse is never blocked:
/// click Done, or hold esc for 2 seconds, to finish. Switching to another app also ends it.
@Observable final class KeyboardTester {
    private(set) var down: Set<UInt16> = []
    private(set) var tested: Set<UInt16> = []
    private(set) var lastKey: String = ""
    private(set) var capturing = false
    /// True when every key on the Mac is blocked (system event tap), not just Statsly's.
    private(set) var blocksSystemKeys = false
    /// 0...1 while esc is held; finishing at 1.
    private(set) var escapeHold = 0.0
    /// Called to end the test (esc held, or Statsly no longer in front).
    var onExit: (() -> Void)?

    private var monitor: Any?
    private var blocker: InputBlocker?
    private var resignObserver: NSObjectProtocol?
    private var escapeTimer: Timer?
    private var escapeStart: Date?

    /// Function-row media keys arrive as system events; map them to their F key.
    private static let mediaKeys: [Int: UInt16] = [3: 122, 2: 120, 7: 109, 1: 103, 0: 111, 16: 100, 17: 101, 19: 101,
                                                    18: 98, 20: 98]
    /// Apple silicon function-row keys with their own key codes: Mission Control, Spotlight,
    /// Dictation, Do Not Disturb, Globe.
    private static let specialKeys: [UInt16: UInt16] = [160: 99, 131: 99, 177: 118, 176: 96, 178: 97, 179: 63]
    static let fnKey: UInt16 = 63
    static let capsLock: UInt16 = 57
    static let escape: UInt16 = 53
    static let escapeHoldSeconds = 2.0

    func start() {
        guard !capturing else { return }
        capturing = true
        if let blocker = InputBlocker(types: InputBlocker.keyTypes, handler: { [weak self] _, event in _ = self?.handle(event) }) {
            self.blocker = blocker
            blocksSystemKeys = true
        } else {
            blocksSystemKeys = false
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged, .systemDefined]) { [weak self] event in
                // Local monitors run on the main thread.
                guard let self else { return event }
                return self.handle(event)
            }
        }
        // Safety: if Statsly leaves the front, stop blocking keys.
        resignObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish() }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        blocker?.stop()
        blocker = nil
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
        cancelEscape()
        capturing = false
        blocksSystemKeys = false
        down = []
    }

    func reset() {
        tested = []
        lastKey = ""
    }

    private func finish() {
        guard capturing else { return }
        stop()
        onExit?()
    }

    // MARK: Esc hold to finish

    private func escapeDown() {
        guard escapeStart == nil else { return }
        escapeStart = .now
        escapeTimer = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in
                guard let self, let start = self.escapeStart else { return }
                self.escapeHold = min(Date.now.timeIntervalSince(start) / Self.escapeHoldSeconds, 1)
                if self.escapeHold >= 1 { self.finish() }
            }
        }
    }

    private func cancelEscape() {
        escapeTimer?.invalidate()
        escapeTimer = nil
        escapeStart = nil
        escapeHold = 0
    }

    // MARK: Events

    fileprivate func handle(_ event: NSEvent) -> NSEvent? {
        switch event.type {
        case .keyDown:
            let code = Self.specialKeys[event.keyCode] ?? event.keyCode
            if code == Self.escape { escapeDown() }
            press(code, name: Self.specialKeys[event.keyCode] != nil ? KeyboardLayout.label(for: code) : Self.name(for: event))
            return nil
        case .keyUp:
            let code = Self.specialKeys[event.keyCode] ?? event.keyCode
            if code == Self.escape { cancelEscape() }
            down.remove(code)
            return nil
        case .flagsChanged:
            let code = Self.specialKeys[event.keyCode] ?? event.keyCode
            let flags = event.modifierFlags
            let isDown: Bool = switch code {
            case 56, 60: flags.contains(.shift)
            case 59, 62: flags.contains(.control)
            case 58, 61: flags.contains(.option)
            case 55, 54: flags.contains(.command)
            case Self.fnKey: flags.contains(.function)
            case Self.capsLock: true
            default: false
            }
            if isDown {
                press(code, name: KeyboardLayout.label(for: code))
                if code == Self.capsLock { // Caps Lock reports only toggles; flash it.
                    Task { try? await Task.sleep(for: .milliseconds(180)); self.down.remove(code) }
                }
            } else {
                down.remove(code)
            }
            return event
        case .systemDefined where event.subtype.rawValue == 8:
            let key = (event.data1 & 0xFFFF_0000) >> 16
            let isDown = ((event.data1 & 0xFF00) >> 8) == 0x0A
            if let code = Self.mediaKeys[key] {
                if isDown { press(code, name: KeyboardLayout.label(for: code)) } else { down.remove(code) }
            }
            return blocksSystemKeys ? nil : event
        default:
            return event
        }
    }

    private func press(_ code: UInt16, name: String) {
        down.insert(code)
        tested.insert(code)
        lastKey = name
    }

    private static func name(for event: NSEvent) -> String {
        let label = KeyboardLayout.label(for: event.keyCode)
        if label.count > 1 { return label }
        return event.charactersIgnoringModifiers?.uppercased() ?? label
    }
}

/// MacBook keyboard layout (ANSI) by virtual key code.
enum KeyboardLayout {
    struct Key: Identifiable {
        let code: UInt16
        let label: String
        var width: Double = 1
        var id: UInt16 { code }
    }

    static let rows: [[Key]] = [
        [Key(code: 53, label: "esc", width: 1.5)] + [(122, "F1"), (120, "F2"), (99, "F3"), (118, "F4"), (96, "F5"), (97, "F6"),
                                                     (98, "F7"), (100, "F8"), (101, "F9"), (109, "F10"), (103, "F11"), (111, "F12")]
            .map { Key(code: $0.0, label: $0.1) },
        [(50, "`"), (18, "1"), (19, "2"), (20, "3"), (21, "4"), (23, "5"), (22, "6"), (26, "7"), (28, "8"), (25, "9"),
         (29, "0"), (27, "-"), (24, "=")].map { Key(code: $0.0, label: $0.1) } + [Key(code: 51, label: "delete", width: 1.5)],
        [Key(code: 48, label: "tab", width: 1.5)] + [(12, "Q"), (13, "W"), (14, "E"), (15, "R"), (17, "T"), (16, "Y"), (32, "U"),
                                                     (34, "I"), (31, "O"), (35, "P"), (33, "["), (30, "]"), (42, "\\")]
            .map { Key(code: $0.0, label: $0.1) },
        [Key(code: 57, label: "caps lock", width: 1.8)] + [(0, "A"), (1, "S"), (2, "D"), (3, "F"), (5, "G"), (4, "H"), (38, "J"),
                                                            (40, "K"), (37, "L"), (41, ";"), (39, "'")]
            .map { Key(code: $0.0, label: $0.1) } + [Key(code: 36, label: "return", width: 1.7)],
        [Key(code: 56, label: "shift", width: 2.3)] + [(6, "Z"), (7, "X"), (8, "C"), (9, "V"), (11, "B"), (45, "N"), (46, "M"),
                                                        (43, ","), (47, "."), (44, "/")]
            .map { Key(code: $0.0, label: $0.1) } + [Key(code: 60, label: "shift", width: 2.2)],
    ]

    /// Bottom row (fn … arrows), drawn separately for the half-height arrow keys.
    static let bottom: [Key] = [Key(code: 63, label: "fn"), Key(code: 59, label: "control"), Key(code: 58, label: "option"),
                                Key(code: 55, label: "command", width: 1.3), Key(code: 49, label: "", width: 5.2),
                                Key(code: 54, label: "command", width: 1.3), Key(code: 61, label: "option")]
    static let arrows = (left: Key(code: 123, label: "◀"), up: Key(code: 126, label: "▲"),
                         down: Key(code: 125, label: "▼"), right: Key(code: 124, label: "▶"))

    static let allCodes: Set<UInt16> = Set(rows.flatMap { $0.map(\.code) } + bottom.map(\.code) + [123, 124, 125, 126])

    static func label(for code: UInt16) -> String {
        let named: [UInt16: String] = [49: "space", 62: "control", 76: "enter", 117: "forward delete", 115: "home",
                                       119: "end", 116: "page up", 121: "page down"]
        if let n = named[code] { return n }
        for key in rows.joined() where key.code == code { return key.label }
        for key in bottom where key.code == code { return key.label }
        switch code {
        case 123: return "left"
        case 124: return "right"
        case 125: return "down"
        case 126: return "up"
        default: return "key \(code)"
        }
    }
}

// MARK: - Touch ID

enum TouchIDTester {
    enum Result: Equatable { case passed, failed(String), unavailable(String) }

    static var isAvailable: Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    }

    static var unavailableReason: String {
        var error: NSError?
        let context = LAContext()
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) { return "" }
        switch (error as? LAError)?.code {
        case .biometryNotEnrolled: return "No fingerprints are set up. Add one in System Settings › Touch ID & Password."
        case .biometryLockout: return "Touch ID is locked after too many tries. Unlock with your password first."
        default: return "This Mac or keyboard has no Touch ID."
        }
    }

    /// Asks macOS to check a fingerprint. Statsly only learns whether it matched.
    static func run() async -> Result {
        let context = LAContext()
        context.localizedFallbackTitle = ""
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            return .unavailable(unavailableReason)
        }
        do {
            _ = try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                                                 localizedReason: "test that Touch ID reads your fingerprint")
            return .passed
        } catch let e as LAError where e.code == .userCancel || e.code == .systemCancel || e.code == .appCancel {
            return .failed("Cancelled")
        } catch {
            return .failed("Not recognised")
        }
    }
}

// MARK: - Camera

@Observable final class CameraTester {
    enum State: Equatable { case off, asking, running, denied, none }
    private(set) var state: State = .off
    private(set) var cameraName = ""
    let session = AVCaptureSession()

    func start() async {
        guard state != .running else { return }
        state = .asking
        let ok = await AVCaptureDevice.requestAccess(for: .video)
        guard ok else { state = .denied; return }
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else { state = .none; return }
        cameraName = device.localizedName
        session.beginConfiguration()
        session.inputs.forEach(session.removeInput)
        if session.canAddInput(input) { session.addInput(input) }
        session.commitConfiguration()
        nonisolated(unsafe) let session = session
        await Task.detached { session.startRunning() }.value
        state = .running
    }

    func stop() {
        guard state == .running else { if state == .asking { return }; state = .off; return }
        nonisolated(unsafe) let session = session
        Task.detached { session.stopRunning() }
        state = .off
    }
}

// MARK: - Microphone

/// Live input level. Audio is measured and dropped; nothing is recorded.
@Observable final class MicrophoneTester {
    enum State: Equatable { case off, asking, running, denied, failed }
    private(set) var state: State = .off
    /// Recent levels 0...1, oldest first.
    private(set) var levels: [Double] = Array(repeating: 0, count: 48)
    private(set) var deviceName = ""
    private var engine: AVAudioEngine?
    private let latest = SharedValue()
    private var timer: Timer?

    func start() async {
        guard state != .running else { return }
        state = .asking
        guard await AVCaptureDevice.requestAccess(for: .audio) else { state = .denied; return }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { state = .failed; return }
        input.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.levelTap(latest))
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            state = .failed
            return
        }
        self.engine = engine
        deviceName = AVCaptureDevice.default(for: .audio)?.localizedName ?? "Microphone"
        state = .running
        timer = Timer.scheduledTimer(withTimeInterval: 1 / 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.levels.removeFirst()
                self.levels.append(self.latest.get())
            }
        }
    }

    /// Built outside the main actor: the audio thread calls it.
    private nonisolated static func levelTap(_ latest: SharedValue) -> AVAudioNodeTapBlock {
        { buffer, _ in
            guard let data = buffer.floatChannelData?[0] else { return }
            let n = Int(buffer.frameLength)
            var sum: Float = 0
            for i in 0..<n { sum += data[i] * data[i] }
            let rms = sqrt(sum / Float(max(n, 1)))
            // -60 dB ... 0 dB to 0...1
            let db = 20 * log10(max(Double(rms), 1e-6))
            latest.set(min(max((db + 60) / 60, 0), 1))
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        if state == .running { state = .off }
        levels = Array(repeating: 0, count: levels.count)
    }
}

/// A Double shared with audio threads.
nonisolated final class SharedValue: Sendable {
    private let value = Mutex(0.0)
    func get() -> Double { value.withLock { $0 } }
    func set(_ v: Double) { value.withLock { $0 = v } }
}

// MARK: - Speakers

/// Plays a short tone on the left, right or both speakers.
@Observable final class SpeakerTester {
    enum Side: String, CaseIterable, Identifiable { case left = "Left", both = "Both", right = "Right"; var id: String { rawValue } }
    private(set) var playing: Side?
    private var engine: AVAudioEngine?

    func play(_ side: Side) {
        stop()
        let engine = AVAudioEngine()
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        guard rate > 0, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else { return }
        let (left, right): (Float, Float) = switch side {
        case .left: (1, 0)
        case .right: (0, 1)
        case .both: (1, 1)
        }
        let source = AVAudioSourceNode(format: format, renderBlock: Self.tone(step: 2 * Double.pi * 523.25 / rate, // C5
                                                                             left: left, right: right))
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        guard (try? engine.start()) != nil else { return }
        self.engine = engine
        playing = side
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            if self.playing == side, self.engine === engine { self.stop() }
        }
    }

    func stop() {
        engine?.stop()
        engine = nil
        playing = nil
    }

    /// Built outside the main actor: the audio thread calls it.
    private nonisolated static func tone(step: Double, left: Float, right: Float) -> AVAudioSourceNodeRenderBlock {
        let phase = SharedValue()
        return { _, _, frameCount, buffers in
            let list = UnsafeMutableAudioBufferListPointer(buffers)
            var p = phase.get()
            for frame in 0..<Int(frameCount) {
                let v = Float(sin(p)) * 0.25
                p += step
                if list.count > 0 { list[0].mData?.assumingMemoryBound(to: Float.self)[frame] = v * left }
                if list.count > 1 { list[1].mData?.assumingMemoryBound(to: Float.self)[frame] = v * right }
            }
            phase.set(p.truncatingRemainder(dividingBy: 2 * .pi))
            return noErr
        }
    }
}

// MARK: - Location

/// One-off check that Location Services can place this Mac. macOS does the lookup (Macs have
/// no GPS; it uses nearby Wi-Fi). The result is shown on screen only and never saved.
@Observable final class LocationTester: NSObject, CLLocationManagerDelegate {
    enum State: Equatable { case idle, asking, locating, found, denied, off, failed }
    private(set) var state: State = .idle
    private(set) var location: CLLocation?
    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    func locate() {
        guard CLLocationManager.locationServicesEnabled() else { state = .off; return }
        switch manager.authorizationStatus {
        case .notDetermined:
            state = .asking
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            state = .denied
        default:
            state = .locating
            manager.requestLocation()
        }
    }

    func clear() {
        location = nil
        state = .idle
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        MainActor.assumeIsolated {
            guard state == .asking else { return }
            switch status {
            case .notDetermined: break
            case .denied, .restricted: state = .denied
            default:
                state = .locating
                self.manager.requestLocation()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let last = locations.last
        MainActor.assumeIsolated {
            location = last
            state = last == nil ? .failed : .found
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        let denied = (error as? CLError)?.code == .denied
        MainActor.assumeIsolated { state = denied ? .denied : .failed }
    }
}

// MARK: - Display

/// Full-screen solid colors for spotting dead or stuck pixels. Click or press any key for the
/// next color; Esc closes.
enum DisplayTester {
    static let colors: [(NSColor, String)] = [(.black, "Black"), (.white, "White"), (.red, "Red"), (.green, "Green"),
                                              (.blue, "Blue"), (NSColor(white: 0.5, alpha: 1), "Gray")]
    private static var window: NSWindow?

    static func show(on screen: NSScreen? = NSScreen.main) {
        guard window == nil, let screen else { return }
        let view = ColorCycleView(frame: screen.frame)
        let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false, screen: screen)
        w.level = .screenSaver
        w.isReleasedWhenClosed = false
        w.contentView = view
        w.backgroundColor = .black
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(view)
        NSCursor.hide()
        window = w
    }

    static func close() {
        NSCursor.unhide()
        window?.orderOut(nil)
        window = nil
    }

    private final class ColorCycleView: NSView {
        private var index = 0
        override var acceptsFirstResponder: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            DisplayTester.colors[index].0.setFill()
            bounds.fill()
            if index == 0 {
                let text = "Click or press any key for the next color · Esc to finish" as NSString
                let attrs: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor(white: 0.35, alpha: 1),
                                                            .font: NSFont.systemFont(ofSize: 15, weight: .medium)]
                let size = text.size(withAttributes: attrs)
                text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: 60), withAttributes: attrs)
            }
        }
        private func next() {
            index += 1
            if index >= DisplayTester.colors.count { DisplayTester.close() } else { needsDisplay = true }
        }
        override func mouseDown(with event: NSEvent) { next() }
        override func keyDown(with event: NSEvent) {
            if event.keyCode == 53 { DisplayTester.close() } else { next() }
        }
    }
}
