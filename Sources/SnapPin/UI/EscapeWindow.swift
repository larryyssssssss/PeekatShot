import AppKit

extension NSEvent {
    var isPlainEscape: Bool {
        type == .keyDown && keyCode == 53 &&
            modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
    }
}

extension NSWindow {
    func acceptsEscape(_ event: NSEvent) -> Bool {
        event.isPlainEscape && (firstResponder as? NSTextView)?.hasMarkedText() != true
    }
}

extension NSAlert {
    func runModalWithEscape() -> NSApplication.ModalResponse {
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak window] event in
            guard let window, event.window === window, window.acceptsEscape(event) else { return event }
            if !event.isARepeat { NSApp.stopModal(withCode: .cancel) }
            return nil
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        return runModal()
    }
}

// Handle Esc at the window so a focused control cannot swallow page dismissal.
@MainActor
final class EscapeWindow: NSWindow {
    var onEscape: (() -> Void)?

    override func sendEvent(_ event: NSEvent) {
        guard acceptsEscape(event) else { super.sendEvent(event); return }
        if !event.isARepeat { cancelOperation(nil) }
    }

    override func cancelOperation(_ sender: Any?) {
        if let onEscape { onEscape() }
        else { performClose(sender) }
    }
}

@MainActor
class EscapePanel: NSPanel {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        guard acceptsEscape(event) else { super.sendEvent(event); return }
        if !event.isARepeat { cancelOperation(nil) }
    }

    override func cancelOperation(_ sender: Any?) {
        if let onEscape { onEscape() }
        else { close() }
    }
}
