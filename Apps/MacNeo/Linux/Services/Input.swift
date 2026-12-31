import NeoKit
import CGtk
import CSDL3
import Foundation
import Observation

/// The keyboard and the computer's game controllers (through SDL), as the console's two.
@MainActor @Observable
final class InputCenter {
    static let shared = InputCenter()
    @ObservationIgnored private var keys: Set<UInt16> = []
    @ObservationIgnored private weak var host: EmulatorHost?
    @ObservationIgnored private var pads: [(id: SDL_JoystickID, pad: OpaquePointer)] = []
    /// Pressed from a menu, and let go of again in a moment.
    @ObservationIgnored private var pressed: [PadButtons] = [[], []]
    /// What the controllers call themselves.
    private(set) var names: [String] = []

    private init() {
        guard SDL.controllers else { return }
        // SDL's events, looked for often enough for a controller.
        g_timeout_add(8, { _ in MainActor.assumeIsolated { InputCenter.shared.look() }; return 1 }, nil)
    }

    private func look() {
        var e = SDL_Event(), changed = false
        while SDL_PollEvent(&e) {
            switch SDL_EventType(rawValue: e.type) {
            case SDL_EVENT_GAMEPAD_ADDED:
                if let p = SDL_OpenGamepad(e.gdevice.which) { pads.append((e.gdevice.which, p)) }
                refresh()
            case SDL_EVENT_GAMEPAD_REMOVED:
                if let i = pads.firstIndex(where: { $0.id == e.gdevice.which }) { SDL_CloseGamepad(pads.remove(at: i).pad) }
                refresh()
            case SDL_EVENT_GAMEPAD_AXIS_MOTION, SDL_EVENT_GAMEPAD_BUTTON_DOWN, SDL_EVENT_GAMEPAD_BUTTON_UP: changed = true
            default: break
            }
        }
        if changed { update() }
    }
    private func refresh() {
        names = pads.map { SDL_GetGamepadName($0.pad).map { String(cString: $0) } ?? "Controller" }
        update()
    }

    func attach(_ h: EmulatorHost?) { host = h; update() }

    func key(_ code: UInt16, down: Bool) -> Bool {
        guard AppSettings.shared.keyMap[code] != nil else { return false }
        if down { keys.insert(code) } else { keys.remove(code) }
        update()
        return true
    }
    func releaseKeys() { keys.removeAll(); update() }

    func press(_ b: PadButtons, player: Int) {
        pressed[player].insert(b)
        update()
        MainLoop.after(0.12) { [self] in pressed[player].remove(b); update() }
    }

    func update() {
        let s = AppSettings.shared
        // The first controller's for the first port with anything in, along with the keyboard.
        var n = 0
        for port in 0..<2 {
            var p = PadState(kind: s.ports[port])
            for k in keys { if let a = s.keyMap[k], a.player == 1 ? port == 1 : [.coin, .service, .test].contains(a) && port == 0 { p.buttons.insert(a.button) } }
            p.buttons.formUnion(pressed[port])
            if p.kind == .pad {
                if n == 0 { for k in keys { if let a = s.keyMap[k], a.player == 0 { p.buttons.insert(a.button) } } }
                if pads.indices.contains(n) { read(pads[n].pad, &p) }
                n += 1
            }
            host?.setInput(port, p)
        }
    }

    private func axis(_ p: OpaquePointer, _ a: SDL_GamepadAxis) -> Double {
        let v = Double(SDL_GetGamepadAxis(p, a)) / 32767
        return abs(v) < 0.12 ? 0 : max(-1, v)
    }
    private func read(_ c: OpaquePointer, _ p: inout PadState) {
        // The four round the right thumb: A and B at the bottom and right, C and D above them. A trigger's a coin.
        let buttons: [(SDL_GamepadButton, PadButtons)] = [
            (SDL_GAMEPAD_BUTTON_SOUTH, .a), (SDL_GAMEPAD_BUTTON_EAST, .b), (SDL_GAMEPAD_BUTTON_WEST, .c), (SDL_GAMEPAD_BUTTON_NORTH, .d),
            (SDL_GAMEPAD_BUTTON_LEFT_SHOULDER, .c), (SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER, .d), (SDL_GAMEPAD_BUTTON_START, .start), (SDL_GAMEPAD_BUTTON_BACK, .select),
            (SDL_GAMEPAD_BUTTON_DPAD_UP, .up), (SDL_GAMEPAD_BUTTON_DPAD_DOWN, .down), (SDL_GAMEPAD_BUTTON_DPAD_LEFT, .left), (SDL_GAMEPAD_BUTTON_DPAD_RIGHT, .right),
        ]
        for (b, x) in buttons where SDL_GetGamepadButton(c, b) { p.buttons.insert(x) }
        if axis(c, SDL_GAMEPAD_AXIS_LEFT_TRIGGER) > 0.5 { p.buttons.insert(.coin) }
        let x = axis(c, SDL_GAMEPAD_AXIS_LEFTX), y = axis(c, SDL_GAMEPAD_AXIS_LEFTY)
        if x < -0.5 { p.buttons.insert(.left) }
        if x > 0.5 { p.buttons.insert(.right) }
        if y < -0.5 { p.buttons.insert(.up) }
        if y > 0.5 { p.buttons.insert(.down) }
    }
}
