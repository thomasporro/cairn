import AppKit
import Foundation
import GitCore

@MainActor
enum AskpassRunner {
    static func run(arguments: [String]) -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let rawPrompt = arguments.dropFirst().first ?? ""
        let parsed = Askpass.parsePrompt(rawPrompt)

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Credentials Required"
        alert.informativeText = parsed.message
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Cancel")

        let field: NSTextField
        if parsed.isSecret {
            field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        } else {
            field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        }
        field.placeholderString = parsed.isSecret ? "Password or passphrase" : "Username"
        field.setAccessibilityLabel(parsed.message)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        app.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            let value = field.stringValue
            field.stringValue = ""
            if let data = (value + "\n").data(using: .utf8) {
                FileHandle.standardOutput.write(data)
            }
            return 0
        }

        return 1
    }
}
