import Charts
import GitCore
import SwiftUI

// Parts of the Statistics page (`StatisticsView`).

/// A titled card on the Statistics page.
struct StatCard<Content: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.scaled(.headline))
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.scaled(.caption))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            content
        }
        .padding(Space.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Surface.sheetSectionFill, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).stroke(Surface.sheetSectionBorder, lineWidth: 1))
    }
}

struct LineCounts: Equatable {
    let added: Int
    let removed: Int
}

/// "+12 −3" in the diff colors; the signs carry the meaning, not the color.
struct LineCountsLabel: View {
    let counts: LineCounts

    var body: some View {
        HStack(spacing: Space.xs) {
            Text("+\(counts.added.formatted())").foregroundStyle(SemanticColor.added)
            Text("−\(counts.removed.formatted())").foregroundStyle(SemanticColor.deleted)
        }
        .font(.scaled(.caption).monospacedDigit())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(counts.added) lines added, \(counts.removed) removed")
    }
}

/// One number at the top of the page.
struct SummaryTile: View {
    let value: String
    let label: String
    let systemImage: String
    var detail: LineCounts?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Label(label, systemImage: systemImage)
                .font(.scaled(.caption))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.scaled(.title).weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let detail {
                LineCountsLabel(counts: detail)
            }
        }
        .padding(Space.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Surface.sheetSectionFill, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).stroke(Surface.sheetSectionBorder, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

/// Commits per day or month; with an author chosen, their part is drawn over the total.
struct CommitsChart: View {
    let report: StatisticsReport
    let authorKey: String?

    var body: some View {
        let buckets = report.buckets(for: authorKey)
        Chart(buckets) { bucket in
            // yStart/yEnd so the author's bar is drawn over the total, not stacked on it.
            BarMark(x: .value("Period", bucket.label), yStart: .value("Commits", 0), yEnd: .value("Commits", bucket.total))
                .foregroundStyle(authorKey == nil ? Palette.accent : Surface.refFill)
                .cornerRadius(2)
            if authorKey != nil, bucket.authorCount > 0 {
                BarMark(x: .value("Period", bucket.label), yStart: .value("Commits", 0), yEnd: .value("Commits", bucket.authorCount))
                    .foregroundStyle(Palette.accent)
                    .cornerRadius(2)
            }
        }
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 8)) }
        .frame(height: Zoom.pt(180))
    }
}

/// Shade for a count in a heatmap: empty, then four steps of the accent.
@MainActor private func heatFill(_ count: Int, max: Int) -> Color {
    guard count > 0, max > 0 else { return Surface.countFill }
    let step = min(4, Int((Double(count) / Double(max) * 4).rounded(.up)))
    return Palette.accent.opacity([0.25, 0.45, 0.7, 1][step - 1])
}

/// The "Less … More" key under a heatmap.
private struct HeatLegend: View {
    let cell: CGFloat

    var body: some View {
        HStack(spacing: 2) {
            Text("Less").padding(.trailing, Space.xs)
            ForEach([0, 1, 2, 3, 4], id: \.self) { step in
                RoundedRectangle(cornerRadius: 2)
                    .fill(heatFill(step, max: 4))
                    .frame(width: cell, height: cell)
            }
            Text("More").padding(.leading, Space.xs)
        }
        .font(.scaled(.caption2))
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }
}

/// A year of commits as days in week columns, like a contribution calendar.
struct ActivityHeatmap: View {
    let counts: [Date: Int]
    private let calendar = Calendar.current

    private var weeks: [[Date]] {
        let start = StatisticsDetail.heatmapStart(now: Date(), calendar: calendar)
        let today = calendar.startOfDay(for: Date())
        return (0..<53).map { week in
            (0..<7).compactMap { day in
                guard let date = calendar.date(byAdding: .day, value: week * 7 + day, to: start), date <= today else { return nil }
                return date
            }
        }
    }

    private var summary: String {
        let total = counts.values.reduce(0, +)
        guard let busiest = counts.max(by: { $0.value < $1.value }) else { return "No commits in the last 12 months" }
        return "\(total) commits on \(counts.count) days in the last 12 months. Busiest day \(busiest.key.formatted(date: .long, time: .omitted)) with \(busiest.value)."
    }

    var body: some View {
        let peak = counts.values.max() ?? 0
        let weeks = weeks
        let cell = Zoom.pt(12)
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(alignment: .top, spacing: Space.sm) {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(" ")
                    ForEach(0..<7, id: \.self) { row in
                        Text(row % 2 == 1 ? weekdayName(of: weeks[0][row]) : " ")
                            // Ideal 0: the cells set the row height, not the text.
                            .frame(minHeight: 0, idealHeight: 0, maxHeight: .infinity)
                    }
                }
                .font(.scaled(.caption2))
                .foregroundStyle(.secondary)
                HStack(alignment: .top, spacing: 2) {
                    ForEach(weeks.indices, id: \.self) { index in
                        VStack(spacing: 2) {
                            Text(monthLabel(weeks, index).isEmpty ? " " : monthLabel(weeks, index))
                                .font(.scaled(.caption2))
                                .foregroundStyle(.secondary)
                                .fixedSize()
                                // Minimum 0: a month name wider than its week must not widen the column.
                                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                            ForEach(0..<7, id: \.self) { row in
                                if row < weeks[index].count {
                                    let day = weeks[index][row]
                                    let count = counts[day] ?? 0
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(heatFill(count, max: peak))
                                        .aspectRatio(1, contentMode: .fit)
                                        .help("\(count == 1 ? "1 commit" : "\(count) commits") on \(day.formatted(date: .abbreviated, time: .omitted))")
                                } else {
                                    Color.clear.aspectRatio(1, contentMode: .fit)
                                }
                            }
                        }
                        .frame(maxWidth: Zoom.pt(16))
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            HeatLegend(cell: cell)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Activity")
        .accessibilityValue(summary)
    }

    private func weekdayName(of date: Date) -> String {
        calendar.shortWeekdaySymbols[calendar.component(.weekday, from: date) - 1]
    }

    /// The month's short name above the first week that starts in it.
    private func monthLabel(_ weeks: [[Date]], _ index: Int) -> String {
        guard let first = weeks[index].first else { return "" }
        let month = calendar.component(.month, from: first)
        if index > 0, let previous = weeks[index - 1].first, calendar.component(.month, from: previous) == month { return "" }
        if index == 0, calendar.component(.day, from: first) > 7 { return "" }
        return calendar.shortMonthSymbols[month - 1]
    }
}

/// Commits by weekday and hour.
struct CommitTimesGrid: View {
    let counts: [[Int]]
    private let calendar = Calendar.current

    /// Weekday indexes (0 = Sunday) starting at the Mac's first day of the week.
    private var rows: [Int] {
        (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 }
    }

    private var summary: String {
        var best = (day: 0, hour: 0, count: 0)
        for day in 0..<7 { for hour in 0..<24 where counts[day][hour] > best.count { best = (day, hour, counts[day][hour]) } }
        guard best.count > 0 else { return "No commits" }
        return "Most commits on \(calendar.weekdaySymbols[best.day]) around \(best.hour):00, \(best.count) commits"
    }

    var body: some View {
        let peak = counts.flatMap { $0 }.max() ?? 0
        let cell = Zoom.pt(12)
        VStack(alignment: .leading, spacing: Space.sm) {
            Grid(horizontalSpacing: 2, verticalSpacing: 2) {
                ForEach(rows, id: \.self) { day in
                    GridRow {
                        Text(calendar.shortWeekdaySymbols[day])
                            .font(.scaled(.caption2))
                            .foregroundStyle(.secondary)
                            .gridColumnAlignment(.trailing)
                            .padding(.trailing, Space.xs)
                        ForEach(0..<24, id: \.self) { hour in
                            let count = counts[day][hour]
                            RoundedRectangle(cornerRadius: 2)
                                .fill(heatFill(count, max: peak))
                                .frame(minWidth: cell, maxWidth: .infinity, minHeight: cell, maxHeight: cell)
                                .help("\(count == 1 ? "1 commit" : "\(count) commits") on \(calendar.weekdaySymbols[day]) at \(hour):00–\(hour):59")
                        }
                    }
                }
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    ForEach(0..<24, id: \.self) { hour in
                        Text(hour % 6 == 0 ? "\(hour)" : "")
                            .font(.scaled(.caption2))
                            .foregroundStyle(.secondary)
                            .fixedSize()
                            .frame(minWidth: cell, maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            HeatLegend(cell: cell)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Commit Times")
        .accessibilityValue(summary)
    }
}

/// Authors by commits, with their share as a bar. Click one to see only their commits.
struct AuthorList: View {
    let authors: [AuthorStat]
    let total: Int
    @Binding var selection: String?
    @State private var showsAll = false

    private static let shortLength = 8

    var body: some View {
        if authors.isEmpty {
            Text("No commits in this period")
                .font(.scaled(.callout))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: Zoom.pt(120))
        } else {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(showsAll ? authors : Array(authors.prefix(Self.shortLength))) { author in
                    row(author)
                }
                if authors.count > Self.shortLength {
                    Button(showsAll ? "Show Fewer" : "Show All \(authors.count) Authors") { showsAll.toggle() }
                        .buttonStyle(.link)
                        .font(.scaled(.callout))
                        .padding(.top, Space.xs)
                }
            }
        }
    }

    private func row(_ author: AuthorStat) -> some View {
        let isSelected = selection == author.id
        let share = total == 0 ? 0 : Double(author.count) / Double(total)
        return Button {
            selection = isSelected ? nil : author.id
        } label: {
            HStack(spacing: Space.sm) {
                AuthorAvatarView(name: author.name, email: author.email, size: Zoom.pt(24), isSelected: isSelected)
                VStack(alignment: .leading, spacing: 2) {
                    Text(author.name)
                        .font(.scaled(.callout).weight(.medium))
                        .lineLimit(1)
                    GeometryReader { proxy in
                        Capsule()
                            .fill(isSelected ? Palette.onAccent.opacity(0.8) : Palette.accent.opacity(0.7))
                            .frame(width: max(Zoom.pt(4), proxy.size.width * share))
                    }
                    .frame(height: Zoom.pt(4))
                }
                Text("\(author.count)")
                    .font(.scaled(.callout).monospacedDigit().weight(.semibold))
                Text(share.formatted(.percent.precision(.fractionLength(0))))
                    .font(.scaled(.caption).monospacedDigit())
                    .foregroundStyle(isSelected ? Palette.onAccent : .secondary)
                    .frame(width: Zoom.pt(40), alignment: .trailing)
            }
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.xs)
            .foregroundStyle(isSelected ? Palette.onAccent : .primary)
            .background(isSelected ? Palette.accent : .clear, in: RoundedRectangle(cornerRadius: Radius.row, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(author.email.isEmpty ? author.name : "\(author.name) <\(author.email)>")
        .accessibilityLabel("\(author.name), \(author.count) commits, \(share.formatted(.percent.precision(.fractionLength(0))))")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint(isSelected ? "Shows all authors again" : "Shows only this author's commits")
    }
}

/// Top authors' share of commits as a ring; the rest are one "Others" slice.
struct AuthorShareChart: View {
    let authors: [AuthorStat]
    let total: Int
    @Binding var selection: String?

    private struct Slice: Identifiable {
        let id: String
        let name: String
        let count: Int
    }

    private var slices: [Slice] {
        let top = authors.prefix(5).map { Slice(id: $0.id, name: $0.name, count: $0.count) }
        let rest = authors.dropFirst(5).reduce(0) { $0 + $1.count }
        return rest > 0 ? top + [Slice(id: "", name: "Others", count: rest)] : top
    }

    var body: some View {
        let slices = slices
        HStack(spacing: Space.lg) {
            Chart(slices) { slice in
                SectorMark(angle: .value("Commits", slice.count), innerRadius: .ratio(0.6), angularInset: 1)
                    .foregroundStyle(by: .value("Author", slice.name))
                    .cornerRadius(2)
            }
            .chartForegroundStyleScale(domain: slices.map(\.name), range: slices.indices.map { AvatarPalette.tones[$0 % AvatarPalette.tones.count] })
            .chartLegend(.hidden)
            .frame(width: Zoom.pt(140), height: Zoom.pt(140))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.xs) {
                ForEach(Array(slices.enumerated()), id: \.element.id) { index, slice in
                    HStack(spacing: Space.sm) {
                        Circle()
                            .fill(AvatarPalette.tones[index % AvatarPalette.tones.count])
                            .frame(width: Zoom.pt(8), height: Zoom.pt(8))
                        Text(slice.name)
                            .font(.scaled(.callout))
                            .lineLimit(1)
                        Spacer(minLength: Space.sm)
                        Text((total == 0 ? 0 : Double(slice.count) / Double(total)).formatted(.percent.precision(.fractionLength(0))))
                            .font(.scaled(.caption).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One author's numbers: when they started and last committed, and their part of the period.
struct AuthorDetailView: View {
    let detail: StatisticsDetail.AuthorDetail
    let hasFiles: Bool

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: Space.lg, verticalSpacing: Space.sm) {
            row("First Commit", detail.firstCommit.formatted(date: .abbreviated, time: .omitted))
            row("Last Commit", detail.lastCommit.formatted(.relative(presentation: .named)))
            row("Commits", detail.commits.formatted())
            row("Active Days", detail.activeDays.formatted())
            GridRow {
                label("Share")
                HStack(spacing: Space.sm) {
                    ProgressView(value: detail.share)
                        .tint(Palette.accent)
                        .frame(width: Zoom.pt(120))
                        .accessibilityHidden(true)
                    Text(detail.share.formatted(.percent.precision(.fractionLength(0))))
                        .font(.scaled(.callout).monospacedDigit())
                }
            }
            GridRow {
                label("Lines Changed")
                if hasFiles {
                    LineCountsLabel(counts: LineCounts(added: detail.added, removed: detail.removed))
                } else {
                    Text("Counting…").font(.scaled(.callout)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        GridRow {
            label(title)
            Text(value)
                .font(.scaled(.callout).monospacedDigit())
        }
    }

    private func label(_ title: String) -> some View {
        Text(title)
            .font(.scaled(.callout))
            .foregroundStyle(.secondary)
    }
}

/// The files, folders or file types changed in the most commits.
struct HotspotList: View {
    let detail: StatisticsDetail
    let isLoading: Bool
    @State private var kind: Kind = .files

    enum Kind: String, CaseIterable, Identifiable {
        case files = "Files"
        case folders = "Folders"
        case types = "File Types"
        var id: String { rawValue }
    }

    private var rows: [StatisticsDetail.PathStat] {
        switch kind {
        case .files: detail.files
        case .folders: detail.folders
        case .types: detail.fileTypes
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            GlassSegmentedControl(options: Kind.allCases, selection: $kind) { $0.rawValue }
                .fixedSize()
            if isLoading {
                HStack(spacing: Space.sm) {
                    ProgressView().controlSize(Zoom.controlSize(.small))
                    Text("Counting changed files…")
                        .font(.scaled(.callout))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: Zoom.pt(120))
            } else if rows.isEmpty {
                Text("No changed files in this period")
                    .font(.scaled(.callout))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: Zoom.pt(120))
            } else {
                let peak = rows.map(\.commits).max() ?? 1
                VStack(alignment: .leading, spacing: Space.sm) {
                    ForEach(rows) { row in
                        HotspotRow(row: row, kind: kind, peak: peak)
                    }
                }
            }
        }
    }
}

private struct HotspotRow: View {
    let row: StatisticsDetail.PathStat
    let kind: HotspotList.Kind
    let peak: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: Space.sm) {
                Group {
                    if kind == .files {
                        FileTitleLabel(title: FileTitle(path: row.path))
                    } else {
                        Label(row.path, systemImage: kind == .folders ? "folder" : "doc")
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(row.path)
                    }
                }
                .font(.scaled(.callout))
                Spacer(minLength: Space.sm)
                LineCountsLabel(counts: LineCounts(added: row.added, removed: row.removed))
                Text(row.commits == 1 ? "1 commit" : "\(row.commits) commits")
                    .font(.scaled(.caption).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: Zoom.pt(64), alignment: .trailing)
            }
            GeometryReader { proxy in
                Capsule()
                    .fill(Palette.accent.opacity(0.6))
                    .frame(width: max(Zoom.pt(4), proxy.size.width * Double(row.commits) / Double(max(peak, 1))))
            }
            .frame(height: Zoom.pt(4))
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}
