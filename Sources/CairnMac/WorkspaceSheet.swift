import GitCore
import SwiftUI

/// Configure Workspaces sheet: create, rename, recolor, reorder, switch, and delete saved tab sets
/// (mirrors C# `Views/ConfigureWorkspace.axaml`).
struct WorkspaceSheet: View {
    var launcher: LauncherModel
    @Environment(\.dismiss) private var dismiss

    @State private var selectedID: UUID?

    private var selectedWorkspace: Workspace? {
        guard let selectedID else { return launcher.workspaces.first }
        return launcher.workspaces.first { $0.id == selectedID } ?? launcher.workspaces.first
    }

    private var selectedIndex: Int? {
        guard let id = selectedWorkspace?.id else { return nil }
        return launcher.workspaces.firstIndex { $0.id == id }
    }

    private var canDeleteSelected: Bool {
        guard let selected = selectedWorkspace else { return false }
        return selected.id != launcher.activeWorkspaceID && launcher.workspaces.count > 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            SheetHeader(
                title: "Configure Workspaces",
                subtitle: "\(launcher.workspaces.count) saved workspace\(launcher.workspaces.count == 1 ? "" : "s")",
                symbol: "square.grid.2x2.fill"
            )
            .gridProbe("workspacesHeader", area: "workspacesSheet")

            HStack(alignment: .top, spacing: Space.lg) {
                workspaceListColumn
                    .frame(width: Layout.commitDetailTabsWidth)
                    .gridProbe("workspacesList", area: "workspacesSheet", edge: nil)

                detailColumn
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .gridProbe("workspacesDetail", area: "workspacesSheet", edge: nil)
            }
            .frame(height: Layout.commitDiffMinHeight)

            GlassEffectContainer(spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    if let selected = selectedWorkspace, selected.id != launcher.activeWorkspaceID {
                        Button("Switch to Workspace") {
                            launcher.switchWorkspace(to: selected.id)
                            dismiss()
                        }
                        .buttonStyle(.secondaryGlass)
                    }
                    Spacer()
                    Button("Done") {
                        dismiss()
                    }
                    .zoomedButtonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .buttonBorderShape(.capsule)
            .gridProbe("workspacesFooter", area: "workspacesSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.wideSheetWidth)
        .gridArea("workspacesSheet", inset: Space.margin)
        .noInitialFocus()
        .onExitCommand { dismiss() }
        .onAppear {
            if selectedID == nil {
                selectedID = launcher.activeWorkspaceID
            }
        }
    }

    private var workspaceListColumn: some View {
        VStack(spacing: Space.sm) {
            List(launcher.workspaces, selection: $selectedID) { workspace in Group {
                HStack(spacing: Space.sm) {
                    Circle()
                        .fill(launcher.accentColor(for: workspace))
                        .frame(width: Space.sm, height: Space.sm)
                        .accessibilityHidden(true)

                    Text(workspace.name.isEmpty ? "Untitled" : workspace.name)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: Space.xs)

                    if workspace.id == launcher.activeWorkspaceID {
                        Text("Active")
                            .font(.scaled(.caption2).weight(.medium))
                            .foregroundStyle(Palette.accentText)
                            .padding(.horizontal, Space.xs)
                            .padding(.vertical, 2)
                            .background(Surface.refFill, in: Capsule())
                    } else if !workspace.repos.isEmpty {
                        Text("\(workspace.repos.count)")
                            .font(.scaled(.caption2).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .tag(workspace.id)
            }.zoomedListRows() }
            .listStyle(.inset)
            .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.xs))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.xs)
                    .stroke(Surface.hairline, lineWidth: 1)
            )

            HStack(spacing: Space.xs) {
                Button {
                    let created = launcher.createWorkspace()
                    selectedID = created.id
                } label: {
                    Image(systemName: "plus")
                }
                .controlSize(.small)
                .help("Add a new workspace")
                .accessibilityLabel("Add Workspace")

                Button {
                    guard let id = selectedWorkspace?.id else { return }
                    let fallback = launcher.activeWorkspaceID
                    launcher.deleteWorkspace(id: id)
                    selectedID = fallback
                } label: {
                    Image(systemName: "minus")
                }
                .controlSize(.small)
                .disabled(!canDeleteSelected)
                .help(canDeleteSelected ? "Delete selected workspace" : "The active workspace cannot be deleted")
                .accessibilityLabel("Delete Workspace")

                Spacer()

                Button {
                    if let id = selectedWorkspace?.id {
                        launcher.moveWorkspace(id: id, delta: -1)
                    }
                } label: {
                    Image(systemName: "chevron.up")
                }
                .controlSize(.small)
                .disabled((selectedIndex ?? 0) == 0)
                .help("Move workspace up")
                .accessibilityLabel("Move Workspace Up")

                Button {
                    if let id = selectedWorkspace?.id {
                        launcher.moveWorkspace(id: id, delta: 1)
                    }
                } label: {
                    Image(systemName: "chevron.down")
                }
                .controlSize(.small)
                .disabled(selectedIndex == nil || selectedIndex == launcher.workspaces.count - 1)
                .help("Move workspace down")
                .accessibilityLabel("Move Workspace Down")
            }
        }
    }

    @ViewBuilder
    private var detailColumn: some View {
        if let workspace = selectedWorkspace {
            let nameBinding = Binding<String>(
                get: {
                    launcher.workspaces.first { $0.id == workspace.id }?.name ?? workspace.name
                },
                set: { newValue in
                    launcher.renameWorkspace(id: workspace.id, name: newValue)
                }
            )

            VStack(alignment: .leading, spacing: Space.md) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Name")
                        .font(.scaled(.caption).weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("Workspace name", text: nameBinding)
                        .textFieldStyle(.roundedBorder)
                }

                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Accent Color")
                        .font(.scaled(.caption).weight(.semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: Space.sm) {
                        ForEach(Theme.all) { theme in
                            let isSelected = workspace.color == theme.id
                            Button {
                                launcher.recolorWorkspace(id: workspace.id, color: theme.id)
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(theme.accent)
                                        .frame(width: Space.lg, height: Space.lg)
                                    if isSelected {
                                        Image(systemName: "checkmark")
                                            .font(.scaled(.caption2).bold())
                                            .foregroundStyle(theme.onAccent)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .help(theme.name)
                            .accessibilityLabel("\(theme.name) accent color")
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                }

                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Saved Tabs (\(workspace.repos.count))")
                        .font(.scaled(.caption).weight(.semibold))
                        .foregroundStyle(.secondary)

                    if workspace.repos.isEmpty {
                        Text("No open repositories saved in this workspace yet.")
                            .font(.scaled(.caption))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .padding(Space.sm)
                            .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.xs))
                            .overlay(
                                RoundedRectangle(cornerRadius: Radius.xs)
                                    .stroke(Surface.hairline, lineWidth: 1)
                            )
                    } else {
                        ScrollView(.vertical) {
                            VStack(alignment: .leading, spacing: Space.xs) {
                                ForEach(workspace.repos, id: \.self) { path in
                                    HStack(spacing: Space.xs) {
                                        Image(systemName: "folder")
                                            .font(.scaled(.caption))
                                            .foregroundStyle(.secondary)
                                        Text((path as NSString).lastPathComponent)
                                            .font(.scaled(.callout).weight(.medium))
                                            .lineLimit(1)
                                        Text(path)
                                            .font(.scaled(.caption))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                            .help(path)
                                    }
                                }
                            }
                            .padding(Space.sm)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.xs))
                        .overlay(
                            RoundedRectangle(cornerRadius: Radius.xs)
                                .stroke(Surface.hairline, lineWidth: 1)
                        )
                    }
                }
            }
        }
    }
}
