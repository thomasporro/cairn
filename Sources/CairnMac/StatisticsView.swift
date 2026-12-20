import Charts
import GitCore
import SwiftUI

/// Statistics page: who commits, when, and to what, for a period, a branch and optionally one author.
/// Authors and dates load first; the changed files follow in a second, slower `--numstat` pass.
struct StatisticsView: View {
    @Bindable var model: RepoModel

    @State private var commits: [StatCommit] = []
    @State private var reports: RepositoryStatistics?
    @State private var filesLoaded = false
    @State private var isLoading = true
    @State private var errorMessage: String?
    /// Bumped whenever `commits` changes, so `derived` knows when to recompute.
    @State private var generation = 0
    @State private var derived: Derived?

    /// What the page computes from `commits`: ~300 ms for 5,000 commits, so it runs off the main actor.
    private struct Derived: Sendable {
        let key: DeriveKey
        let detail: StatisticsDetail
        let daily: [Date: Int]
        let author: StatisticsDetail.AuthorDetail?
        /// Whether `detail` counted changed files, not only commits.
        let hasFiles: Bool
    }

    private var hasFiles: Bool { derived?.hasFiles ?? false }

    private struct DeriveKey: Hashable, Sendable {
        let generation: Int
        let period: StatisticsPeriod
        let authorKey: String?
    }

    private struct LoadKey: Hashable {
        let url: URL?
        let branch: String?
    }

    private var period: StatisticsPeriod { model.statisticsPeriod }
    private var authorKey: String? { model.statisticsAuthor }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
        .background(Surface.editor)
        .task(id: LoadKey(url: model.url, branch: model.statisticsBranch)) { await load() }
        .task(id: DeriveKey(generation: generation, period: period, authorKey: authorKey)) { await derive() }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: Space.sm) {
            Label("Statistics", systemImage: "chart.bar")
                .font(.scaled(.headline))
                .labelStyle(.titleAndIcon)
            if let author = selectedAuthor {
                authorChip(author)
            }
            Spacer()
            Picker("Branch", selection: $model.statisticsBranch) {
                Text("All Branches").tag(String?.none)
                Divider()
                ForEach(model.branches.filter(\.isLocal)) { branch in
                    Text(branch.name).tag(Optional(branch.ref))
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            .zoomedPopup()
            .help("Count commits on all branches and remotes, or on one branch")
            GlassSegmentedControl(options: StatisticsPeriod.allCases, selection: $model.statisticsPeriod) { $0.title }
                .fixedSize()
        }
        .paneHeader()
    }

    private func authorChip(_ author: AuthorStat) -> some View {
        HStack(spacing: Space.xs) {
            AuthorAvatarView(name: author.name, email: author.email)
            Text(author.name)
                .font(.scaled(.callout).weight(.medium))
                .lineLimit(1)
            Button {
                model.statisticsAuthor = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.scaled(.caption2).weight(.semibold))
            }
            .buttonStyle(.plain)
            .help("Show all authors")
            .accessibilityLabel("Show All Authors")
        }
        .padding(.leading, Space.xs)
        .padding(.trailing, Space.sm)
        .padding(.vertical, 2)
        .background(Surface.refFill, in: Capsule())
        .foregroundStyle(Palette.accentText)
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if isLoading && commits.isEmpty {
            ProgressView("Loading statistics…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let errorMessage {
            ContentUnavailableView("Unable to Load Statistics", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
                .zoomedEmptyState()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if commits.isEmpty {
            ContentUnavailableView("No Commits Yet", systemImage: "chart.bar", description: Text("Statistics appear after the first commit."))
                .zoomedEmptyState()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let report = reports?.report(for: period), let derived {
            // `derived` may lag the period or author by a frame while it recomputes.
            let detail = derived.detail
            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    summary(detail)
                        .fixedSize(horizontal: false, vertical: true)
                        .gridProbe("statsSummary", area: "statisticsPage")
                    StatCard(title: "Commits", subtitle: period.rangeTitle) {
                        CommitsChart(report: report, authorKey: authorKey)
                    }
                    .gridProbe("statsChart", area: "statisticsPage")
                    StatCard(title: "Activity", subtitle: "Last 12 months") {
                        ActivityHeatmap(counts: derived.daily)
                    }
                    .gridProbe("statsHeatmap", area: "statisticsPage")
                    HStack(alignment: .top, spacing: Space.lg) {
                        StatCard(title: "Authors", subtitle: authorsSubtitle(report)) {
                            AuthorList(authors: report.authors, total: report.total, selection: $model.statisticsAuthor)
                        }
                        authorCard(report: report, derived: derived)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .gridProbe("statsAuthors", area: "statisticsPage")
                    HStack(alignment: .top, spacing: Space.lg) {
                        StatCard(title: "Commit Times", subtitle: period.rangeTitle) {
                            CommitTimesGrid(counts: detail.commitTimes)
                        }
                        StatCard(title: "Hotspots", subtitle: "Most changed, \(period.rangeTitle.lowercased())") {
                            HotspotList(detail: detail, isLoading: !hasFiles)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .gridProbe("statsHotspots", area: "statisticsPage")
                }
                .padding(Space.margin)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .gridArea("statisticsPage", inset: Space.margin)
        }
    }

    private func summary(_ detail: StatisticsDetail) -> some View {
        HStack(spacing: Space.lg) {
            SummaryTile(value: detail.commits.formatted(), label: detail.commits == 1 ? "Commit" : "Commits", systemImage: "point.3.connected.trianglepath.dotted")
            SummaryTile(value: detail.authors.formatted(), label: detail.authors == 1 ? "Author" : "Authors", systemImage: "person.2")
            SummaryTile(value: detail.activeDays.formatted(), label: detail.activeDays == 1 ? "Active Day" : "Active Days", systemImage: "calendar")
            SummaryTile(
                value: hasFiles ? (detail.added + detail.removed).formatted() : "…",
                label: "Lines Changed",
                systemImage: "plus.forwardslash.minus",
                detail: hasFiles ? LineCounts(added: detail.added, removed: detail.removed) : nil
            )
        }
    }

    @ViewBuilder
    private func authorCard(report: StatisticsReport, derived: Derived) -> some View {
        if let key = authorKey, derived.key.authorKey == key, let author = report.authors.first(where: { $0.id == key }),
           let info = derived.author
        {
            StatCard(title: author.name, subtitle: author.email) {
                AuthorDetailView(detail: info, hasFiles: hasFiles)
            }
        } else {
            StatCard(title: "Share of Commits", subtitle: "Click an author to see their own numbers") {
                AuthorShareChart(authors: report.authors, total: report.total, selection: $model.statisticsAuthor)
            }
        }
    }

    private var selectedAuthor: AuthorStat? {
        guard let authorKey else { return nil }
        return reports?.all.authors.first { $0.id == authorKey }
    }

    private func authorsSubtitle(_ report: StatisticsReport) -> String {
        report.authors.count == 1 ? "1 author" : "\(report.authors.count) authors"
    }

    // MARK: Loading

    private func load() async {
        guard let url = model.url else { return }
        let branch = model.statisticsBranch
        isLoading = true
        errorMessage = nil
        filesLoaded = false
        defer { isLoading = false }
        do {
            let quick = try await StatisticsLog.load(in: url, branchRef: branch, withFiles: false)
            guard !Task.isCancelled else { return }
            commits = quick
            generation += 1
            reports = StatisticsCommand.build(quick)
            let full = try await StatisticsLog.load(in: url, branchRef: branch, withFiles: true)
            guard !Task.isCancelled else { return }
            commits = full
            generation += 1
            filesLoaded = true
        } catch is CancellationError {
            return
        } catch {
            if commits.isEmpty { errorMessage = error.localizedDescription }
        }
    }

    private func derive() async {
        let key = DeriveKey(generation: generation, period: period, authorKey: authorKey)
        let commits = commits
        let hasFiles = filesLoaded
        let result = await Task.detached(priority: .userInitiated) {
            Derived(
                key: key,
                detail: StatisticsDetail(commits: commits, period: key.period, authorKey: key.authorKey),
                daily: StatisticsDetail.dailyCounts(commits, authorKey: key.authorKey),
                author: key.authorKey.flatMap { StatisticsDetail.author($0, in: commits, period: key.period) },
                hasFiles: hasFiles
            )
        }.value
        guard !Task.isCancelled else { return }
        derived = result
    }
}

extension StatisticsPeriod {
    /// Words for the range a period covers, under a card title.
    var rangeTitle: String {
        switch self {
        case .week: "Last 7 days"
        case .month: "Last 30 days"
        case .year: "Last 12 months"
        case .all: "All time"
        }
    }
}
