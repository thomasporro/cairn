import AppKit
import GitCore
import SwiftUI

enum ImageDiffMode: String, CaseIterable, Identifiable {
    case sideBySide, swipe, blend
    var id: String { rawValue }
    var title: String {
        switch self {
        case .sideBySide: "Side by Side"
        case .swipe: "Swipe"
        case .blend: "Blend"
        }
    }
}

/// Old vs new image of a binary diff, side by side, by swipe, or by blend (C# `Views/ImageDiffView.axaml`).
struct ImageDiffView: View {
    let target: DiffTarget
    let repoURL: URL

    @Bindable private var settings = AppSettings.shared
    private var mode: ImageDiffMode {
        get { ImageDiffMode(rawValue: settings.value.imageDiffMode) ?? .sideBySide }
        nonmutating set { settings.value.imageDiffMode = newValue.rawValue }
    }
    @State private var old: LoadedImage?
    @State private var new: LoadedImage?
    @State private var loaded = false
    @State private var fraction = 0.5

    struct LoadedImage {
        let image: NSImage
        let bytes: Int
        var caption: String {
            "\(image.pixelDescription) · \(RevisionFilePreview.format(bytes))"
        }
    }

    var body: some View {
        VStack(spacing: Space.md) {
            GlassSegmentedControl(
                options: ImageDiffMode.allCases,
                selection: Binding(get: { mode }, set: { mode = $0 })
            ) { $0.title }
            .fixedSize()

            if !loaded {
                ProgressView().frame(maxHeight: .infinity)
            } else {
                switch mode {
                case .sideBySide:
                    HStack(alignment: .top, spacing: Space.lg) {
                        panel("Old", old)
                        panel("New", new)
                    }
                case .swipe, .blend:
                    overlay
                    Slider(value: $fraction, in: 0...1) {
                        Text(mode == .swipe ? "Swipe" : "Blend")
                    }
                    .labelsHidden()
                    .frame(maxWidth: Layout.imageDiffSliderWidth)
                    HStack {
                        caption("Old", old)
                        Spacer()
                        caption("New", new)
                    }
                }
            }
        }
        .padding(Space.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .gridArea("imageDiff", inset: Space.lg)
        .task(id: target) { await load() }
    }

    private func panel(_ title: String, _ image: LoadedImage?) -> some View {
        VStack(spacing: Space.sm) {
            Group {
                if let image {
                    Image(nsImage: image.image).resizable().scaledToFit()
                        .frame(maxWidth: image.image.size.width, maxHeight: image.image.size.height)
                } else {
                    ContentUnavailableView(title == "Old" ? "Added" : "Deleted", systemImage: "photo")
                        .zoomedEmptyState()
                }
            }
            .frame(maxWidth: .infinity)
            caption(title, image)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func caption(_ title: String, _ image: LoadedImage?) -> some View {
        Text("\(title): \(image?.caption ?? "none")")
            .font(.scaled(.caption))
            .foregroundStyle(.secondary)
    }

    /// Old below, new on top: swipe reveals new from the left, blend fades new in.
    private var overlay: some View {
        let size = CGSize(
            width: max(old?.image.size.width ?? 0, new?.image.size.width ?? 0),
            height: max(old?.image.size.height ?? 0, new?.image.size.height ?? 0)
        )
        return GeometryReader { geo in
            let scale = min(1, geo.size.width / max(size.width, 1), geo.size.height / max(size.height, 1))
            let shown = CGSize(width: size.width * scale, height: size.height * scale)
            ZStack(alignment: .topLeading) {
                if let old {
                    Image(nsImage: old.image).resizable()
                        .frame(width: old.image.size.width * scale, height: old.image.size.height * scale)
                }
                if let new {
                    Image(nsImage: new.image).resizable()
                        .frame(width: new.image.size.width * scale, height: new.image.size.height * scale)
                        .frame(width: shown.width, height: shown.height, alignment: .topLeading)
                        .opacity(mode == .blend ? fraction : 1)
                        .mask(alignment: .leading) {
                            Rectangle().frame(width: mode == .swipe ? shown.width * fraction : shown.width)
                        }
                }
                if mode == .swipe {
                    Rectangle().fill(Palette.accent).frame(width: 2)
                        .frame(width: shown.width * fraction, height: shown.height, alignment: .trailing)
                }
            }
            .frame(width: shown.width, height: shown.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func load() async {
        let sources = ImageDiff.sources(for: target)
        async let oldData = ImageDiff.load(sources.old, in: repoURL)
        async let newData = ImageDiff.load(sources.new, in: repoURL)
        let (o, n) = await (oldData, newData)
        guard !Task.isCancelled else { return }
        old = o.flatMap { d in NSImage(data: d).map { LoadedImage(image: $0, bytes: d.count) } }
        new = n.flatMap { d in NSImage(data: d).map { LoadedImage(image: $0, bytes: d.count) } }
        loaded = true
    }
}
