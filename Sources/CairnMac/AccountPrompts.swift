import AppKit
import GitCore
import SwiftUI

/// What a command the user started may ask about accounts. Alerts, because they open over the sheet that waits for them.
@MainActor
enum AccountPrompts {
    /// Answers for self-checks, which cannot click an alert.
    static var testAnswer: (([HostingAccount]) -> HostingAccount?)?

    static let prompts = AccountSignIn.Prompts(
        chooseAccount: { await choose(for: $0, host: $1, from: $2) },
        explainKeychain: { _ in await explainKeychain() },
        warnExpiry: { await warnExpiry(of: $0) }
    )
    static weak var launcher: LauncherModel?

    private static func warnExpiry(of account: HostingAccount) {
        guard let launcher, HostingAccountsModel.shared.shouldWarnExpiry(of: account), let text = account.expiryText() else { return }
        launcher.active.showToast(AppToast(
            kind: .warning, title: "Access Token Expires Soon", message: "\(account.label): \(text.lowercased()).",
            action: .editAccount(account, isNew: false, title: "Replace Token…")
        ))
    }

    private static func choose(for repository: String, host: String, from accounts: [HostingAccount]) async -> HostingAccount? {
        if let testAnswer { return testAnswer(accounts) }
        let alert = NSAlert()
        alert.messageText = "Which account should Cairn use for “\(repository)”?"
        alert.informativeText = "Several accounts match \(host). Cairn remembers your choice. You can change it in the repository’s settings."
        let menu = NSPopUpButton(frame: .zero, pullsDown: false)
        // Not `addItems`: it drops titles that are the same.
        for account in accounts { menu.menu?.addItem(withTitle: account.label, action: nil, keyEquivalent: "") }
        menu.setAccessibilityLabel("Account")
        menu.sizeToFit()
        alert.accessoryView = menu
        alert.addButton(withTitle: "Use Account")
        alert.addButton(withTitle: "Cancel")
        guard await show(alert), accounts.indices.contains(menu.indexOfSelectedItem) else { return nil }
        return accounts[menu.indexOfSelectedItem]
    }

    private static func explainKeychain() async -> Bool {
        if testAnswer != nil { return true }
        let alert = NSAlert()
        alert.messageText = "Cairn needs your permission to read the access token."
        alert.informativeText = "macOS asks because Cairn was updated. Choose Always Allow in the next dialog."
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Cancel")
        return await show(alert)
    }

    /// Over the front sheet, such as Push. True for the first button.
    private static func show(_ alert: NSAlert) async -> Bool {
        // Nobody can answer in a test run.
        guard !TestRun.isActive else { return false }
        guard var window = NSApp.keyWindow ?? NSApp.mainWindow else { return alert.runModal() == .alertFirstButtonReturn }
        while let sheet = window.attachedSheet { window = sheet }
        return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
    }
}

/// The error of a command that talks to a remote, with the way to fix the account when that is the reason.
struct RemoteErrorBanner: View {
    let error: any Error
    let retry: () -> Void
    @Environment(LauncherModel.self) private var launcher
    private let accounts = HostingAccountsModel.shared
    /// Of the accounts when the command failed. Once the user changed them, it can run again.
    @State private var revision: Int?

    var body: some View {
        let fix = AccountFix(error)
        let isLocked = (error as? AccountSignInError)?.reason == .locked
        SheetBanner(kind: .error, message: "\(error)") {
            if isLocked || (fix != nil && revision != nil && revision != accounts.revision) {
                Button("Try Again") {
                    revision = accounts.revision
                    retry()
                }
                .controlSize(.small)
            } else if let fix {
                Button(fix.title) { launcher.editAccount(fix.editor) }.controlSize(.small)
            }
        }
        .onAppear { revision = accounts.revision }
    }
}

/// The account sheet that solves a failed sign-in.
struct AccountFix {
    let title: String
    let editor: AccountEditor

    init?(_ error: any Error) {
        guard let error = error as? AccountSignInError, let account = error.account else { return nil }
        switch error.reason {
        case .rejected: (title, editor) = ("Replace Token…", AccountEditor(existing: account))
        case .noToken: (title, editor) = ("Add Token…", AccountEditor(existing: account))
        case .noAccount: (title, editor) = ("Add Account…", AccountEditor(existing: nil, draft: account))
        case .locked, .severalAccounts: return nil
        }
    }
}

extension LauncherModel {
    /// Opens the account sheet in Settings > Git.
    func editAccount(_ editor: AccountEditor) {
        requestSettings(.git)
        HostingAccountsModel.shared.editor = editor
    }
}
