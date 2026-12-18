import Charts
import GitCore
import SwiftUI

struct StatisticsSheet: View {
    @Bindable var model: RepoModel
    let onDismiss: () -> Void

    @State private var period: StatisticsPeriod = .year
    @State private var stats: RepositoryStatistics?
    @State private var selectedAuthorID: String?
    @State private var isLoading = true
    @State private var errorMessage: String?

    private var currentReport: StatisticsReport? {
        stats?.report(for: period)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            SheetHeader(
                title: "Repository Statistics",
                subtitle: model.url?.lastPathComponent,
                symbol: "chart.bar.fill"
            ) {
                GlassSegmentedControl(
                    options: StatisticsPeriod.allCases,
                    selection: $period
                ) { $0.title }
                .frame(width: Zoom.pt(240))
            }
            .gridProbe("statsHeader", area: "statisticsSheet")

            if isLoading {
                ProgressView("Loading statistics…")
                    .frame(maxWidth: .infinity, minHeight: Zoom.pt(340))
            } else if let errorMessage {
                ContentUnavailableView(
                    "Unable to Load Statistics",
                    systemImage: "exclamationmark.triangle",
                    description: Text(errorMessage)
                )
                .zoomedEmptyState()
                .frame(maxWidth: .infinity, minHeight: Zoom.pt(340))
            } else if let report = currentReport {
                HStack(spacing: Space.md) {
                    Label("\(report.total) commits", systemImage: "point.3.connected.trianglepath.dotted")
                        .font(.scaled(.callout).monospacedDigit())
                    Label("\(report.authors.count) \(report.authors.count == 1 ? "author" : "authors")", systemImage: "person.2")
                        .font(.scaled(.callout).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let selectedAuthorID,
                       let author = report.authors.first(where: { $0.id == selectedAuthorID })
                    {
                        HStack(spacing: Space.xs) {
                            Text(author.name)
                                .font(.scaled(.caption).weight(.medium))
                            Button {
                                self.selectedAuthorID = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.scaled(.caption2))
                            }
                            .buttonStyle(.plain)
                            .help("Show all authors")
                            .accessibilityLabel("Clear author filter")
                        }
                        .padding(.horizontal, Space.sm)
                        .padding(.vertical, 2)
                        .background(Surface.refFill, in: Capsule())
                        .foregroundStyle(Palette.accentText)
                    }
                }
                .gridProbe("statsSummary", area: "statisticsSheet")

                chartSection(report: report)
                    .gridProbe("statsChart", area: "statisticsSheet")

                authorsSection(report: report)
                    .gridProbe("statsAuthors", area: "statisticsSheet")
            }

            HStack {
                Spacer()
                Button("Done") { onDismiss() }
                    .zoomedButtonStyle(.glassProminent)
                    .buttonBorderShape(.capsule)
                    .keyboardShortcut(.cancelAction)
            }
            .gridProbe("statsFooter", area: "statisticsSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.wideSheetWidth)
        .noInitialFocus()
        .gridArea("statisticsSheet", inset: Space.margin)
        .task { await load() }
        .onChange(of: period) { _, _ in
            if let report = currentReport,
               let selectedAuthorID,
               !report.authors.contains(where: { $0.id == selectedAuthorID })
            {
                self.selectedAuthorID = nil
            }
        }
    }

    private func chartSection(report: StatisticsReport) -> some View {
        let buckets = report.buckets(for: selectedAuthorID)
        return Chart(buckets) { bucket in
            BarMark(
                x: .value("Period", bucket.label),
                y: .value("Commits", bucket.total)
            )
            .foregroundStyle(selectedAuthorID == nil ? Palette.accent : Surface.refFill)
            .cornerRadius(2)

            if selectedAuthorID != nil, bucket.authorCount > 0 {
                BarMark(
                    x: .value("Period", bucket.label),
                    y: .value("Author Commits", bucket.authorCount)
                )
                .foregroundStyle(Palette.accent)
                .cornerRadius(2)
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 7))
        }
        .frame(height: Zoom.pt(160))
        .padding(Space.md)
        .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous).stroke(Surface.hairline, lineWidth: 1))
    }

    private func authorsSection(report: StatisticsReport) -> some View {
        Group {
            if report.authors.isEmpty {
                ContentUnavailableView("No Commits in This Period", systemImage: "chart.bar")
                    .zoomedEmptyState()
                    .frame(maxWidth: .infinity, minHeight: Zoom.pt(160))
            } else {
                List(report.authors, selection: $selectedAuthorID) { author in Group {
                    HStack(spacing: Space.sm) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(author.name)
                                .fontWeight(.medium)
                                .lineLimit(1)
                            if !author.email.isEmpty {
                                Text(author.email)
                                    .font(.scaled(.caption))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        Spacer()
                        Text("\(author.count)")
                            .font(.scaled(.callout).monospacedDigit().weight(.semibold))
                            .padding(.horizontal, Space.sm)
                            .padding(.vertical, 2)
                            .background(Surface.countFill, in: Capsule())
                    }
                    .padding(.vertical, Space.xs)
                    .tag(author.id)
                }.zoomedListRows() }
                .listStyle(.inset)
                .frame(minHeight: Zoom.pt(160), maxHeight: Zoom.pt(220))
                .overlay(RoundedRectangle(cornerRadius: Radius.xs).stroke(Surface.hairline, lineWidth: 1))
            }
        }
    }

    private func load() async {
        guard let url = model.url else {
            isLoading = false
            return
        }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            stats = try await StatisticsCommand.load(in: url)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
