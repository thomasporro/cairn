import AppKit
import GitCore
import SwiftUI

/// Main-actor mirror of `CommandLog.shared` so the log sheet updates live.
@Observable @MainActor
final class CommandLogFeed {
    static let shared = CommandLogFeed()
    private(set) var entries: [CommandLogEntry] = []

    private init() {
        entries = CommandLog.shared.entries()
        CommandLog.shared.setListener { entry in
            Task { @MainActor in CommandLogFeed.shared.append(entry) }
        }
    }

    private func append(_ entry: CommandLogEntry) {
        guard !entries.contains(where: { $0.id == entry.id }) else { return }
        entries.append(entry)
        if entries.count > CommandLog.shared.limit { entries.removeFirst(entries.count - CommandLog.shared.limit) }
    }

    func clear() {
        CommandLog.shared.clear()
        entries.removeAll()
    }
}

/// Command Log (C# `ViewLogs`): git commands run for this repository, newest first.
struct CommandLogSheet: View {
    let model: RepoModel
    let onDismiss: () -> Void

    @State private var feed = CommandLogFeed.shared
    @State private var selection: CommandLogEntry.ID?
    @State private var failedOnly = false
    @State private var showsRecovery = false

    private var entries: [CommandLogEntry] {
        let path = model.url?.path ?? ""
        return feed.entries.reversed().filter {
            ($0.directory == path || $0.directory.hasPrefix(path + "/")) && (!failedOnly || $0.exitCode != 0)
                && (showsRecovery || !$0.isRecovery)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            SheetHeader(
                title: "Command Log",
                subtitle: "\(entries.count) recorded Git command\(entries.count == 1 ? "" : "s")",
                symbol: "terminal.fill"
            ) {
                HStack(spacing: Space.md) {
                    Toggle("Failed only", isOn: $failedOnly).toggleStyle(.checkbox)
                    Toggle("Recover Lost Work", isOn: $showsRecovery).toggleStyle(.checkbox)
                        .help("Also show the commands Cairn runs to save copies of your work")
                    Button("Clear") { feed.clear() }
                        .buttonStyle(.secondaryGlass)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                }
            }
            .gridProbe("header", area: "commandLog")

            Table(entries, selection: $selection) {
                TableColumn("Time") { entry in
                    Text(entry.start, format: .dateTime.hour().minute().second()).monospacedDigit()
                }
                .width(min: Layout.commandLogTimeWidth, max: Layout.commandLogTimeWidth)
                TableColumn("Command") { entry in
                    Text(entry.commandLine).font(.scaled(.body, design: .monospaced)).lineLimit(1).truncationMode(.tail).help(entry.commandLine)
                }
                TableColumn("Duration") { entry in
                    Text("\(Int((entry.duration * 1000).rounded())) ms").monospacedDigit().foregroundStyle(.secondary)
                }
                .width(min: Layout.commandLogNumberWidth, max: Layout.commandLogNumberWidth)
                TableColumn("Exit") { entry in
                    Text("\(entry.exitCode)")
                        .monospacedDigit()
                        .foregroundStyle(entry.exitCode == 0 ? Color.secondary : SemanticColor.error)
                        .accessibilityLabel(entry.exitCode == 0 ? "Succeeded" : "Failed with exit code \(entry.exitCode)")
                }
                .width(min: Layout.commandLogExitWidth, max: Layout.commandLogExitWidth)
            }
            .contextMenu(forSelectionType: CommandLogEntry.ID.self) { ids in
                Button("Copy Command") {
                    let lines = entries.filter { ids.contains($0.id) }.map(\.commandLine)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
                }
            }
            .gridProbe("table", area: "commandLog")

            ScrollView {
                Text(entries.first { $0.id == selection }?.output.nilIfEmpty ?? (selection == nil ? "Select a command to see its output." : "No output."))
                    .font(.scaled(.caption, design: .monospaced))
                    .foregroundStyle(selection == nil ? .secondary : .primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Space.sm)
            }
            .frame(height: Layout.commandLogOutputHeight)
            .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous).strokeBorder(Surface.hairline, lineWidth: 1))

            HStack {
                Text("\(entries.count) commands").font(.scaled(.caption)).foregroundStyle(.secondary)
                Spacer()
                Button("Done", action: onDismiss)
                    .zoomedButtonStyle(.glassProminent)
                    .buttonBorderShape(.capsule)
                    .keyboardShortcut(.defaultAction)
            }
            .gridProbe("actions", area: "commandLog")
        }
        .padding(Space.margin)
        .frame(width: Layout.commandLogWidth, height: Layout.commandLogHeight)
        .gridArea("commandLog", inset: Space.margin)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
