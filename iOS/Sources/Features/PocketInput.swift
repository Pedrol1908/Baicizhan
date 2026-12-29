import SwiftUI
import UIKit
import GameController
import Combine
import AudioToolbox

enum PocketKey: Equatable, Sendable {
    case up, right, down, left, confirm, speak, settings, back

    init(_ direction: PocketDirection) {
        switch direction {
        case .up: self = .up
        case .right: self = .right
        case .down: self = .down
        case .left: self = .left
        }
    }

    var direction: PocketDirection? {
        switch self {
        case .up: .up
        case .right: .right
        case .down: .down
        case .left: .left
        default: nil
        }
    }
}

extension EnvironmentValues {
    @Entry var pocketFull = false
    @Entry var pocketDeckVisible = false
    @Entry var pocketLCD = Color(.systemBackground)
    @Entry var pocketInk = Color.primary
    @Entry var pocketActive = true
    @Entry var pocketAtRoot = false
    @Entry var pocketTabStep: (Int) -> Void = { _ in }
    @Entry var pocketQuickSettings: () -> Void = {}
}

enum PocketFX {
    case move, confirm, right, wrong, finish, boot

    var sound: (String, SystemSoundID) {
        switch self {
        case .move: (PocketMode.sound, 1104)
        case .confirm: ("pocket.confirmSound", 1105)
        case .right: ("study.goodSound", 1057)
        case .wrong: ("study.badSound", 1053)
        case .finish: ("pocket.finishSound", 1025)
        case .boot: ("pocket.bootSound", 1054)
        }
    }

    @MainActor static func play(_ effect: Self) {
        let defaults = UserDefaults.standard
        let (key, soundID) = effect.sound
        if defaults.bool(forKey: key) { AudioServicesPlaySystemSound(soundID) }
        guard effect != .boot, defaults.object(forKey: "study.answerTouch") as? Bool ?? true else { return }
        let level = defaults.object(forKey: "pocket.intensity") as? Double ?? 0.55
        guard level > 0 else { return }
        let style: UIImpactFeedbackGenerator.FeedbackStyle
        switch effect {
        case .move: style = .light
        case .confirm, .right: style = .medium
        case .wrong: style = .rigid
        case .finish: style = .heavy
        case .boot: return
        }
        UIImpactFeedbackGenerator(style: style).impactOccurred(intensity: CGFloat(min(1, level)))
    }
}

/// Weak, window-scoped inputs avoid retaining navigation destinations. Never
/// dispatch through a presented sheet, alert, or an inactive navigation stack.
@MainActor
private final class PocketReceiver: UIView {
    var action: ((PocketKey) -> Void)?
    var enabled = false
    var atRoot = false
    var changeTab: (Int) -> Void = { _ in }
    var settings: () -> Void = {}

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { PocketHub.shared.attach(self) }
    }

    var visible: Bool {
        guard enabled, action != nil, let window, window.isKeyWindow,
              window.windowScene?.activationState == .foregroundActive else { return false }
        var top = window.rootViewController
        while let presented = top?.presentedViewController {
            if presented.isBeingDismissed || presented.isBeingPresented { return false }
            top = presented
        }
        guard let top, let view = top.viewIfLoaded, isDescendant(of: view) else { return false }
        var ancestor: UIView? = self
        while let v = ancestor {
            if v.isHidden || v.alpha < 0.01 { return false }
            ancestor = v.superview
        }
        var responder: UIResponder? = self
        while let current = responder {
            if let vc = current as? UIViewController, let nav = vc.navigationController,
               nav.viewControllers.contains(vc), nav.visibleViewController !== vc { return false }
            responder = current.next
        }
        return true
    }

    func receive(_ key: PocketKey) {
        if atRoot {
            switch key {
            case .left: changeTab(-1); return
            case .right: changeTab(1); return
            case .settings: settings(); return
            default: break
            }
        }
        action?(key)
    }
}

@MainActor
final class PocketHub {
    static let shared = PocketHub()
    private struct Link { weak var target: PocketReceiver? }
    private var links: [Link] = []
    private var repeating: Task<Void, Never>?
    private var repeatKey: PocketKey?
    private var configured = Set<ObjectIdentifier>()
    private var connected = false

    fileprivate func attach(_ view: PocketReceiver) {
        links.removeAll { $0.target == nil || $0.target === view }
        links.append(Link(target: view))
    }

    private var current: PocketReceiver? {
        for link in links.reversed() {
            if let target = link.target, target.visible { return target }
        }
        return nil
    }

    func send(_ key: PocketKey) { current?.receive(key) }

    private func input(_ key: PocketKey, pressed: Bool) {
        if !pressed {
            if key == repeatKey { stopRepeat() }
            return
        }
        stopRepeat()
        guard let target = current else { return }
        target.receive(key)
        guard key.direction != nil else { return }
        repeatKey = key
        repeating = Task { [weak target] in
            try? await Task.sleep(for: .milliseconds(390))
            while !Task.isCancelled, let target, self.current === target {
                target.receive(key)
                try? await Task.sleep(for: .milliseconds(145))
            }
        }
    }

    func stopRepeat() {
        repeatKey = nil
        repeating?.cancel()
        repeating = nil
    }

    func refreshControllers(enabled: Bool) {
        connected = enabled
        stopRepeat()
        let controllers = GCController.controllers()
        configured.formIntersection(Set(controllers.map { ObjectIdentifier($0) }))
        for controller in controllers {
            let identifier = ObjectIdentifier(controller)
            if enabled == configured.contains(identifier) { continue }
            if let pad = controller.extendedGamepad {
                bind(pad.dpad)
                bind(pad.buttonA, .confirm)
                bind(pad.buttonB, .back)
                bind(pad.buttonX, .speak)
                bind(pad.buttonY, .settings)
                bind(pad.buttonMenu, .settings)
            } else if let pad = controller.microGamepad {
                bind(pad.dpad)
                bind(pad.buttonA, .confirm)
                bind(pad.buttonX, .back)
            }
            if enabled { configured.insert(identifier) } else { configured.remove(identifier) }
        }
    }

    private func bind(_ pad: GCControllerDirectionPad) {
        bind(pad.up, .up)
        bind(pad.down, .down)
        bind(pad.left, .left)
        bind(pad.right, .right)
    }

    private func bind(_ button: GCControllerButtonInput, _ key: PocketKey) {
        guard connected else { button.pressedChangedHandler = nil; return }
        button.pressedChangedHandler = { _, _, down in
            Task { @MainActor in PocketHub.shared.input(key, pressed: down) }
        }
    }
}

private struct PocketKeyBridge: UIViewRepresentable {
    let action: (PocketKey) -> Void
    let active: Bool
    let root: Bool
    let tab: (Int) -> Void
    let settings: () -> Void

    func makeUIView(context: Context) -> PocketReceiver {
        let view = PocketReceiver()
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        return view
    }

    func updateUIView(_ view: PocketReceiver, context: Context) {
        view.action = action
        view.atRoot = root
        view.changeTab = tab
        view.settings = settings
        if !view.enabled && active { PocketHub.shared.attach(view) }
        view.enabled = active
    }

    static func dismantleUIView(_ uiView: PocketReceiver, coordinator: ()) {
        uiView.enabled = false
        uiView.action = nil
        uiView.changeTab = { _ in }
        uiView.settings = {}
    }
}

private struct PocketKeys: ViewModifier {
    let handler: (PocketKey) -> Void
    @Environment(\.pocketActive) private var active
    @Environment(\.pocketAtRoot) private var root
    @Environment(\.pocketTabStep) private var tab
    @Environment(\.pocketQuickSettings) private var settings
    @AppStorage(PocketMode.preference) private var pocket = false
    @State private var shown = false

    func body(content: Content) -> some View {
        content.background {
            if pocket {
                PocketKeyBridge(action: handler, active: active && shown, root: root, tab: tab, settings: settings)
            }
        }
        .pocketLayer(.keys)
        .modifier(PocketNavigationFinish())
        .onAppear { shown = true }
        .onDisappear { shown = false }
    }
}

private struct PocketInputDevice: ViewModifier {
    @AppStorage(PocketMode.preference) private var pocket = false
    @AppStorage("pocket.controller") private var controller = true
    @Environment(\.scenePhase) private var phase
    private var active: Bool { phase == .active && controller && pocket }
    func body(content: Content) -> some View {
        content
            .onChange(of: active, initial: true) { _, enabled in
                PocketHub.shared.refreshControllers(enabled: enabled)
            }
            .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidConnect)) { _ in
                PocketHub.shared.refreshControllers(enabled: active)
            }
            .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidDisconnect)) { _ in
                PocketHub.shared.refreshControllers(enabled: active)
            }
    }
}

extension View {
    func pocketInput(_ handler: @escaping (PocketKey) -> Void) -> some View {
        modifier(PocketKeys(handler: handler))
    }

    func pocketDevices() -> some View { modifier(PocketInputDevice()) }
}
