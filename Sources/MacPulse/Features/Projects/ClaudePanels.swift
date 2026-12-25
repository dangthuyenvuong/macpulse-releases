import ApplicationServices
import Foundation
import MacPulseCore

/// Closes a chat app's side columns while its window is docked, where space is
/// short, and opens the same ones again afterwards. Claude's left one has a
/// menu item; the others only a button in the page. All are found by their
/// English names, which are the apps' own and may change. A button is pressed
/// only when its name, or its state, says the column is open.
enum ClaudePanels {
    struct Hidden: Sendable {
        var sidebar = false
        /// Names of the right-hand buttons that were pressed.
        var buttons: [String] = []

        /// Adds what a later round closed.
        mutating func add(_ other: Hidden) {
            sidebar = sidebar || other.sidebar
            buttons += other.buttons.filter { !buttons.contains($0) }
        }
    }

    private struct Controls {
        /// The buttons: the name while open, and while closed.
        let pairs: [String: String]
        /// One button for both states, which says which one it is in.
        let toggle: String
    }

    private static func controls(_ target: ChatApp) -> Controls {
        switch target {
        case .claude:
            Controls(pairs: [
                "hide side panel": "show side panel",
                "hide session rail": "show session rail",
                "hide activity panel": "show activity panel",
            ], toggle: "activity panel")
        case .codex:
            Controls(pairs: ["hide sidebar": "show sidebar"], toggle: "summary")
        }
    }

    /// Slow: call it away from the main actor. Cancelling returns what was
    /// closed so far.
    static func hide(_ target: ChatApp, pid: pid_t) async -> Hidden {
        let controls = controls(target)
        let app = application(pid)
        var hidden = Hidden()
        if target == .claude { hidden.sidebar = pressMenuItem("Hide Sidebar", in: app) }
        // The page is not described until an assistive app asks for it.
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        // ChatGPT does not take that one. This one also makes windows slow to
        // move, so it is put back once the buttons are pressed.
        if target == .codex { setEnhanced(true, app) }
        defer { if target == .codex { setEnhanced(false, app) } }
        for _ in 0..<12 where !Task.isCancelled {
            let found = buttons(controls, in: app)
            for (element, name) in found {
                guard controls.pairs[name] != nil || (name == controls.toggle && isOn(element)) else { continue }
                if press(element) { hidden.buttons.append(name) }
            }
            if !found.isEmpty { break }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return hidden
    }

    static func show(_ hidden: Hidden, of target: ChatApp, pid: pid_t) async {
        let controls = controls(target)
        let app = application(pid)
        if hidden.sidebar { _ = pressMenuItem("Show Sidebar", in: app) }
        guard !hidden.buttons.isEmpty else { return }
        // The page redraws after the window gets its size back.
        try? await Task.sleep(for: .milliseconds(500))
        if target == .codex { setEnhanced(true, app) }
        defer { if target == .codex { setEnhanced(false, app) } }
        var found = buttons(controls, in: app)
        // A page that was not being described takes a moment to be.
        for _ in 0..<6 where found.isEmpty {
            try? await Task.sleep(for: .milliseconds(500))
            found = buttons(controls, in: app)
        }
        for name in hidden.buttons {
            let wanted = controls.pairs[name] ?? name
            if let match = found.first(where: {
                $0.name == wanted && !(wanted == controls.toggle && isOn($0.element))
            }) {
                _ = press(match.element)
            }
        }
    }

    private static func setEnhanced(_ isOn: Bool, _ app: AXUIElement) {
        AXUIElementSetAttributeValue(
            app, "AXEnhancedUserInterface" as CFString, isOn ? kCFBooleanTrue : kCFBooleanFalse
        )
    }

    private static func application(_ pid: pid_t) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        return app
    }

    private static func pressMenuItem(_ title: String, in app: AXUIElement) -> Bool {
        guard let bar = value(app, kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID()
        else { return false }
        let items = children(bar as! AXUIElement).flatMap(children).flatMap(children)
        guard let item = items.first(where: { value($0, kAXTitleAttribute) as? String == title })
        else { return false }
        return press(item)
    }

    /// The column buttons now on the page, open or closed.
    private static func buttons(_ controls: Controls, in app: AXUIElement) -> [(element: AXUIElement, name: String)] {
        let names = Set(controls.pairs.keys).union(controls.pairs.values).union([controls.toggle])
        var queue = value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        var result: [(element: AXUIElement, name: String)] = []
        var next = 0
        // Breadth first and bounded: a long chat is a very large page.
        while next < queue.count, next < 20_000, !Task.isCancelled {
            let element = queue[next]
            next += 1
            let role = value(element, kAXRoleAttribute) as? String
            if role == kAXButtonRole || role == kAXCheckBoxRole {
                let name = [kAXDescriptionAttribute, kAXTitleAttribute]
                    .lazy.compactMap { value(element, $0) as? String }
                    .first { !$0.isEmpty }?.lowercased()
                if let name, names.contains(name) { result.append((element, name)) }
            } else {
                queue += children(element)
            }
        }
        return result
    }

    private static func isOn(_ element: AXUIElement) -> Bool {
        value(element, kAXExpandedAttribute) as? Bool == true || value(element, kAXValueAttribute) as? Int == 1
    }

    private static func press(_ element: AXUIElement) -> Bool {
        AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success ? result : nil
    }
}
