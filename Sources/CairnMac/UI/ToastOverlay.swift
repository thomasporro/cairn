import AppKit
import GitCore
import SwiftUI

enum ToastKind: Equatable, Sendable {
    case error
    case warning
    case info

    var symbolName: String {
        switch self {
        case .error: "exclamationmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .info: "info.circle.fill"
        }
    }

    @MainActor
    var tint: Color {
        switch self {
        case .error: SemanticColor.error
        case .warning: SemanticColor.warning
        case .info: Palette.accentText
        }
    }

    @MainActor
    var badgeFill: Color {
        switch self {
        case .error: Surface.errorFill
        case .warning: Surface.warningFill
        case .info: Surface.refFill
        }
    }

    var autoDismissSeconds: Duration {
        switch self {
        case .error: .seconds(8)
        case .warning: .seconds(7)
        case .info: .seconds(5)
        }
    }
}

/// A button on a toast, handled by the repository the toast belongs to.
enum ToastAction: Equatable, Sendable {
    /// Put the files of a Recover Lost Work copy back.
    case undo(snapshotID: String)
    /// Open Recover Lost Work on a copy.
    case recover(snapshotID: String)
    /// Open the account that could not sign in, or a new one with these details.
    case editAccount(HostingAccount, isNew: Bool, title: String)
    /// Open the host's page for a new pull request, or Cairn's own sheet for the branch `ref`.
    case createPullRequest(URL, noun: String, ref: String? = nil)
    case copyLink(URL)
    /// Get the merge of a pull request into the local branch.
    case pullBranch(String, isCurrent: Bool)
    /// `sha` is the commit it had when it was offered.
    case deleteLocalBranch(String, sha: String)

    var title: String {
        switch self {
        case .undo: "Undo"
        case .recover: "Recover…"
        case .editAccount(_, _, let title): title
        case .createPullRequest(_, let noun, _): "Create \(noun)…"
        case .copyLink: "Copy Link"
        case .pullBranch(let name, let isCurrent): "Pull \(name)\(isCurrent ? "…" : "")"
        case .deleteLocalBranch: "Delete Local Branch"
        }
    }

    var help: String {
        switch self {
        case .undo: "Put back the files this action removed"
        case .recover: "Open Recover Lost Work on this copy"
        case .editAccount: "Open the account in Settings"
        case .createPullRequest(_, _, let ref): ref == nil ? "Open the page for it in the browser" : "Ask for a review of this branch"
        case .copyLink: "Copy its address"
        case .pullBranch(let name, _): "Get the merge into your local \(name)"
        case .deleteLocalBranch(let name, _): "Delete your local \(name), which is merged"
        }
    }

    var symbol: String {
        switch self {
        case .undo: "arrow.uturn.backward"
        case .recover: "clock.arrow.circlepath"
        case .editAccount: "person.badge.key"
        case .createPullRequest: "arrow.triangle.branch"
        case .copyLink: "link"
        case .pullBranch: "arrow.down"
        case .deleteLocalBranch: "trash"
        }
    }
}

struct AppToast: Identifiable, Equatable, Sendable {
    let id: UUID
    let kind: ToastKind
    let title: String
    let message: String
    let details: String?
    let action: ToastAction?
    var secondAction: ToastAction?

    init(
        id: UUID = UUID(),
        kind: ToastKind = .error,
        title: String,
        message: String,
        details: String? = nil,
        action: ToastAction? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.message = message
        self.details = details
        self.action = action
    }

    init(checkoutError: CheckoutErrorPresentation) {
        self.init(
            kind: .error,
            title: checkoutError.title,
            message: checkoutError.message,
            details: checkoutError.details
        )
    }

    var copyableText: String {
        if let details, !details.isEmpty {
            return "\(title)\n\(message)\n\n\(details)"
        }
        return "\(title)\n\(message)"
    }
}

/// Bottom-trailing stack of in-app notification toasts (VS Code style).
struct ToastOverlayView: View {
    let toasts: [AppToast]
    var onAction: (ToastAction) -> Void = { _ in }
    let onDismiss: (UUID) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        VStack(alignment: .trailing, spacing: Space.sm) {
            ForEach(toasts) { toast in
                ToastCardView(toast: toast, onAction: { action in
                    onAction(action)
                    onDismiss(toast.id)
                }) {
                    onDismiss(toast.id)
                }
                .transition(
                    reduceMotion
                        ? .opacity
                        : .asymmetric(
                            insertion: .move(edge: .trailing).combined(with: .opacity),
                            removal: .opacity
                        )
                )
            }
        }
        .padding(Space.lg)
        .opacity(appearsActive ? 1 : 0.78)
        .animation(reduceMotion ? .default : .snappy(duration: 0.2), value: toasts.map(\.id))
    }
}

private struct ToastCardView: View {
    let toast: AppToast
    let onAction: (ToastAction) -> Void
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn
    @State private var isHovered = false
    @State private var isExpanded = false
    @State private var didCopy = false

    private var shouldAutoDismiss: Bool {
        // VoiceOver needs time to get to the button.
        !isHovered && !isExpanded && !(isVoiceOverOn && (toast.action ?? toast.secondAction) != nil)
    }

    private var hasDetails: Bool {
        if let details = toast.details, !details.isEmpty {
            return true
        }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: Space.md) {
                Image(systemName: toast.kind.symbolName)
                    .font(.scaled(.callout).weight(.semibold))
                    .foregroundStyle(toast.kind.tint)
                    .frame(width: Layout.toastIconBadgeSize, height: Layout.toastIconBadgeSize)
                    .background(
                        toast.kind.badgeFill,
                        in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(toast.title)
                        .font(.scaled(.callout).weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(toast.message)
                        .font(.scaled(.subheadline))
                        .foregroundStyle(.secondary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.scaled(.caption).weight(.semibold))
                }
                .buttonStyle(ToastCloseButtonStyle())
                .help("Dismiss notification")
                .accessibilityLabel("Dismiss notification")
            }
            .padding(.horizontal, Space.lg)
            .padding(.top, Space.md)
            .padding(.bottom, isExpanded && hasDetails ? Space.sm : Space.md)

            if isExpanded, let details = toast.details, !details.isEmpty {
                ScrollView {
                    Text(details)
                        .font(.scaled(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(Space.sm)
                }
                .frame(maxHeight: Zoom.pt(120))
                .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .strokeBorder(Surface.hairline, lineWidth: 1)
                }
                .padding(.horizontal, Space.lg)
                .padding(.bottom, Space.md)
            }

            Divider()

            HStack(spacing: Space.xs) {
                if hasDetails {
                    Button {
                        if reduceMotion {
                            isExpanded.toggle()
                        } else {
                            withAnimation(.snappy(duration: 0.2)) {
                                isExpanded.toggle()
                            }
                        }
                    } label: {
                        Label(
                            isExpanded ? "Hide Details" : "Details",
                            systemImage: isExpanded ? "chevron.down" : "chevron.right"
                        )
                    }
                    .buttonStyle(ToastFooterButtonStyle(isHighlighted: false))
                }

                Spacer(minLength: 0)

                ForEach([toast.secondAction, toast.action].compactMap { $0 }, id: \.title) { action in
                    Button { onAction(action) } label: { Label(action.title, systemImage: action.symbol) }
                        .buttonStyle(ToastFooterButtonStyle(isHighlighted: true))
                        .help(action.help)
                }

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(toast.copyableText, forType: .string)
                    didCopy = true
                } label: {
                    Label(
                        didCopy ? "Copied" : "Copy",
                        systemImage: didCopy ? "checkmark" : "doc.on.doc"
                    )
                }
                .buttonStyle(ToastFooterButtonStyle(isHighlighted: didCopy))
                .help("Copy notification text")
            }
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.xs)
        }
        .frame(width: Layout.toastWidth, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .shadow(color: Surface.tabShadow, radius: Space.md, y: Space.xs)
        .onHover { hovering in
            isHovered = hovering
        }
        .task(id: shouldAutoDismiss) {
            guard shouldAutoDismiss else { return }
            try? await Task.sleep(for: toast.kind.autoDismissSeconds)
            guard !Task.isCancelled else { return }
            onDismiss()
        }
        .task(id: didCopy) {
            guard didCopy else { return }
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            didCopy = false
        }
        .accessibilityElement(children: .contain)
        .gridProbe("toastCard", area: "toastOverlay")
    }
}

private struct ToastCloseButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isHovered || configuration.isPressed ? .primary : .secondary)
            .frame(width: Layout.toastCloseButtonSize, height: Layout.toastCloseButtonSize)
            .background(
                configuration.isPressed
                    ? Surface.controlPressFill
                    : (isHovered ? Surface.controlHoverFill : Color.clear),
                in: Circle()
            )
            .contentShape(Circle())
            .onHover { isHovered = $0 }
    }
}

private struct ToastFooterButtonStyle: ButtonStyle {
    let isHighlighted: Bool
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.scaled(.caption).weight(.medium))
            .foregroundStyle(
                isHighlighted
                    ? Palette.accentText
                    : (isHovered || configuration.isPressed ? .primary : .secondary)
            )
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.xs)
            .background(
                configuration.isPressed
                    ? Surface.controlPressFill
                    : (isHovered ? Surface.controlHoverFill : Color.clear),
                in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
            .onHover { isHovered = $0 }
    }
}
