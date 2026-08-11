import AppKit
import Combine
import CoreAudio
import Foundation
import SwiftUI

@main
struct HotMicApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class HotMicModel: ObservableObject {
    static let fnKeyCode = 63

    @Published var isTalking = false
    @Published var isMuted = true
    @Published var hotKeyCode: Int {
        didSet { UserDefaults.standard.set(hotKeyCode, forKey: "hotKeyCode") }
    }
    @Published var isRecordingHotKey = false
    @Published var errorMessage: String?

    private let microphone = MicrophoneController()

    init() {
        let savedKey = UserDefaults.standard.object(forKey: "hotKeyCode") as? Int
        hotKeyCode = savedKey ?? Self.fnKeyCode
    }

    func start() {
        setTalking(false)
    }

    func setTalking(_ talking: Bool) {
        guard talking != isTalking else { return }
        isTalking = talking
        do {
            try microphone.setMuted(!talking)
            isMuted = !talking
            errorMessage = nil
            playConfirmationSound(named: talking ? "Tink" : "Basso")
        } catch {
            isTalking = false
            isMuted = true
            errorMessage = error.localizedDescription
        }
    }

    func restorePreviousMuteState() {
        microphone.restorePreviousMuteState()
    }

    func beginRecordingHotKey() {
        setTalking(false)
        isRecordingHotKey = true
        errorMessage = nil
    }

    func captureHotKey(_ keyCode: Int) {
        guard isRecordingHotKey else { return }
        hotKeyCode = keyCode
        isRecordingHotKey = false
    }

    var hotKeyTitle: String {
        let names: [Int: String] = [
            36: "Return", 48: "Tab", 49: "Space", 51: "Delete", 53: "Escape",
            54: "Right Command", 55: "Command", 56: "Shift", 57: "Caps Lock",
            58: "Option", 59: "Control", 60: "Right Shift", 61: "Right Option",
            62: "Right Control", 63: "Fn", 71: "Clear", 76: "Enter",
            123: "Left Arrow", 124: "Right Arrow", 125: "Down Arrow", 126: "Up Arrow"
        ]
        if let name = names[hotKeyCode] { return name }
        let letters: [Int: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
            11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 31: "O", 32: "U",
            34: "I", 35: "P", 37: "L", 38: "J", 40: "K", 45: "N", 46: "M"
        ]
        return letters[hotKeyCode] ?? "Key code \(hotKeyCode)"
    }

    private func playConfirmationSound(named name: String) {
        if let sound = NSSound(named: NSSound.Name(name)) {
            sound.play()
        } else {
            NSSound.beep()
        }
    }
}

final class MicrophoneController {
    private var originalMuteState: UInt32?
    private var activeDevice: AudioDeviceID = kAudioObjectUnknown

    func setMuted(_ muted: Bool) throws {
        let device = try defaultInputDevice()
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(device, &address) else {
            throw MicrophoneError.muteNotSupported
        }
        if activeDevice != device || originalMuteState == nil {
            var prior: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &prior)
            guard status == noErr else { throw MicrophoneError.coreAudio(status) }
            originalMuteState = prior
            activeDevice = device
        }
        var value: UInt32 = muted ? 1 : 0
        let status = AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
        guard status == noErr else { throw MicrophoneError.coreAudio(status) }
    }

    func restorePreviousMuteState() {
        guard activeDevice != kAudioObjectUnknown, let originalMuteState else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var value = originalMuteState
        AudioObjectSetPropertyData(activeDevice, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
    }

    private func defaultInputDevice() throws -> AudioDeviceID {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        guard status == noErr, device != kAudioObjectUnknown else { throw MicrophoneError.noInputDevice }
        return device
    }

    enum MicrophoneError: LocalizedError {
        case noInputDevice
        case muteNotSupported
        case coreAudio(OSStatus)

        var errorDescription: String? {
            switch self {
            case .noInputDevice: "No default microphone is available."
            case .muteNotSupported: "This microphone does not support system mute."
            case .coreAudio(let status): "Could not change microphone mute state (Core Audio error \(status))."
            }
        }
    }
}

@MainActor
final class InputMonitor {
    private weak var model: HotMicModel?
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    init(model: HotMicModel) { self.model = model }

    func start() {
        // Input Monitoring permits listening; Accessibility permits this active
        // tap to consume the configured key. Only ask when it is truly absent.
        guard AXIsProcessTrusted() else {
            let options: NSDictionary = ["AXTrustedCheckOptionPrompt": true]
            _ = AXIsProcessTrustedWithOptions(options)
            model?.errorMessage = "Accessibility is required to reserve the push-to-talk key. Enable this exact HotMic.app in Privacy & Security → Accessibility, then quit and reopen it."
            return
        }

        guard CGPreflightListenEventAccess() || CGRequestListenEventAccess() else {
            model?.errorMessage = "Input Monitoring is required. Allow HotMic in the macOS prompt, or enable this exact HotMic.app in Privacy & Security → Input Monitoring, then quit and reopen it."
            return
        }

        let types: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
        // A session tap receives keys from every foreground app. The HID-level
        // location is commonly denied to ordinary signed applications even when
        // Input Monitoring is allowed, so do not use it for this shortcut.
        eventTap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: types, callback: { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<InputMonitor>.fromOpaque(refcon).takeUnretainedValue()
            let suppress = MainActor.assumeIsolated {
                monitor.process(type: type, event: event)
                return monitor.shouldSuppress(type: type, event: event)
            }
            return suppress ? nil : Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())

        guard let eventTap else {
            model?.errorMessage = "Global key access was denied. Enable HotMic in Privacy & Security → Input Monitoring (separate from Accessibility), then quit and reopen it."
            return
        }
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: eventTap, enable: true)
    }

    private func process(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: true) }
            return
        }
        guard let model else { return }
        let selected = model.hotKeyCode
        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
        if model.isRecordingHotKey {
            guard type == .keyDown || type == .flagsChanged else { return }
            model.captureHotKey(keyCode)
            return
        }
        let pressed: Bool?
        if selected == HotMicModel.fnKeyCode {
            guard type == .flagsChanged, keyCode == HotMicModel.fnKeyCode else { return }
            pressed = event.flags.contains(.maskSecondaryFn)
        } else {
            guard keyCode == selected else { return }
            if type == .keyDown { pressed = true }
            else if type == .keyUp { pressed = false }
            else { return }
        }
        if let pressed { model.setTalking(pressed) }
    }

    /// The chosen key belongs to HotMic while it is configured as push-to-talk.
    /// This stops Fn from invoking macOS's Emoji picker and prevents other keys
    /// such as Space from being typed into the focused application.
    private func shouldSuppress(type: CGEventType, event: CGEvent) -> Bool {
        guard let model else { return false }
        if model.isRecordingHotKey {
            return type == .keyDown || type == .keyUp || type == .flagsChanged
        }
        let selected = model.hotKeyCode
        if selected == HotMicModel.fnKeyCode {
            return type == .flagsChanged && Int(event.getIntegerValueField(.keyboardEventKeycode)) == HotMicModel.fnKeyCode
        }
        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
        return keyCode == selected && (type == .keyDown || type == .keyUp)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = HotMicModel()
    private lazy var inputMonitor = InputMonitor(model: model)
    private var statusItem: NSStatusItem!
    private var preferencesWindow: NSWindow?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "●"
        statusItem.button?.toolTip = "HotMic: muted"
        rebuildMenu()
        model.$isTalking.combineLatest(model.$errorMessage).receive(on: RunLoop.main).sink { [weak self] _, _ in self?.rebuildMenu() }.store(in: &cancellables)
        model.start()
        inputMonitor.start()
    }

    func applicationWillTerminate(_ notification: Notification) { model.restorePreviousMuteState() }

    private func rebuildMenu() {
        let menu = NSMenu()
        let talking = model.isTalking
        statusItem.button?.title = talking ? "●" : "○"
        statusItem.button?.contentTintColor = talking ? .systemGreen : .systemRed
        statusItem.button?.toolTip = talking ? "HotMic: microphone live" : "HotMic: muted"
        let status = NSMenuItem(title: talking ? "Microphone is live" : "Microphone is muted", action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        if let error = model.errorMessage {
            let errorItem = NSMenuItem(title: error, action: nil, keyEquivalent: "")
            errorItem.isEnabled = false
            menu.addItem(errorItem)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(showPreferences), keyEquivalent: ",")
        menu.addItem(withTitle: "Quit HotMic", action: #selector(quit), keyEquivalent: "q")
        statusItem.menu = menu
    }

    @objc private func showPreferences() {
        if preferencesWindow == nil {
            let view = SettingsView(model: model)
            preferencesWindow = NSWindow(contentViewController: NSHostingController(rootView: view))
            preferencesWindow?.title = "HotMic Settings"
            preferencesWindow?.styleMask = [.titled, .closable]
            preferencesWindow?.setContentSize(NSSize(width: 460, height: 310))
            preferencesWindow?.isReleasedWhenClosed = false
        }
        NSApp.activate(ignoringOtherApps: true)
        preferencesWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func quit() { NSApp.terminate(nil) }
}

struct SettingsView: View {
    @ObservedObject var model: HotMicModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("HotMic").font(.title2.weight(.semibold))
            Text("Your microphone is muted until you hold the selected key.")
                .foregroundStyle(.secondary)
            HStack {
                Text("Push-to-talk key")
                Spacer()
                Button(model.isRecordingHotKey ? "Press any key…" : model.hotKeyTitle) {
                    model.beginRecordingHotKey()
                }
            }
            Text(model.isTalking ? "Microphone is live while the key is held." : "Microphone is currently muted.")
                .font(.footnote)
                .foregroundStyle(model.isTalking ? .green : .secondary)
            Divider()
            Text("To use HotMic in every app, enable it in System Settings → Privacy & Security → Accessibility and Input Monitoring. If HotMic is not listed, click +, choose HotMic.app, then quit and reopen the app.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(24)
        .frame(width: 460, height: 310, alignment: .topLeading)
        .background(HotKeyCaptureView(model: model).frame(width: 1, height: 1))
    }
}

/// Receives a key directly from the Settings window when Input Monitoring has
/// not been granted yet. Once permission is enabled, InputMonitor performs the
/// same capture globally and prevents the key from reaching other apps.
struct HotKeyCaptureView: NSViewRepresentable {
    @ObservedObject var model: HotMicModel

    func makeNSView(context: Context) -> KeyCaptureNSView {
        KeyCaptureNSView(model: model)
    }

    func updateNSView(_ view: KeyCaptureNSView, context: Context) {
        view.model = model
        if model.isRecordingHotKey {
            DispatchQueue.main.async {
                view.window?.makeFirstResponder(view)
            }
        }
    }
}

final class KeyCaptureNSView: NSView {
    weak var model: HotMicModel?

    init(model: HotMicModel) {
        self.model = model
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        capture(event)
    }

    override func flagsChanged(with event: NSEvent) {
        capture(event)
    }

    private func capture(_ event: NSEvent) {
        guard model?.isRecordingHotKey == true else { return }
        model?.captureHotKey(Int(event.keyCode))
    }
}
