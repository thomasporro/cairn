import AppKit
import GitCore
import SwiftUI

/// Settings > Appearance: everything about how Cairn looks.
struct AppearanceSettings: View {
    @Bindable private var store = ThemeStore.shared
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        Section {
            Picker(SettingsItem.theme.title, selection: $settings.value.theme) {
                Text("Match System").tag(AppPreferences.Theme.system)
                Text("Light").tag(AppPreferences.Theme.light)
                Text("Dark").tag(AppPreferences.Theme.dark)
            }
            .settingsItem(.theme)
            .zoomedFormPicker(SettingsItem.theme.title)
            AccentPreview()
                .padding(.vertical, Space.xs)
            LabeledContent(SettingsItem.accentColor.title) {
                VStack(alignment: .trailing, spacing: Space.xs) {
                    HStack(spacing: Space.sm) {
                        ForEach(Theme.all) { theme in
                            AccentSwatch(theme: theme, selected: store.themeID == theme.id) {
                                store.themeID = theme.id
                            }
                        }
                    }
                    Text(store.theme.name)
                        .font(.scaled(.caption))
                        .foregroundStyle(.secondary)
                }
            }
            .settingsItem(.accentColor)
        }
        Section {
            AppIconPickerRow(selectedID: $settings.value.appIcon)
                .settingsItem(.appIcon)
        } header: {
            Text("App Icon")
                .zoomedSectionHeader()
        } footer: {
            Text("Light, Dark, Clear, and Tinted icon styles follow your macOS Appearance settings.")
                .font(.scaled(.caption))
                .foregroundStyle(.secondary)
        }
        Section {
            Picker(SettingsItem.editorFont.title, selection: $settings.value.monospaceFontFamily) {
                Text("System Monospaced").tag("")
                Divider()
                ForEach(Self.monospacedFamilies, id: \.self) { Text($0).tag($0) }
            }
            .settingsItem(.editorFont)
            .zoomedFormPicker(SettingsItem.editorFont.title)
            Stepper(value: $settings.value.editorFontSize, in: 9...24, step: 1) {
                LabeledContent(SettingsItem.editorFontSize.title, value: "\(Int(settings.value.editorFontSize)) pt")
            }
            .settingsItem(.editorFontSize)
            Text("let greeting = \"Hello, Cairn\"")
                .font(settings.codeFont)
                .foregroundStyle(.secondary)
        } header: {
            Text("Editor Font")
                .zoomedSectionHeader()
        }
        Section {
            Toggle(
                SettingsItem.collapsedFolders.title,
                isOn: $settings.value.keepCurrentBranchVisibleInCollapsedFolders
            )
            .settingsItem(.collapsedFolders)
            .zoomedFormSwitch(SettingsItem.collapsedFolders.title)
        } header: {
            Text("Sidebar")
                .zoomedSectionHeader()
        } footer: {
            Text("When enabled, collapsing a branch folder hides sibling branches while keeping the checked-out branch visible.")
                .font(.scaled(.caption))
                .foregroundStyle(.secondary)
        }
        Section {
            Toggle(
                SettingsItem.compactBranchNames.title,
                isOn: $settings.value.useCompactBranchNamesInGraph
            )
            .settingsItem(.compactBranchNames)
            .zoomedFormSwitch(SettingsItem.compactBranchNames.title)
        } header: {
            Text("Commit Graph")
                .zoomedSectionHeader()
        } footer: {
            Text("Combines a local branch and its matching remote branches on the same commit into a single badge.")
                .font(.scaled(.caption))
                .foregroundStyle(.secondary)
        }
        Section {
            Toggle(SettingsItem.avatars.title, isOn: $settings.value.showsAvatars)
                .settingsItem(.avatars)
                .zoomedFormSwitch(SettingsItem.avatars.title)
        } header: {
            Text("Authors")
                .zoomedSectionHeader()
        } footer: {
            Text("Gravatar and Libravatar get a code made from the author's email address, and the repository's hosting service can get the address itself. When off, Cairn asks none of them and shows initials.")
                .font(.scaled(.caption))
                .foregroundStyle(.secondary)
        }
    }
}

extension AppearanceSettings {
    /// Installed fixed-pitch font families, read once.
    static let monospacedFamilies: [String] = NSFontManager.shared.availableFontFamilies.filter { family in
        NSFont(name: family, size: 13).map { $0.isFixedPitch || $0.fontDescriptor.symbolicTraits.contains(.monoSpace) } ?? false
    }
}

/// A small sample Cairn window in the chosen accent. It redraws as people pick a color.
private struct AccentPreview: View {
    private let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            content
        }
        .frame(height: Zoom.pt(152))
        .background(.background, in: shape)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.separator, lineWidth: 1))
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of the accent color")
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.xs) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle().fill(.quaternary).frame(width: Space.sm, height: Space.sm)
                }
            }
            .padding(.leading, Space.xs)
            .padding(.bottom, Space.sm)
            sidebarRow("Local Changes", symbol: "square.and.pencil", selected: true)
            sidebarRow("History", symbol: "square.stack.3d.up", selected: false)
            sidebarRow("main", symbol: "arrow.triangle.branch", selected: false)
            Spacer(minLength: 0)
        }
        .padding(Space.sm)
        .frame(width: Layout.previewSidebarWidth)
        .background(.background.secondary)
    }

    private func sidebarRow(_ title: String, symbol: String, selected: Bool) -> some View {
        Label(title, systemImage: symbol)
            .font(.scaled(.callout))
            .lineLimit(1)
            .foregroundStyle(selected ? Palette.onAccent : .primary)
            .padding(.horizontal, Space.sm)
            .frame(maxWidth: .infinity, minHeight: Space.xxl, alignment: .leading)
            .background(selected ? Palette.accent : .clear,
                        in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text("Local Changes").font(.scaled(.headline))
                Spacer()
                Text("2 staged").font(.scaled(.caption)).foregroundStyle(Palette.accentText)
            }
            fileRow("ContentView.swift", staged: true)
            fileRow("Theme.swift", staged: false, badge: "main")
            Spacer(minLength: 0)
            // Drawn, not real controls: the preview is a picture, and real
            // controls turn gray when the window is not in front.
            HStack {
                Label("Commit", systemImage: "checkmark")
                    .font(.scaled(.callout).weight(.medium))
                    .foregroundStyle(Palette.onAccent)
                    .padding(.horizontal, Space.md)
                    .frame(height: Space.xxl)
                    .background(Palette.accent, in: Capsule())
                Spacer()
                Text("Amend").font(.scaled(.caption)).foregroundStyle(.secondary)
                Capsule()
                    .fill(Palette.accent)
                    .frame(width: Zoom.pt(28), height: Space.lg)
                    .overlay(alignment: .trailing) {
                        Circle().fill(.white).padding(2).shadow(color: .black.opacity(0.2), radius: 1, y: 1)
                    }
            }
        }
        .padding(Space.md)
    }

    private func fileRow(_ title: String, staged: Bool, badge: String? = nil) -> some View {
        HStack(spacing: Space.sm) {
            Image(systemName: staged ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(staged ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            Text(title)
                .foregroundStyle(staged ? .secondary : .primary)
                .lineLimit(1)
            Spacer()
            if let badge {
                Text(badge)
                    .font(.scaled(.caption).weight(.medium))
                    .foregroundStyle(Palette.accentText)
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, 2)
                    .background(Surface.refFill, in: Capsule())
            }
        }
        .font(.scaled(.callout))
    }
}

/// One color dot, like the accent row in System Settings.
private struct AccentSwatch: View {
    let theme: Theme
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            Circle()
                .fill(fill)
                .frame(width: Space.lg, height: Space.lg)
                .overlay {
                    if selected {
                        Circle().fill(theme.onAccent).frame(width: Zoom.pt(6), height: Zoom.pt(6)) // grid: ok swatch dot
                    }
                }
                .overlay(Circle().strokeBorder(.primary.opacity(0.15), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(theme.name)
        .accessibilityLabel(theme.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var fill: AnyShapeStyle {
        if let tint = theme.tint {
            AnyShapeStyle(tint)
        } else {
            AnyShapeStyle(AngularGradient(colors: [.red, .orange, .yellow, .green, .blue, .purple, .pink, .red],
                                          center: .center))
        }
    }
}

/// Grid of pre-rendered Liquid Glass app icon options in Settings > Appearance.
private struct AppIconPickerRow: View {
    @Binding var selectedID: String

    private var selected: AppIconStyle { AppIconStyle.resolve(selectedID) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text("Color")
                Spacer()
                Text(selected.name)
                    .font(.scaled(.caption))
                    .foregroundStyle(.secondary)
            }
            // Wraps instead of a fixed row: nine 44 pt tiles are wider than the page below 100 % (the sidebar
            // does not shrink with the zoom), and a page too wide moves the whole Settings window sideways.
            // No gap between tiles: each already rings its 36 pt icon.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: Zoom.pt(44)), spacing: 0)], spacing: Space.xs) {
                ForEach(AppIconStyle.all) { style in
                    AppIconOptionButton(
                        style: style,
                        selected: selected.id == style.id
                    ) {
                        selectedID = style.id
                    }
                }
            }
        }
        .padding(.vertical, Space.xs)
    }
}

private struct AppIconOptionButton: View {
    let style: AppIconStyle
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            ZStack {
                if let image = style.image(dark: false) {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        // Draws the icon body (412 of 512 px) at 40 pt, so the 36 pt clip cuts off its
                        // glass rim, which turns into a broken light outline at this size.
                        .frame(width: Zoom.pt(40) * 512 / 412, height: Zoom.pt(40) * 512 / 412)
                } else {
                    Rectangle().fill(style.swatchColor.gradient)
                }
            }
            .frame(width: Zoom.pt(36), height: Zoom.pt(36))
            .clipShape(RoundedRectangle(cornerRadius: Radius.row, style: .continuous))
            .frame(width: Zoom.pt(44), height: Zoom.pt(44))
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                        .strokeBorder(Palette.accent, lineWidth: 2)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(style.name)
        .accessibilityLabel(style.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
