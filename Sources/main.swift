import AppKit
import Carbon.HIToolbox
import ServiceManagement

// MARK: - Shortcut

/// A global keyboard shortcut, stored in UserDefaults.
struct Shortcut {
    var keyCode: UInt32
    var carbonModifiers: UInt32
    var label: String

    static let fallback = Shortcut(
        keyCode: UInt32(kVK_Space),
        carbonModifiers: UInt32(controlKey | optionKey | cmdKey),
        label: "⌃⌥⌘Space")

    static func load() -> Shortcut {
        let d = UserDefaults.standard
        guard let label = d.string(forKey: "shortcutLabel") else { return fallback }
        return Shortcut(keyCode: UInt32(d.integer(forKey: "shortcutKeyCode")),
                        carbonModifiers: UInt32(d.integer(forKey: "shortcutModifiers")),
                        label: label)
    }

    func save() {
        let d = UserDefaults.standard
        d.set(Int(keyCode), forKey: "shortcutKeyCode")
        d.set(Int(carbonModifiers), forKey: "shortcutModifiers")
        d.set(label, forKey: "shortcutLabel")
    }
}

extension Shortcut {
    /// Builds a shortcut from a key press. Returns nil unless ⌘, ⌥ or ⌃ is held.
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard !flags.intersection([.command, .option, .control]).isEmpty else { return nil }
        var mods: UInt32 = 0
        var text = ""
        if flags.contains(.control) { mods |= UInt32(controlKey); text += "⌃" }
        if flags.contains(.option)  { mods |= UInt32(optionKey);  text += "⌥" }
        if flags.contains(.shift)   { mods |= UInt32(shiftKey);   text += "⇧" }
        if flags.contains(.command) { mods |= UInt32(cmdKey);     text += "⌘" }
        self.init(keyCode: UInt32(event.keyCode), carbonModifiers: mods,
                  label: text + Shortcut.keyName(event))
    }

    private static let namedKeys: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫",
        kVK_ForwardDelete: "⌦", kVK_LeftArrow: "←", kVK_RightArrow: "→",
        kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘",
        kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]

    private static func keyName(_ event: NSEvent) -> String {
        if let name = namedKeys[Int(event.keyCode)] { return name }
        return (event.characters(byApplyingModifiers: []) ?? "?").uppercased()
    }
}

// MARK: - Global hotkey (Carbon; needs no Accessibility permission)

final class HotkeyManager {
    var onPress: (() -> Void)?
    private var ref: EventHotKeyRef?
    private var handlerInstalled = false

    /// Returns false if the shortcut could not be registered (for example, another app owns it).
    func register(_ shortcut: Shortcut) -> Bool {
        unregister()
        if !handlerInstalled {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                     eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
                let me = Unmanaged<HotkeyManager>.fromOpaque(userData!).takeUnretainedValue()
                MainActor.assumeIsolated { me.onPress?() }
                return noErr
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
            handlerInstalled = true
        }
        let id = EventHotKeyID(signature: OSType(0x4348_4F50), id: 1) // 'CHOP'
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.carbonModifiers, id,
                                         GetApplicationEventTarget(), 0, &ref)
        return status == noErr
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }
}

// MARK: - Moving the pointer

enum DisplayHop {
    /// Displays from left to right, then top to bottom.
    static func orderedScreens() -> [NSScreen] {
        NSScreen.screens.sorted {
            $0.frame.minX != $1.frame.minX ? $0.frame.minX < $1.frame.minX
                                           : $0.frame.maxY > $1.frame.maxY
        }
    }

    /// Moves the pointer to the same relative spot on the next display.
    /// Returns the display and point it moved to (Cocoa coordinates), or nil if there is only one display.
    static func hop() -> (screen: NSScreen, point: NSPoint)? {
        let screens = orderedScreens()
        guard screens.count > 1 else { return nil }

        let p = NSEvent.mouseLocation
        guard let from = screen(containing: p, in: screens),
              let index = screens.firstIndex(of: from) else { return nil }
        let to = screens[(index + 1) % screens.count]

        let f = from.frame, t = to.frame
        let rx = (p.x - f.minX) / f.width
        let ry = (p.y - f.minY) / f.height
        let x = min(max(t.minX + rx * t.width, t.minX), t.maxX - 1)
        let y = min(max(t.minY + ry * t.height, t.minY + 1), t.maxY)

        let target = NSPoint(x: x, y: y)
        CGWarpMouseCursorPosition(quartzPoint(target))
        // Without this, the pointer ignores the mouse for a moment after a warp.
        CGAssociateMouseAndMouseCursorPosition(1)
        return (to, target)
    }

    /// Quartz puts the origin at the top left of the main display; Cocoa puts it at the bottom left.
    static func quartzPoint(_ p: NSPoint) -> CGPoint {
        CGPoint(x: p.x, y: NSScreen.screens[0].frame.maxY - p.y)
    }

    private static func screen(containing p: NSPoint, in screens: [NSScreen]) -> NSScreen? {
        if let s = screens.first(where: { NSMouseInRect(p, $0.frame, false) }) { return s }
        // The pointer can sit on an edge just outside a frame; use the closest display.
        return screens.min { distance(p, $0.frame) < distance(p, $1.frame) }
    }

    private static func distance(_ p: NSPoint, _ r: NSRect) -> CGFloat {
        hypot(max(r.minX - p.x, 0, p.x - r.maxX), max(r.minY - p.y, 0, p.y - r.maxY))
    }
}

// MARK: - Focusing the window under the pointer (needs Accessibility permission)

enum WindowFocus {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt that leads to Accessibility settings.
    static func requestPermission() {
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    /// Makes the topmost normal window at `point` (Quartz coordinates) the active window.
    /// Does nothing over the bare desktop.
    static func focusWindow(at point: CGPoint) {
        guard let target = topWindow(at: point) else { return }
        guard isTrusted else {
            // Without Accessibility we can only ask for the app, and macOS may ignore it.
            NSRunningApplication(processIdentifier: target.pid)?.activate()
            return
        }

        let app = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(app, 1) // don't hang on an app that isn't responding
        let windows = axWindows(of: app)
        let window = windows.first { axFrame($0).map { isClose($0, target.frame) } ?? false }
                  ?? windows.first { axFrame($0)?.contains(point) ?? false }

        if let window { AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue) }
        if AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue) != .success {
            NSRunningApplication(processIdentifier: target.pid)?.activate()
        }
        if let window { AXUIElementPerformAction(window, kAXRaiseAction as CFString) }
    }

    /// The front-most normal (layer 0) window at the point, skipping our own windows.
    private static func topWindow(at point: CGPoint) -> (pid: pid_t, frame: CGRect)? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        let me = ProcessInfo.processInfo.processIdentifier
        for info in list { // listed front to back
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != me,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  frame.contains(point)
            else { continue }
            return (pid, frame)
        }
        return nil
    }

    private static func axWindows(of app: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success
        else { return [] }
        return value as? [AXUIElement] ?? []
    }

    private static func axFrame(_ window: AXUIElement) -> CGRect? {
        var pos: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &pos) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &size) == .success,
              let pos, let size,
              CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }
        var origin = CGPoint.zero, extent = CGSize.zero
        AXValueGetValue(pos as! AXValue, .cgPoint, &origin)
        AXValueGetValue(size as! AXValue, .cgSize, &extent)
        return CGRect(origin: origin, size: extent)
    }

    private static func isClose(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 2 && abs(a.minY - b.minY) < 2
            && abs(a.width - b.width) < 2 && abs(a.height - b.height) < 2
    }
}

// MARK: - Visual flash

final class FlashView: NSView {
    init(size: NSSize, pointer: NSPoint, scale: CGFloat) {
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true
        let color = NSColor(srgbRed: 0.55, green: 0.95, blue: 0.15, alpha: 1).cgColor // lime green

        let border = CAShapeLayer()
        border.contentsScale = scale
        border.path = CGPath(rect: bounds.insetBy(dx: 3, dy: 3), transform: nil)
        border.fillColor = nil
        border.strokeColor = color
        border.lineWidth = 6
        layer?.addSublayer(border)

        let radius: CGFloat = 36
        let ring = CAShapeLayer()
        ring.contentsScale = scale
        ring.path = CGPath(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2),
                           transform: nil)
        ring.position = pointer
        ring.fillColor = nil
        ring.strokeColor = color
        ring.lineWidth = 4
        layer?.addSublayer(ring)

        // The ring closes in on the pointer to draw the eye to it.
        let shrink = CABasicAnimation(keyPath: "transform.scale")
        shrink.fromValue = 4
        shrink.toValue = 1
        shrink.duration = 0.35
        shrink.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ring.add(shrink, forKey: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

final class Flasher {
    private var window: NSWindow?
    private var generation = 0

    func flash(on screen: NSScreen, pointer: NSPoint) {
        generation += 1
        let current = generation
        window?.orderOut(nil)

        let frame = screen.frame
        let w = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.level = .screenSaver
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        w.isReleasedWhenClosed = false
        w.contentView = FlashView(size: frame.size,
                                  pointer: NSPoint(x: pointer.x - frame.minX, y: pointer.y - frame.minY),
                                  scale: screen.backingScaleFactor)
        w.setFrame(frame, display: false)
        w.orderFrontRegardless()
        window = w

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self, self.generation == current else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.4
                w.animator().alphaValue = 0
            }, completionHandler: {
                MainActor.assumeIsolated {
                    guard self.generation == current else { return }
                    w.orderOut(nil)
                    self.window = nil
                }
            })
        }
    }
}

// MARK: - Shortcut recorder

final class ShortcutRecorder: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    private var monitor: Any?
    private var completion: ((Shortcut?) -> Void)?

    func record(_ completion: @escaping (Shortcut?) -> Void) {
        if let panel { panel.makeKeyAndOrderFront(nil); return }
        self.completion = completion

        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 90),
                        styleMask: [.titled, .closable], backing: .buffered, defer: false)
        p.title = "Change Shortcut"
        p.isReleasedWhenClosed = false
        p.delegate = self

        let label = NSTextField(labelWithString: "Press the new shortcut.\nUse ⌘, ⌥ or ⌃. Esc cancels.")
        label.alignment = .center
        label.font = .systemFont(ofSize: 13)
        label.translatesAutoresizingMaskIntoConstraints = false
        p.contentView?.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: p.contentView!.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: p.contentView!.centerYAnchor),
        ])

        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == UInt16(kVK_Escape) {
                self.finish(nil)
            } else if let shortcut = Shortcut(event: event) {
                self.finish(shortcut)
            } else {
                NSSound.beep()
            }
            return nil
        }

        panel = p
        p.center()
        NSApp.activate()
        p.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { finish(nil) }

    private func finish(_ shortcut: Shortcut?) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        let done = completion
        completion = nil
        panel?.delegate = nil
        panel?.close()
        panel = nil
        done?(shortcut)
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let hotkey = HotkeyManager()
    private let flasher = Flasher()
    private let recorder = ShortcutRecorder()
    private var shortcut = Shortcut.load()
    private var statusItem: NSStatusItem?
    private lazy var hopItem = NSMenuItem(title: "", action: #selector(hop), keyEquivalent: "")
    private lazy var loginItem = NSMenuItem(title: "Open at Login", action: #selector(toggleLogin),
                                            keyEquivalent: "")
    private lazy var focusItem = NSMenuItem(title: "Focus Window Under Cursor", action: #selector(toggleFocus),
                                            keyEquivalent: "")

    private var focusEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "focusWindow") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "focusWindow") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // `CursorHop --once` hops one time and quits, for use from scripts or other tools.
        if CommandLine.arguments.contains("--once") {
            hop()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { NSApp.terminate(nil) }
            return
        }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "cursorarrow.rays",
                                     accessibilityDescription: "CursorHop")
        let menu = NSMenu()
        menu.delegate = self
        hopItem.target = self
        loginItem.target = self
        focusItem.target = self
        menu.addItem(hopItem)
        menu.addItem(withTitle: "Change Shortcut…", action: #selector(changeShortcut), keyEquivalent: "")
            .target = self
        menu.addItem(focusItem)
        menu.addItem(loginItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit CursorHop", action: #selector(NSApplication.terminate(_:)),
                     keyEquivalent: "q").target = NSApp
        item.menu = menu
        statusItem = item

        hotkey.onPress = { [weak self] in self?.hop() }
        if !hotkey.register(shortcut) {
            showAlert("\(shortcut.label) is already in use. Choose another shortcut from the menu bar icon.")
        }
        if focusEnabled && !WindowFocus.isTrusted { WindowFocus.requestPermission() }
        refreshMenu()
    }

    func menuWillOpen(_ menu: NSMenu) { refreshMenu() }

    private func refreshMenu() {
        hopItem.title = "Hop to Next Display (\(shortcut.label))"
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        focusItem.state = focusEnabled ? .on : .off
    }

    @objc private func hop() {
        guard let result = DisplayHop.hop() else { NSSound.beep(); return }
        flasher.flash(on: result.screen, pointer: result.point)
        if focusEnabled {
            // Next run loop pass, so the flash draws first.
            let point = DisplayHop.quartzPoint(result.point)
            DispatchQueue.main.async { WindowFocus.focusWindow(at: point) }
        }
    }

    @objc private func toggleFocus() {
        focusEnabled.toggle()
        if focusEnabled && !WindowFocus.isTrusted { WindowFocus.requestPermission() }
        refreshMenu()
    }

    @objc private func changeShortcut() {
        hotkey.unregister()
        recorder.record { [weak self] new in
            guard let self else { return }
            if let new {
                if self.hotkey.register(new) {
                    self.shortcut = new
                    new.save()
                } else {
                    self.showAlert("\(new.label) is already in use. Try another one.")
                    _ = self.hotkey.register(self.shortcut)
                }
            } else {
                _ = self.hotkey.register(self.shortcut)
            }
            self.refreshMenu()
        }
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch {
            showAlert("Couldn't change Open at Login: \(error.localizedDescription)")
        }
        refreshMenu()
    }

    private func showAlert(_ text: String) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = text
        alert.runModal()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
