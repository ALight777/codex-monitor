import AppKit
import SwiftUI

private enum DetailPage: String, CaseIterable, Identifiable {
    case codex
    case codexRadar
    case remoteCodex
    case newAPI
    case subAPI

    var id: String { rawValue }

    var title: String {
        switch self {
        case .codex:
            "Codex"
        case .codexRadar:
            "Radar"
        case .remoteCodex:
            "远程账号"
        case .newAPI:
            "NewAPI"
        case .subAPI:
            "Sub2API"
        }
    }
}

private struct CollapsedMetric: Identifiable {
    let id: String
    let label: String
    let value: String
    let color: Color
}

struct NotchIslandView: View {
    @ObservedObject var viewModel: UsageViewModel
    @ObservedObject var remoteViewModel: RemoteMonitorViewModel
    @ObservedObject var newAPIViewModel: BalanceMonitorViewModel
    @ObservedObject var subAPIViewModel: BalanceMonitorViewModel
    @ObservedObject var overlayState: OverlayState
    @ObservedObject var settings: CodexNotchSettings
    let onSettings: () -> Void
    @State private var pulse = false

    private var snapshot: UsageSnapshot {
        viewModel.snapshot
    }

    private var islandLayout: IslandLayout {
        ScreenNotchGeometry.layout(
            for: NSScreen.main ?? NSScreen.screens.first,
            adjustment: CGFloat(settings.notchWidthAdjustment),
            displaySize: NotchPresentationGeometry.displaySize(
                configured: settings.notchDisplaySize,
                phase: overlayState.detailPresentationPhase
            )
        )
    }

    var body: some View {
        ZStack(alignment: .top) {
            islandBackground
            collapsedContent
        }
        .frame(
            width: islandLayout.width,
            height: islandLayout.collapsedHeight,
            alignment: .top
        )
        .contentShape(Rectangle())
        .onTapGesture {
            overlayState.isExpanded.toggle()
        }
        .contextMenu {
            Button("设置") {
                onSettings()
            }
            Button("刷新") {
                viewModel.refreshAll()
            }
            Divider()
            Button("退出 codex监测") {
                NSApp.terminate(nil)
            }
        }
        .onAppear {
            pulse = true
        }
        .animation(topShellAnimation, value: islandLayout)
    }

    private var topShellAnimation: Animation? {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            return nil
        }
        return overlayState.detailPresentationPhase == .hidden
            ? .easeIn(duration: DetailAnimationTiming.shoulderCollapseDuration)
            : .easeOut(duration: DetailAnimationTiming.shoulderExpandDuration)
    }

    private var islandBackground: some View {
        BottomRoundedRectangle(radius: 21)
            .fill(Color.black.opacity(0.985))
            .frame(
                width: islandLayout.width,
                height: islandLayout.collapsedHeight,
                alignment: .top
            )
            .overlay(alignment: .top) {
                centerNotchMask
            }
    }

    private var centerNotchMask: some View {
        BottomRoundedRectangle(radius: 20)
            .fill(Color.black)
            .frame(width: islandLayout.notchWidth, height: islandLayout.collapsedHeight)
            .offset(x: 0, y: 0)
    }

    private var collapsedContent: some View {
        HStack(spacing: 0) {
            Group {
                if settings.notchDisplaySize == .narrow {
                    narrowStatusBlock
                } else {
                    statusBlock
                }
            }
            .frame(width: islandLayout.shoulderWidth, height: islandLayout.collapsedHeight - 4)

            Color.clear
                .frame(width: islandLayout.notchWidth, height: islandLayout.collapsedHeight)

            Group {
                if settings.notchDisplaySize == .narrow {
                    narrowRateLimitBlock
                } else {
                    rateLimitBlock
                }
            }
            .frame(width: islandLayout.shoulderWidth, height: islandLayout.collapsedHeight - 4)
        }
        .frame(width: islandLayout.width, height: islandLayout.collapsedHeight, alignment: .top)
    }

    private var statusBlock: some View {
        HStack(spacing: 5) {
            if effectiveDisplaySource == .codex {
                StatusDot(isRunning: snapshot.isRunning, pulse: pulse, enablePulse: settings.enablePulse)
            } else {
                SeverityDot(severity: collapsedSeverity, pulse: pulse, enablePulse: settings.enablePulse)
            }
            Text(collapsedTitle)
                .font(.system(size: 10.2, weight: .bold))
                .foregroundStyle(collapsedTitleColor)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.trailing, 4)
    }

    private var narrowStatusBlock: some View {
        Group {
            if effectiveDisplaySource == .codex {
                StatusDot(isRunning: snapshot.isRunning, pulse: pulse, enablePulse: settings.enablePulse)
            } else {
                SeverityDot(severity: collapsedSeverity, pulse: pulse, enablePulse: settings.enablePulse)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var rateLimitBlock: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(collapsedMetrics) { metric in
                CollapsedMetricRow(metric: metric)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 4)
        .help(effectiveDisplaySource == .codex ? snapshot.rateLimitStatus.detail : "")
    }

    private var narrowRateLimitBlock: some View {
        VStack(alignment: .center, spacing: 1) {
            ForEach(collapsedMetrics.prefix(2)) { metric in
                Text(metric.value)
                    .foregroundStyle(metric.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.58)
            }
        }
        .font(.system(size: 9.0, weight: .bold, design: .rounded))
        .monospacedDigit()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(narrowRateLimitAccessibilityLabel)
    }

    private var narrowRateLimitAccessibilityLabel: String {
        let values = collapsedMetrics.prefix(2)
            .map { "\($0.label) 剩余 \($0.value)" }
            .joined(separator: "，")
        return effectiveDisplaySource == .codex
            ? values + "，" + snapshot.rateLimitStatus.detail : values
    }

    private var effectiveDisplaySource: NotchDisplaySource {
        let selected = settings.notchDisplaySource
        if selected == .automatic {
            let externalSources: [(NotchDisplaySource, RemoteAlertSeverity)] = [
                settings.remoteMonitorEnabled ? (.remoteCodex, remoteViewModel.snapshot.panelSeverity) : nil,
                settings.newAPIMonitorEnabled ? (.newAPI, newAPIViewModel.snapshot.panelSeverity) : nil,
                settings.subAPIMonitorEnabled ? (.subAPI, subAPIViewModel.snapshot.panelSeverity) : nil
            ].compactMap { $0 }
            if let alert = externalSources
                .filter({ $0.1 != .none })
                .sorted(by: { $0.1 > $1.1 })
                .first {
                return alert.0
            }
            return .codex
        }
        return isDisplaySourceEnabled(selected) ? selected : .codex
    }

    private func isDisplaySourceEnabled(_ source: NotchDisplaySource) -> Bool {
        switch source {
        case .automatic, .codex:
            true
        case .remoteCodex:
            settings.remoteMonitorEnabled
        case .newAPI:
            settings.newAPIMonitorEnabled
        case .subAPI:
            settings.subAPIMonitorEnabled
        }
    }

    private var collapsedTitle: String {
        switch effectiveDisplaySource {
        case .automatic, .codex:
            "Codex"
        case .remoteCodex:
            "远程"
        case .newAPI:
            "NewAPI"
        case .subAPI:
            "Sub2API"
        }
    }

    private var collapsedTitleColor: Color {
        if effectiveDisplaySource == .codex {
            return snapshot.isRunning ? .white.opacity(0.94) : .white.opacity(0.74)
        }
        switch collapsedSeverity {
        case .none:
            return .white.opacity(0.80)
        case .warning:
            return Color(red: 1.0, green: 0.75, blue: 0.42)
        case .error:
            return Color(red: 1.0, green: 0.48, blue: 0.50)
        }
    }

    private var collapsedSeverity: RemoteAlertSeverity {
        switch effectiveDisplaySource {
        case .automatic, .codex:
            .none
        case .remoteCodex:
            remoteViewModel.snapshot.panelSeverity
        case .newAPI:
            newAPIViewModel.snapshot.panelSeverity
        case .subAPI:
            subAPIViewModel.snapshot.panelSeverity
        }
    }

    private var collapsedMetrics: [CollapsedMetric] {
        switch effectiveDisplaySource {
        case .automatic, .codex:
            return snapshot.displayRateLimitWindows.map { window in
                CollapsedMetric(
                    id: window.id,
                    label: window.shortLabel,
                    value: Formatters.percent(window.remainingPercent)
                        + (snapshot.rateLimitStatus.needsAttention && window.remainingPercent != nil ? "*" : ""),
                    color: snapshot.rateLimitStatus.needsAttention ? .orange : quotaColor(for: window.shortLabel)
                )
            }
        case .remoteCodex:
            let remote = remoteViewModel.snapshot
            return [
                CollapsedMetric(id: "ok", label: "正", value: "\(remote.healthyCount)", color: Color(red: 0.61, green: 0.95, blue: 0.68)),
                CollapsedMetric(id: "bad", label: "异", value: "\(remote.quotaCount + remote.abnormalCount)", color: collapsedSeverity == .error ? Color(red: 1.0, green: 0.28, blue: 0.30) : Color(red: 1.0, green: 0.55, blue: 0.25))
            ]
        case .newAPI:
            return balanceCollapsedMetrics(newAPIViewModel.snapshot)
        case .subAPI:
            return balanceCollapsedMetrics(subAPIViewModel.snapshot)
        }
    }

    private func balanceCollapsedMetrics(_ snapshot: BalanceMonitorSnapshot) -> [CollapsedMetric] {
        [
            CollapsedMetric(id: "\(snapshot.source.rawValue)-accounts", label: "账", value: "\(snapshot.accounts.count)", color: Color(red: 0.61, green: 0.95, blue: 0.68)),
            CollapsedMetric(id: "\(snapshot.source.rawValue)-amount", label: "余", value: snapshot.totalAmountText, color: Color(red: 0.50, green: 0.78, blue: 1.00))
        ]
    }

    private func quotaColor(for label: String) -> Color {
        label == "5h"
            ? Color(red: 0.61, green: 0.95, blue: 0.68)
            : Color(red: 0.50, green: 0.78, blue: 1.00)
    }
}

private struct CollapsedMetricRow: View {
    let metric: CollapsedMetric

    var body: some View {
        HStack(spacing: 0) {
            Text(metric.label)
                .frame(width: 16, alignment: .leading)
                .foregroundStyle(.white.opacity(0.60))

            Color.clear
                .frame(width: 3)

            Text(metric.value)
                .frame(width: 35, alignment: .trailing)
                .foregroundStyle(metric.color)
                .lineLimit(1)
                .minimumScaleFactor(0.66)
        }
        .font(.system(size: 9.0, weight: .bold, design: .rounded))
        .monospacedDigit()
        .frame(width: 54, alignment: .leading)
    }
}

struct DetailPanelView: View {
    @ObservedObject var viewModel: UsageViewModel
    @ObservedObject var remoteViewModel: RemoteMonitorViewModel
    @ObservedObject var newAPIViewModel: BalanceMonitorViewModel
    @ObservedObject var subAPIViewModel: BalanceMonitorViewModel
    @ObservedObject var codexRadarViewModel: CodexRadarViewModel
    @ObservedObject var overlayState: OverlayState
    @ObservedObject var settings: CodexNotchSettings
    let onSettings: () -> Void
    let onLocalRefresh: () -> Void
    let onRemoteRefresh: () -> Void
    let onNewAPIRefresh: () -> Void
    let onSubAPIRefresh: () -> Void
    let onCodexRadarRefresh: () -> Void
    @State private var detailPage: DetailPage = .codex
    @State private var showsRemoteUsageInfo = false

    private var snapshot: UsageSnapshot {
        viewModel.snapshot
    }

    private var islandLayout: IslandLayout {
        ScreenNotchGeometry.layout(
            for: NSScreen.main ?? NSScreen.screens.first,
            adjustment: CGFloat(settings.notchWidthAdjustment),
            displaySize: .standard
        )
    }

    private var currentScreen: NSScreen? {
        NSScreen.main ?? NSScreen.screens.first
    }

    private var detailTopPadding: CGFloat {
        IslandMetrics.detailContentTopPadding(
            safeAreaTop: ScreenNotchGeometry.topSafeInset(for: currentScreen),
            collapsedHeight: islandLayout.collapsedHeight
        )
    }

    var body: some View {
        ZStack(alignment: .top) {
            BottomRoundedRectangle(radius: 24)
                .fill(Color.black.opacity(0.985))

            ZStack(alignment: .top) {
                VStack(spacing: 10) {
                    header
                    pageSwitcher

                    Group {
                        switch selectedPage {
                        case .codex:
                            localContent
                        case .codexRadar:
                            codexRadarContent
                        case .remoteCodex:
                            remoteContent
                        case .newAPI:
                            balanceContent(newAPIViewModel)
                        case .subAPI:
                            balanceContent(subAPIViewModel)
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                }
                .padding(.horizontal, 14)
                .padding(.top, detailTopPadding)
                .padding(.bottom, IslandMetrics.detailBottomPadding)
                .frame(maxHeight: .infinity, alignment: .top)

                quotaResetStrip
            }
            .opacity(showsDetailContent ? 1 : 0)
            .offset(y: showsDetailContent ? 0 : -6)
            .animation(detailContentAnimation, value: overlayState.detailPresentationPhase)
            .allowsHitTesting(showsDetailContent)
        }
        .frame(width: islandLayout.width, height: detailHeight)
        .clipShape(BottomRoundedRectangle(radius: 24))
    }

    private var showsDetailContent: Bool {
        overlayState.detailPresentationPhase.showsContent
    }

    private var detailContentAnimation: Animation? {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            return nil
        }
        return overlayState.detailPresentationPhase == .hiding
            ? .easeIn(duration: DetailAnimationTiming.hideContentDuration)
            : .easeOut(duration: DetailAnimationTiming.contentDuration)
    }

    private var displayedTasks: [CodexTask] {
        snapshot.tasks
    }

    private var detailHeight: CGFloat {
        guard settings.remoteMonitorEnabled else {
            let balanceRows = [
                settings.newAPIMonitorEnabled ? newAPIViewModel.snapshot.accounts.count : nil,
                settings.subAPIMonitorEnabled ? subAPIViewModel.snapshot.accounts.count : nil
            ].compactMap { $0 }
            return IslandMetrics.combinedDetailHeight(
                accountRows: balanceRows.isEmpty ? nil : max(1, balanceRows.max() ?? 1),
                showsPeriodUsage: settings.showPeriodUsage,
                topPadding: detailTopPadding
            )
        }
        let rows = [
            remoteViewModel.snapshot.accounts.count,
            settings.newAPIMonitorEnabled ? newAPIViewModel.snapshot.accounts.count : nil,
            settings.subAPIMonitorEnabled ? subAPIViewModel.snapshot.accounts.count : nil
        ].compactMap { $0 }
        return IslandMetrics.combinedDetailHeight(
            accountRows: max(1, rows.max() ?? 1),
            showsPeriodUsage: settings.showPeriodUsage,
            usesTallRemoteRows: remoteViewModel.snapshot.accounts.contains { $0.displayQuotaWindows.count > 2 },
            topPadding: detailTopPadding
        )
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 6) {
            Text(headerTitle)
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(.white.opacity(0.82))
                .lineLimit(1)
                .frame(height: IslandMetrics.detailHeaderHeight, alignment: .center)

            Spacer()

            Text(headerStatus)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(headerStatusColor)
                .lineLimit(1)
                .frame(height: IslandMetrics.detailHeaderHeight, alignment: .center)

            Button(action: refreshCurrentPage) {
                RefreshIcon(isRefreshing: isCurrentPageRefreshing)
            }
            .buttonStyle(IconButtonStyle())
            .disabled(isCurrentPageRefreshing)
            .help(refreshHelp)

            Button(action: onSettings) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 10, weight: .bold))
            }
            .buttonStyle(IconButtonStyle())
            .help("设置")
        }
        .frame(height: IslandMetrics.detailHeaderHeight, alignment: .center)
    }

    private var headerTitle: String {
        switch selectedPage {
        case .codex:
            snapshot.isRunning ? "正在运行" : "最近活动"
        case .codexRadar:
            "CodexRadar"
        case .remoteCodex:
            "远程账号"
        case .newAPI:
            "NewAPI 余额"
        case .subAPI:
            "Sub2API 余额"
        }
    }

    private var headerStatus: String {
        switch selectedPage {
        case .codex:
            return snapshot.isRunning ? "\(snapshot.tasks.filter { $0.status == .running }.count) 个任务" : "空闲"
        case .codexRadar:
            return codexRadarHeaderStatus
        case .remoteCodex:
            return remoteHeaderStatus
        case .newAPI:
            return balanceHeaderStatus(newAPIViewModel.snapshot)
        case .subAPI:
            return balanceHeaderStatus(subAPIViewModel.snapshot)
        }
    }

    private var headerStatusColor: Color {
        switch selectedPage {
        case .codex:
            snapshot.isRunning ? Color(red: 0.61, green: 0.95, blue: 0.68) : .white.opacity(0.48)
        case .codexRadar:
            codexRadarHeaderColor
        case .remoteCodex:
            remoteStatusColor
        case .newAPI:
            balanceStatusColor(newAPIViewModel.snapshot)
        case .subAPI:
            balanceStatusColor(subAPIViewModel.snapshot)
        }
    }

    private var remoteHeaderStatus: String {
        switch remoteViewModel.snapshot.panelState {
        case .disabled:
            "未启用"
        case .notConfigured:
            "待配置"
        case .loading:
            "读取中"
        case .healthy:
            "正常"
        case .warning:
            "提醒"
        case .error:
            "异常"
        }
    }

    private var codexRadarHeaderStatus: String {
        switch codexRadarViewModel.snapshot.state {
        case .disabled: "未启用"
        case .loading: "读取中"
        case .ready: "已更新"
        case .stale: "缓存"
        case .error: "异常"
        }
    }

    private var codexRadarHeaderColor: Color {
        switch codexRadarViewModel.snapshot.state {
        case .ready: Color(red: 0.61, green: 0.95, blue: 0.68)
        case .stale: Color(red: 1.0, green: 0.55, blue: 0.25)
        case .error: Color(red: 1.0, green: 0.28, blue: 0.30)
        case .disabled, .loading: .white.opacity(0.48)
        }
    }

    private var remoteStatusColor: Color {
        switch remoteViewModel.snapshot.panelSeverity {
        case .none:
            return Color(red: 0.61, green: 0.95, blue: 0.68)
        case .warning:
            return Color(red: 1.0, green: 0.55, blue: 0.25)
        case .error:
            return Color(red: 1.0, green: 0.28, blue: 0.30)
        }
    }

    private var isCurrentPageRefreshing: Bool {
        switch selectedPage {
        case .codex:
            viewModel.isRefreshing
        case .codexRadar:
            codexRadarViewModel.isRefreshing
        case .remoteCodex:
            remoteViewModel.isRefreshing
        case .newAPI:
            newAPIViewModel.isRefreshing
        case .subAPI:
            subAPIViewModel.isRefreshing
        }
    }

    private var refreshHelp: String {
        switch selectedPage {
        case .codex:
            "刷新 Codex"
        case .codexRadar:
            "刷新 CodexRadar"
        case .remoteCodex:
            "刷新远程账号"
        case .newAPI:
            "刷新 NewAPI"
        case .subAPI:
            "刷新 Sub2API"
        }
    }

    private var pageSwitcher: some View {
        HStack(spacing: 6) {
            ForEach(availablePages) { page in
                Button {
                    detailPage = page
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(selectedPage == page ? Color.white.opacity(0.12) : Color.white.opacity(0.035))

                        Text(page.title)
                            .font(.system(size: 10, weight: .bold))
                    }
                    .frame(maxWidth: .infinity, minHeight: IslandMetrics.detailPageSwitcherHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .foregroundStyle(selectedPage == page ? .white.opacity(0.92) : .white.opacity(0.48))
            }
        }
        .frame(height: IslandMetrics.detailPageSwitcherHeight)
    }

    private var availablePages: [DetailPage] {
        var pages: [DetailPage] = [.codex]
        if settings.codexRadarEnabled {
            pages.append(.codexRadar)
        }
        if settings.remoteMonitorEnabled {
            pages.append(.remoteCodex)
        }
        if settings.newAPIMonitorEnabled {
            pages.append(.newAPI)
        }
        if settings.subAPIMonitorEnabled {
            pages.append(.subAPI)
        }
        return pages
    }

    private var selectedPage: DetailPage {
        availablePages.contains(detailPage) ? detailPage : .codex
    }

    @ViewBuilder
    private var quotaResetStrip: some View {
        if selectedPage == .codex {
            HStack(spacing: 12) {
                ForEach(snapshot.displayRateLimitWindows) { window in
                    quotaResetItem(
                        label: window.shortLabel,
                        date: window.resetsAt,
                        color: quotaColor(for: window.shortLabel)
                    )
                }
            }
            .padding(
                .top,
                IslandMetrics.quotaResetTopPadding(
                    safeAreaTop: ScreenNotchGeometry.topSafeInset(for: currentScreen),
                    collapsedHeight: islandLayout.collapsedHeight
                )
            )
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, alignment: .center)
            .help(snapshot.rateLimitStatus.detail)
        }
    }

    private func quotaResetItem(label: String, date: Date?, color: Color) -> some View {
        HStack(spacing: 3) {
            Text(label)
                .foregroundStyle(.white.opacity(0.46))
            Text("刷新")
                .foregroundStyle(.white.opacity(0.38))
            Text(Formatters.quotaResetTime(date))
                .foregroundStyle(color.opacity(0.82))
                .monospacedDigit()

            if ResetCreditsPlacement.showsInLocalQuotaRow(label: label) {
                ResetCreditsIndicator(
                    resetCredits: snapshot.resetCredits,
                    fontSize: 8.2,
                    foregroundColor: .white.opacity(0.54)
                )
            }
        }
        .font(.system(size: 8.8, weight: .bold, design: .rounded))
        .lineLimit(1)
        .minimumScaleFactor(0.68)
    }

    private func quotaColor(for label: String) -> Color {
        label == "5h"
            ? Color(red: 0.61, green: 0.95, blue: 0.68)
            : Color(red: 0.50, green: 0.78, blue: 1.00)
    }

    private func refreshCurrentPage() {
        switch selectedPage {
        case .codex:
            onLocalRefresh()
        case .codexRadar:
            onCodexRadarRefresh()
        case .remoteCodex:
            onRemoteRefresh()
        case .newAPI:
            onNewAPIRefresh()
        case .subAPI:
            onSubAPIRefresh()
        }
    }

    private var localContent: some View {
        VStack(spacing: 10) {
            if let summary = snapshot.rateLimitStatus.summary {
                VStack(alignment: .leading, spacing: 3) {
                    Label(summary, systemImage: snapshot.rateLimitStatus.needsAttention ? "exclamationmark.circle" : "clock")
                        .font(.system(size: 10, weight: .semibold))
                    if let date = snapshot.rateLimitStatus.lastSuccessfulAt {
                        Text("\(snapshot.rateLimitStatus.source == .local ? "记录时间" : "上次成功读取")：\(date.formatted(date: .numeric, time: .standard))")
                            .font(.system(size: 9))
                    }
                }
                .foregroundStyle(snapshot.rateLimitStatus.needsAttention ? Color.orange : Color.white.opacity(0.6))
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(snapshot.rateLimitStatus.detail)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(snapshot.rateLimitStatus.detail)
            }
            TimelineView(.periodic(from: .now, by: 60)) { context in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 7) {
                        ForEach(displayedTasks) { task in
                            TaskRow(task: task, now: context.date)
                        }

                        if displayedTasks.isEmpty {
                            emptyState
                        }
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }

            if settings.showPeriodUsage {
                periodUsage
            }
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    private var codexRadarContent: some View {
        let radar = codexRadarViewModel.snapshot
        return ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    RadarSummaryCell(
                        label: "评测基准",
                        value: "降智雷达"
                    )
                    RadarSummaryCell(
                        label: "官网数据",
                        value: radar.displayUpdatedAt.map { "\(Formatters.relativeAge($0))前" } ?? "--"
                    )
                    RadarSummaryCell(label: "来源", value: radar.dataSource.label)
                }

                HStack(spacing: 6) {
                    ForEach(codexRadarViewModel.availableTasks, id: \.self) { task in
                        let selected = codexRadarViewModel.selectedTask == task
                        Button { codexRadarViewModel.selectTask(task) } label: {
                            Text(task.title)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(selected ? Color.white : Color.white.opacity(0.55))
                                .frame(maxWidth: .infinity)
                                .frame(height: 28)
                                .background(Color.white.opacity(selected ? 0.12 : 0.035), in: RoundedRectangle(cornerRadius: 7))
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(selected ? "已选中" : "未选中")
                    }
                }

                if let fetchedAt = radar.fetchedAt {
                    Text("最近检查：\(fetchedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if !radar.models.isEmpty {
                    Text("\(codexRadarViewModel.selectedTask.explanation(for: radar.dataSource)) \(radar.models.count)档 · 费用为API等价估算，耗时不含排队和评分。")
                        .font(.system(size: 9))
                        .foregroundStyle(.white.opacity(0.45))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                codexRadarNewsContent

                if let message = radar.message {
                    inlineWarningMessage(message)
                }

                if radar.models.isEmpty {
                    HStack {
                        Text(radar.state == .loading ? "正在读取模型数据" : "暂无模型评分数据")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.45))
                        Spacer()
                    }
                    .padding(10)
                } else {
                    LazyVGrid(
                        columns: [GridItem(.flexible(), spacing: 7), GridItem(.flexible(), spacing: 7)],
                        spacing: 7
                    ) {
                        ForEach(radar.models) { model in
                            RadarModelCard(model: model, usesAverages: radar.dataSource.usesAverages)
                        }
                    }
                }

                if !radar.quotaRows.isEmpty {
                    VStack(spacing: 0) {
                        HStack {
                            Text("套餐").frame(maxWidth: .infinity, alignment: .leading)
                            Text("5h").frame(width: 72, alignment: .trailing)
                            Text("7d").frame(width: 72, alignment: .trailing)
                        }
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.42))
                        .padding(.horizontal, 10)
                        .frame(height: 24)

                        ForEach(radar.quotaRows) { row in
                            HStack {
                                Text(row.tier).frame(maxWidth: .infinity, alignment: .leading)
                                Text(radarQuotaText(row.fiveHour)).frame(width: 72, alignment: .trailing)
                                Text(radarQuotaText(row.sevenDay)).frame(width: 72, alignment: .trailing)
                            }
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.72))
                            .padding(.horizontal, 10)
                            .frame(height: 27)
                        }
                    }
                    .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                HStack {
                    Text("\(radar.attributionText) · \(radar.dataSource.label)")
                        .font(.system(size: 8.8, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.36))
                    Spacer()
                    Button {
                        NSWorkspace.shared.open(radar.siteURL)
                    } label: {
                        Image(systemName: "arrow.up.forward.app.fill")
                    }
                    .buttonStyle(IconButtonStyle())
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func radarQuotaText(_ value: Double?) -> String {
        value.map { String(format: "$%.2f", $0) } ?? "--"
    }

    @ViewBuilder
    private var codexRadarNewsContent: some View {
        if let item = codexRadarViewModel.news?.items.first {
            Button {
                NSWorkspace.shared.open(item.url)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("官网公告 · CodexRadar")
                        Spacer()
                        Text(codexRadarViewModel.newsMessage == nil ? "查看原文 ↗" : "缓存 · 查看原文 ↗")
                    }
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
                    Text(item.title)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.86))
                        .fixedSize(horizontal: false, vertical: true)
                    if let summary = item.summary {
                        Text(summary)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.6))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                .help([item.title, item.summary].compactMap { $0 }.joined(separator: "\n"))
            }
            .buttonStyle(.plain)
        } else {
            Text(codexRadarViewModel.newsMessage ?? (codexRadarViewModel.isRefreshing ? "正在读取最新新闻" : "暂无最新新闻"))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.45))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
        }
    }

    private var remoteContent: some View {
        VStack(spacing: 8) {
            remoteSummary

            Group {
                if remoteViewModel.snapshot.accounts.isEmpty {
                    remoteMessage
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 7) {
                            if let message = remoteViewModel.snapshot.message {
                                inlineWarningMessage(message)
                            }
                            ForEach(remoteViewModel.snapshot.accounts) { account in
                                RemoteAccountRow(account: account)
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)

            remoteUsageSummary
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    private func balanceContent(_ balanceViewModel: BalanceMonitorViewModel) -> some View {
        VStack(spacing: 8) {
            balanceSummary(balanceViewModel.snapshot)

            Group {
                if balanceViewModel.snapshot.accounts.isEmpty {
                    balanceMessage(balanceViewModel.snapshot)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 7) {
                            if let message = balanceViewModel.snapshot.message {
                                inlineWarningMessage(message)
                            }
                            ForEach(balanceViewModel.snapshot.accounts) { account in
                                BalanceAccountRow(account: account)
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)

            balanceTotals(balanceViewModel.snapshot)
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    private var remoteSummary: some View {
        HStack(spacing: 8) {
            RemoteSummaryCell(label: "正常", value: "\(remoteViewModel.snapshot.healthyCount)")
            RemoteSummaryCell(label: "额度受限", value: "\(remoteViewModel.snapshot.quotaCount)")
            RemoteSummaryCell(label: "异常", value: "\(remoteViewModel.snapshot.abnormalCount)")
        }
    }

    private var remoteMessage: some View {
        HStack {
            Text(remoteViewModel.snapshot.message ?? "暂无远程账号")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.58))
                .lineLimit(2)
            Spacer()
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 50)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private var remoteUsageSummary: some View {
        HStack(spacing: 8) {
            PeriodUsageCell(label: "24小时", value: remoteUsageValue(remoteViewModel.snapshot.usage24h))
            PeriodUsageCell(label: "7天", value: remoteUsageValue(remoteViewModel.snapshot.usage7d))
            ZStack(alignment: .topTrailing) {
                PeriodUsageCell(label: "30天", value: remoteUsageValue(remoteViewModel.snapshot.usage30d))
                Button {
                    showsRemoteUsageInfo.toggle()
                } label: {
                    Image(systemName: "info.circle")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.56))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("查看用量统计范围")
                .popover(isPresented: $showsRemoteUsageInfo, arrowEdge: .bottom) {
                    remoteUsageInfoPopover
                }
                .padding(.top, 2)
                .padding(.trailing, 3)
            }
        }
    }

    private func remoteUsageValue(_ value: Int) -> String {
        remoteViewModel.snapshot.hasIncludedUsageSource
            ? Formatters.compactTokens(value)
            : "--"
    }

    private var remoteUsageInfoPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Token 用量统计")
                .font(.system(size: 13, weight: .bold))

            VStack(spacing: 7) {
                if remoteViewModel.snapshot.usageSources.isEmpty {
                    Text("暂无数据源统计信息")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ForEach(remoteViewModel.snapshot.usageSources) { source in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(source.label)
                                    .font(.system(size: 11, weight: .semibold))
                                    .lineLimit(1)
                                Spacer()
                                Text(remoteUsageCoverageLabel(source.state))
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(remoteUsageCoverageColor(source.state))
                            }
                            if let message = source.message, source.state != .included {
                                Text(message)
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                    }
                }
            }

            Divider()

            HStack {
                Text("最近更新")
                    .foregroundStyle(.secondary)
                Spacer()
                Text(remoteUsageLastUpdatedText)
            }
            .font(.system(size: 10.5, weight: .medium))

            Text("统计的是各远程面板转发的 Token，不等同于上游官方额度。")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 310)
    }

    private func remoteUsageCoverageLabel(_ state: RemoteUsageCoverageState) -> String {
        switch state {
        case .included:
            "已统计"
        case .duplicate:
            "已去重"
        case .unavailable:
            "未提供"
        case .failed:
            "刷新失败"
        }
    }

    private func remoteUsageCoverageColor(_ state: RemoteUsageCoverageState) -> Color {
        switch state {
        case .included:
            Color(red: 0.25, green: 0.68, blue: 0.34)
        case .duplicate:
            .secondary
        case .unavailable:
            .secondary
        case .failed:
            Color(red: 0.95, green: 0.46, blue: 0.18)
        }
    }

    private var remoteUsageLastUpdatedText: String {
        guard let date = remoteViewModel.snapshot.lastUpdated else {
            return "尚未更新"
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }

    private func balanceSummary(_ snapshot: BalanceMonitorSnapshot) -> some View {
        HStack(spacing: 8) {
            RemoteSummaryCell(label: "正常", value: "\(snapshot.healthyCount)")
            RemoteSummaryCell(label: "提醒", value: "\(snapshot.warningCount)")
            RemoteSummaryCell(label: "异常", value: "\(snapshot.errorCount)")
        }
    }

    private func balanceTotals(_ snapshot: BalanceMonitorSnapshot) -> some View {
        HStack(spacing: 8) {
            PeriodUsageCell(label: "账户", value: "\(snapshot.accounts.count)")
            PeriodUsageCell(label: "余额", value: snapshot.totalAmountText)
            PeriodUsageCell(label: "提醒", value: "\(snapshot.warningCount + snapshot.errorCount)")
        }
    }

    private func balanceMessage(_ snapshot: BalanceMonitorSnapshot) -> some View {
        HStack {
            Text(snapshot.message ?? "暂无账户")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.58))
                .lineLimit(2)
            Spacer()
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 50)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private func inlineWarningMessage(_ message: String) -> some View {
        ExpandableWarningMessage(message: message)
    }

    private func balanceHeaderStatus(_ snapshot: BalanceMonitorSnapshot) -> String {
        switch snapshot.panelState {
        case .disabled:
            "未启用"
        case .notConfigured:
            "待配置"
        case .loading:
            "读取中"
        case .healthy:
            "正常"
        case .warning:
            "提醒"
        case .error:
            "异常"
        }
    }

    private func balanceStatusColor(_ snapshot: BalanceMonitorSnapshot) -> Color {
        switch snapshot.panelSeverity {
        case .none:
            Color(red: 0.61, green: 0.95, blue: 0.68)
        case .warning:
            Color(red: 1.0, green: 0.55, blue: 0.25)
        case .error:
            Color(red: 1.0, green: 0.28, blue: 0.30)
        }
    }

    private var emptyState: some View {
        HStack {
            Text(snapshot.errorMessage ?? "暂无 Codex 活动")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.58))
                .lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private var periodUsage: some View {
        VStack(spacing: 5) {
            HStack(spacing: 8) {
                LocalPeriodUsageCell(
                    label: "今日",
                    value: localPeriodUsageText(snapshot.usageToday),
                    summary: snapshot.usageTodaySummary,
                    hasLoaded: viewModel.hasLoadedUsageTotals
                )
                LocalPeriodUsageCell(
                    label: "7天",
                    value: localPeriodUsageText(snapshot.usage7d),
                    summary: snapshot.usage7dSummary,
                    hasLoaded: viewModel.hasLoadedUsageTotals
                )
                LocalPeriodUsageCell(
                    label: "30天",
                    value: localPeriodUsageText(snapshot.usage30d),
                    summary: snapshot.usage30dSummary,
                    hasLoaded: viewModel.hasLoadedUsageTotals
                )
            }

            HStack(spacing: 5) {
                if viewModel.hasLoadedUsageTotals, snapshot.usageCoverage.isIncomplete {
                    Label("本地记录不完整", systemImage: "exclamationmark.circle")
                        .foregroundStyle(.orange.opacity(0.85))
                        .help(snapshot.usageCoverage.detail)
                        .accessibilityLabel(snapshot.usageCoverage.detail)
                }
                Spacer(minLength: 0)
                Text("API 等价估算 · \(TokenCostCatalog.priceVersion)")
                    .foregroundStyle(.white.opacity(0.32))
            }
            .font(.system(size: 8.2, weight: .medium, design: .rounded))
        }
        .padding(.top, 1)
    }

    private func localPeriodUsageText(_ tokens: Int) -> String {
        PeriodUsageDisplay.text(
            tokens: tokens,
            hasLoaded: viewModel.hasLoadedUsageTotals
        )
    }
}

private struct StatusDot: View {
    let isRunning: Bool
    let pulse: Bool
    let enablePulse: Bool

    var body: some View {
        ZStack {
            if isRunning && enablePulse {
                Circle()
                    .stroke(Color(red: 0.20, green: 0.94, blue: 0.43).opacity(0.28), lineWidth: 4)
                    .frame(width: 8, height: 8)
                    .scaleEffect(pulse ? 1.45 : 0.95)
                    .opacity(pulse ? 0.16 : 0.44)
                    .animation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true), value: pulse)
            }

            Circle()
                .fill(isRunning ? Color(red: 0.20, green: 0.94, blue: 0.43) : Color(red: 0.31, green: 0.33, blue: 0.37))
                .frame(width: 8, height: 8)
                .shadow(
                    color: isRunning ? Color(red: 0.20, green: 0.94, blue: 0.43).opacity(0.9) : .white.opacity(0.08),
                    radius: isRunning ? 8 : 1,
                    x: 0,
                    y: 0
                )
        }
        .frame(width: 12, height: 12)
    }
}

private struct SeverityDot: View {
    let severity: RemoteAlertSeverity
    let pulse: Bool
    let enablePulse: Bool

    var body: some View {
        ZStack {
            if severity != .none && enablePulse {
                Circle()
                    .stroke(color.opacity(0.25), lineWidth: 4)
                    .frame(width: 8, height: 8)
                    .scaleEffect(pulse ? 1.45 : 0.95)
                    .opacity(pulse ? 0.18 : 0.42)
                    .animation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true), value: pulse)
            }

            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .shadow(color: color.opacity(severity == .none ? 0.10 : 0.80), radius: severity == .none ? 1 : 7, x: 0, y: 0)
        }
        .frame(width: 12, height: 12)
    }

    private var color: Color {
        switch severity {
        case .none:
            Color(red: 0.31, green: 0.33, blue: 0.37)
        case .warning:
            Color(red: 1.0, green: 0.55, blue: 0.25)
        case .error:
            Color(red: 1.0, green: 0.28, blue: 0.30)
        }
    }
}

private struct IconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white.opacity(configuration.isPressed ? 0.68 : 0.58))
            .frame(width: 18, height: 18)
            .background(Color.white.opacity(configuration.isPressed ? 0.08 : 0.035), in: Circle())
    }
}

private struct RefreshIcon: View {
    let isRefreshing: Bool

    var body: some View {
        Group {
            if isRefreshing {
                TimelineView(.periodic(from: Date(), by: 0.25)) { context in
                    icon
                        .rotationEffect(.degrees(rotationAngle(at: context.date)))
                        .foregroundStyle(Color(red: 0.61, green: 0.95, blue: 0.68))
                }
            } else {
                icon
            }
        }
    }

    private var icon: some View {
        Image(systemName: "arrow.clockwise")
            .font(.system(size: 10, weight: .bold))
    }

    private func rotationAngle(at date: Date) -> Double {
        let cycle = 0.85
        let progress = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: cycle) / cycle
        return progress * 360
    }
}

private struct TaskRow: View {
    let task: CodexTask
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(task.title)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                Text(task.status.label)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(statusColor)
            }

            HStack(spacing: 6) {
                Text(task.displayDetail(now: now))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.56))
                    .lineLimit(1)

                Spacer(minLength: 8)

                if let badgeText = TaskBadgeFormatter.subagentBadgeText(for: task.activeSubagentCount) {
                    Text(badgeText)
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundStyle(Color(red: 0.61, green: 0.95, blue: 0.68))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .layoutPriority(2)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(
                            Color(red: 0.61, green: 0.95, blue: 0.68).opacity(0.11),
                            in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                        )
                }

                Color.clear
                    .frame(width: 108, height: 12)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
        .overlay(alignment: .bottomTrailing) {
            TokenUsageTrigger(
                title: "\(task.title) Token 构成",
                tokenText: Formatters.compactTokens(task.tokenCount),
                summary: task.tokenUsage,
                style: .task
            )
            .frame(width: 108, height: 36)
            .padding(.trailing, 5)
            .padding(.bottom, 2)
        }
    }

    private var statusColor: Color {
        switch task.status {
        case .running:
            Color(red: 0.61, green: 0.95, blue: 0.68)
        case .recent:
            Color(red: 0.50, green: 0.78, blue: 1.00)
        case .idle:
            .white.opacity(0.48)
        }
    }
}

private struct RemoteAccountRow: View {
    let account: RemoteCodexAccount

    var body: some View {
        GeometryReader { geometry in
            let layoutMode = ResetCreditsLayout.mode(
                availableWidth: geometry.size.width,
                hasResetCredits: account.resetCredits != nil
            )
            rowContent(layoutMode: layoutMode)
        }
        .frame(height: ResetCreditsLayout.remoteCardHeight)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private func rowContent(layoutMode: ResetCreditsLayoutMode) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(account.state.color)
                .frame(width: 8, height: 8)
                .shadow(color: account.state.color.opacity(0.45), radius: 4, x: 0, y: 0)

            VStack(alignment: .leading, spacing: 4) {
                Text(account.displayName)
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.white.opacity(0.90))
                    .lineLimit(1)
                    .truncationMode(.tail)

                HStack(spacing: 5) {
                    if let planLabel = account.planLabel {
                        Text(planLabel)
                            .font(.system(size: 8.5, weight: .heavy, design: .rounded))
                            .foregroundStyle(.black.opacity(0.84))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color(red: 0.98, green: 0.86, blue: 0.36), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }

                    Text(account.detailText)
                        .font(.system(size: 9.3, weight: .medium))
                        .foregroundStyle(.white.opacity(0.50))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 0)

            VStack(alignment: .trailing, spacing: ResetCreditsLayout.remoteRowSpacing) {
                Text(account.stateReasonText)
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(account.state.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .frame(height: ResetCreditsLayout.remoteStateLineHeight, alignment: .center)

                quotaGrid(layoutMode: layoutMode)
            }
            .frame(width: layoutMode.trailingWidth, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, ResetCreditsLayout.remoteVerticalPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var quotaWindows: [RemoteQuotaWindow] {
        account.displayQuotaWindows
    }

    @ViewBuilder
    private func quotaGrid(layoutMode: ResetCreditsLayoutMode) -> some View {
        if quotaWindows.isEmpty {
            Text(account.quotaSummaryText)
                .font(.system(size: 9.3, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(quotaColor)
                .lineLimit(1)
        } else {
            HStack(spacing: layoutMode.quotaSpacing) {
                ForEach(quotaWindows) { window in
                    Text("\(window.shortLabel) \(window.remainingText)")
                        .font(.system(size: layoutMode.quotaFontSize, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(window.reachesThreshold ? Color(red: 1.0, green: 0.55, blue: 0.25) : .white.opacity(0.62))
                        .lineLimit(1)
                        .minimumScaleFactor(layoutMode == .full ? 0.72 : 0.58)
                        .layoutPriority(1)
                }

                if account.resetCredits != nil {
                    ResetCreditsIndicator(
                        resetCredits: account.resetCredits,
                        fontSize: layoutMode.resetCreditFontSize,
                        foregroundColor: .white.opacity(0.58)
                    )
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .layoutPriority(0)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private var quotaColor: Color {
        if account.quotaError != nil {
            return Color(red: 1.0, green: 0.55, blue: 0.25)
        }
        if account.displayQuotaWindows.contains(where: \.reachesThreshold) {
            return Color(red: 1.0, green: 0.55, blue: 0.25)
        }
        return .white.opacity(0.62)
    }
}

private struct BalanceAccountRow: View {
    let account: BalanceAccount

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(account.state.color)
                .frame(width: 8, height: 8)
                .shadow(color: account.state.color.opacity(0.45), radius: 4, x: 0, y: 0)

            VStack(alignment: .leading, spacing: 4) {
                Text(account.displayName)
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.white.opacity(0.90))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text(account.detailText)
                    .font(.system(size: 9.3, weight: .medium))
                    .foregroundStyle(.white.opacity(0.50))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 4) {
                Text(account.stateText)
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(account.state.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.68)
                Text(account.amountText)
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.66))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            .frame(width: 104, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(height: 62)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }
}

private struct RemoteSummaryCell: View {
    let label: String
    let value: String

    var body: some View {
        VStack(spacing: 2) {
            Text(label)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.50))
            Text(value)
                .font(.system(size: 11, weight: .heavy, design: .rounded))
                .foregroundStyle(.white.opacity(0.90))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.026), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct RadarSummaryCell: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 8.6, weight: .bold))
                .foregroundStyle(.white.opacity(0.38))
            Text(value)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.78))
                .lineLimit(1)
                .minimumScaleFactor(0.68)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .frame(height: 42)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct RadarModelCard: View {
    let model: CodexRadarModelScore
    let usesAverages: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Text(model.label)
                    .font(.system(size: 9.7, weight: .bold))
                    .foregroundStyle(.white.opacity(0.78))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if let status = model.status {
                    Text(status.uppercased())
                        .font(.system(size: 7.8, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white.opacity(0.36))
                        .fixedSize()
                }
            }
            HStack(spacing: 8) {
                Text(model.scoreText ?? model.score.map { String(format: "%.1f", $0) } ?? "--")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(model.scoreIsCorrect == false ? Color.orange : Color(red: 0.61, green: 0.95, blue: 0.68))
                Spacer(minLength: 0)
                if let sampleLabel = model.sampleLabel {
                    Text(sampleLabel)
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.42))
                } else if let passed = model.passed, let tasks = model.tasks {
                    Text("\(passed)/\(tasks)")
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.42))
                }
            }
            if model.costIsEstimate || model.costUSD != nil || model.wallTime != nil {
                HStack(spacing: 6) {
                    if model.costIsEstimate {
                        Text(model.costUSD.map { "≈$" + String(format: $0 < 0.01 ? "%.6f" : "%.2f", $0) } ?? "费用 --")
                    } else if let cost = model.costUSD {
                        Text("\(usesAverages ? "均费" : "成本")\(model.metricsArePartial ? "*" : "") $\(cost, specifier: "%.2f")")
                    }
                    if let wallTime = model.wallTime {
                        Text(wallTime + (model.metricsArePartial ? "*" : ""))
                    } else if model.costIsEstimate {
                        Text("耗时 --")
                    }
                }
                .font(.system(size: 8.2, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.38))
                .lineLimit(1)
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 66)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.white.opacity(0.07), lineWidth: 1)
        )
    }
}

private struct PeriodUsageCell: View {
    let label: String
    let value: String

    var body: some View {
        VStack(spacing: 3) {
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.52))
            Text(value)
                .font(.system(size: 11, weight: .heavy, design: .rounded))
                .foregroundStyle(.white.opacity(0.92))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.026), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct LocalPeriodUsageCell: View {
    let label: String
    let value: String
    let summary: TokenUsageSummary
    let hasLoaded: Bool

    var body: some View {
        TokenUsageTrigger(
            title: "\(label) Token 构成",
            tokenText: value,
            summary: hasLoaded ? summary : .zero,
            style: .period(label: label, hasLoaded: hasLoaded)
        )
        .frame(maxWidth: .infinity)
        .frame(height: 50)
    }
}

private enum TokenUsageTriggerStyle: Equatable {
    case task
    case period(label: String, hasLoaded: Bool)
}

private struct TokenUsageTrigger: View {
    @ObservedObject private var pricingUpdater = TokenPricingUpdater.shared
    let title: String
    let tokenText: String
    let summary: TokenUsageSummary
    let style: TokenUsageTriggerStyle

    @State private var isTriggerHovered = false
    @State private var isPopoverHovered = false
    @State private var isPinned = false
    @State private var isPresented = false
    @State private var suppressHoverUntilExit = false
    @State private var hoverTask: Task<Void, Never>?

    private var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private var priceStatus: String {
        pricingUpdater.isRefreshing ? "正在检查模型价格…" : TokenCostCatalog.priceVersion
    }

    private var presentationBinding: Binding<Bool> {
        Binding(
            get: { isPresented },
            set: { value in
                isPresented = value
                if !value {
                    isPinned = false
                    suppressHoverUntilExit = true
                    hoverTask?.cancel()
                }
            }
        )
    }

    var body: some View {
        Button(action: togglePinnedPresentation) {
            label
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            Color(red: 0.22, green: 0.57, blue: 1.0)
                .opacity(isTriggerHovered || isPinned ? 0.11 : 0),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(
                    Color(red: 0.36, green: 0.68, blue: 1.0)
                        .opacity(isPinned ? 0.68 : (isTriggerHovered ? 0.38 : 0)),
                    lineWidth: 1
                )
        }
        .contentShape(Rectangle())
        .onHover(perform: triggerHoverChanged)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isTriggerHovered)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isPinned)
        .help("悬停查看 Token 构成，点击固定\n\(priceStatus)")
        .accessibilityLabel(title)
        .accessibilityValue("\(tokenText)，\(Formatters.estimatedCostUSD(summary.costUSD))")
        .accessibilityHint("悬停查看，点击可固定弹窗")
        .popover(isPresented: presentationBinding, arrowEdge: .bottom) {
            TokenUsagePopover(
                title: title,
                summary: summary,
                priceStatus: priceStatus,
                isPinned: isPinned,
                onHoverChanged: popoverHoverChanged
            )
        }
        .onDisappear {
            hoverTask?.cancel()
            NSCursor.arrow.set()
        }
    }

    @ViewBuilder
    private var label: some View {
        switch style {
        case .task:
            HStack(spacing: 3) {
                Text(tokenText)
                    .foregroundStyle(.white.opacity(0.72))
                Text("·")
                    .foregroundStyle(.white.opacity(0.28))
                Text(Formatters.estimatedCostUSD(summary.costUSD))
                    .foregroundStyle(Color(red: 0.54, green: 0.80, blue: 1.0).opacity(0.88))
                Image(systemName: "chevron.down")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(.white.opacity(0.34))
            }
            .font(.system(size: 9.3, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.72)
            .padding(.horizontal, 4)

        case .period(let label, let hasLoaded):
            VStack(spacing: 2) {
                Text(label)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.52))
                Text(tokenText)
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))
                Text(hasLoaded ? Formatters.estimatedCostUSD(summary.costUSD) : "≈--")
                    .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color(red: 0.54, green: 0.80, blue: 1.0).opacity(0.74))
            }
            .monospacedDigit()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white.opacity(0.026), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func togglePinnedPresentation() {
        hoverTask?.cancel()
        if isPinned {
            isPinned = false
            isPresented = false
            suppressHoverUntilExit = true
            return
        }
        isPinned = true
        isPresented = true
    }

    private func triggerHoverChanged(_ hovering: Bool) {
        isTriggerHovered = hovering
        NSCursor.setIf(hovering: hovering)
        hoverTask?.cancel()

        if hovering {
            guard !suppressHoverUntilExit, !isPinned else {
                return
            }
            hoverTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, isTriggerHovered, !suppressHoverUntilExit else {
                    return
                }
                isPresented = true
            }
        } else {
            suppressHoverUntilExit = false
            scheduleHoverDismissal()
        }
    }

    private func popoverHoverChanged(_ hovering: Bool) {
        isPopoverHovered = hovering
        hoverTask?.cancel()
        if !hovering {
            scheduleHoverDismissal()
        }
    }

    private func scheduleHoverDismissal() {
        guard !isPinned else {
            return
        }
        hoverTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(170))
            guard !Task.isCancelled, !isPinned, !isTriggerHovered, !isPopoverHovered else {
                return
            }
            isPresented = false
        }
    }
}

private struct TokenUsagePopover: View {
    let title: String
    let summary: TokenUsageSummary
    let priceStatus: String
    let isPinned: Bool
    let onHoverChanged: (Bool) -> Void

    private var breakdown: TokenUsageBreakdown {
        summary.breakdown
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 13, weight: .bold))
                Spacer(minLength: 18)
                Text(Formatters.compactTokens(summary.totalTokens))
                    .font(.system(size: 12, weight: .heavy, design: .rounded))
                    .monospacedDigit()
            }

            VStack(spacing: 7) {
                usageRow("输入（未缓存）", tokens: breakdown.uncachedInputTokens)
                usageRow("缓存输入", tokens: breakdown.cachedInputTokens)
                usageRow("输出（含推理）", tokens: breakdown.outputTokens)
            }

            Divider()

            HStack {
                Text("API 等价估算")
                    .foregroundStyle(.secondary)
                Spacer()
                Text(Formatters.estimatedCostUSD(summary.costUSD))
                    .fontWeight(.bold)
                    .foregroundStyle(Color(red: 0.20, green: 0.56, blue: 0.95))
                    .monospacedDigit()
            }
            .font(.system(size: 11.5, weight: .semibold))

            Text(priceStatus)
                .foregroundStyle(.secondary)

            if !summary.hasComponentData, summary.totalTokens > 0 {
                Text("尚未读取到可估算的 Token 构成明细")
                    .foregroundStyle(.secondary)
            } else if !summary.unknownModels.isEmpty {
                Text("部分 Token 未计入估算：\(summary.unknownModels.joined(separator: "、"))")
                    .foregroundStyle(.orange)
            }

            Text("仅按 API 单价估算，不代表 Codex 订阅实际扣费；本地记录未提供缓存写入 Token。")
                .foregroundStyle(.secondary)

            Text(isPinned ? "已固定 · 点击外部或按 Esc 关闭" : "点击固定 · 移开关闭")
                .foregroundStyle(.tertiary)
        }
        .font(.system(size: 10.5, weight: .medium))
        .padding(14)
        .frame(width: 286, alignment: .leading)
        .background(Color(red: 0.055, green: 0.058, blue: 0.064))
        .onHover(perform: onHoverChanged)
        .preferredColorScheme(.dark)
    }

    private func usageRow(_ label: String, tokens: Int) -> some View {
        HStack {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer()
            Text(summary.hasComponentData ? Formatters.compactTokens(tokens) : "--")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
    }
}

private extension NSCursor {
    static func setIf(hovering: Bool) {
        if hovering {
            pointingHand.set()
        } else {
            arrow.set()
        }
    }
}
