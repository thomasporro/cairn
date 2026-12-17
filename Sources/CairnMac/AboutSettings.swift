import AppKit
import GitCore
import SwiftUI

extension Bundle {
    /// "0.5.0 (202612171830)"
    var versionAndBuild: String {
        let version = object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(version) (\(build))"
    }
}

/// Settings > About: version, updates and links.
struct AboutSettings: View {
    @Bindable private var updater = AppUpdater.shared

    var body: some View {
        Section {
            HStack(spacing: Space.lg) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: Layout.aboutIconSize, height: Layout.aboutIconSize)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(spacing: Space.sm) {
                        Text("Cairn").font(.title2.weight(.semibold))
                        Text(AppInfo.stage)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, Space.sm)
                            .padding(.vertical, 2)
                            .background(Surface.countFill, in: Capsule())
                    }
                    Text("Version \(Bundle.main.versionAndBuild)")
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Text("A native Git client for macOS")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, Space.xs)
        }

        Section {
            Toggle(SettingsItem.automaticUpdates.title, isOn: $updater.checksAutomatically)
                .settingsItem(.automaticUpdates)
            Toggle("Download and install updates automatically", isOn: $updater.installsAutomatically)
                .disabled(!updater.checksAutomatically)
            LabeledContent {
                Button("Check Now") { updater.check() }
                    .disabled(!updater.canCheck)
            } label: {
                if let last = updater.lastCheck {
                    Text("Last checked \(last, format: .dateTime.day().month().year().hour().minute())")
                } else {
                    Text("Not checked yet")
                }
            }
        } header: {
            Text("Updates")
        } footer: {
            if !updater.isAvailable {
                Text("This copy was built from source, so it does not update itself.")
            }
        }
        .disabled(!updater.isAvailable)

        Section("Links") {
            link("GitHub", AppInfo.repositoryURL)
            link("Release Notes", AppInfo.releasesURL)
            link("License", AppInfo.licenseURL)
            link("SourceGit, which Cairn is based on", AppInfo.sourceGitURL)
        }
    }

    private func link(_ title: String, _ url: URL) -> some View {
        LabeledContent(title) {
            Link(url.absoluteString.replacingOccurrences(of: "https://", with: ""), destination: url)
                .lineLimit(1)
                .truncationMode(.middle)
                .help("Open in your browser")
        }
    }
}

/// Settings > Report a Bug: fills in an issue on GitHub. The person sends it there, with their own account.
struct BugReportSettings: View {
    @State private var title = ""
    @State private var description = ""
    @State private var gitVersion = ""
    @Environment(\.openURL) private var openURL

    private var macOS: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "")
    }

    private var issueURL: URL? {
        AppInfo.bugReportURL(
            title: title, description: description,
            version: Bundle.main.versionAndBuild, macOS: macOS, git: gitVersion
        )
    }

    var body: some View {
        Section {
            TextField("Title", text: $title, prompt: Text("What goes wrong, in a few words"))
                .settingsItem(.reportBug)
            VStack(alignment: .leading, spacing: Space.sm) {
                Text("What happened?")
                TextEditor(text: $description)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(Space.xs)
                    .frame(height: Layout.commitEditorMaxHeight)
                    .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                            .strokeBorder(Surface.hairline, lineWidth: 1)
                    }
                    .accessibilityLabel("What happened?")
                Text("What you did, what you expected, and what you saw instead.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }

        Section {
            LabeledContent("Cairn", value: Bundle.main.versionAndBuild)
            LabeledContent("macOS", value: macOS)
            LabeledContent("Git", value: gitVersion.isEmpty ? "Not found" : gitVersion)
        } header: {
            Text("Included in the Report")
        } footer: {
            HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                if issueURL == nil {
                    Label("The description is too long for a link. Shorten it, or add the rest on GitHub.",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(SemanticColor.error)
                } else {
                    Text("Opens GitHub in your browser, where you send the report. You need a GitHub account. Leave out private code and names.")
                }
                Spacer(minLength: 0)
                Button("Continue on GitHub") { issueURL.map { openURL($0) } }
                    .buttonStyle(.borderedProminent)
                    .disabled(issueURL == nil || title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .task {
            let home = FileManager.default.homeDirectoryForCurrentUser
            let output = (try? await Git.run(["--version"], in: home)) ?? ""
            gitVersion = output.replacingOccurrences(of: "git version ", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}
