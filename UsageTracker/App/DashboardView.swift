import AppKit
import ServiceManagement
import SwiftUI

struct DashboardView: View {
    @EnvironmentObject private var store: UsageStore
    @State private var range: UsageStore.TokenRange = .session
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let message = store.errorMessage {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let snapshot = store.snapshot {
                ForEach(snapshot.limits) { limit in
                    LimitCard(limit: limit, pace: store.pace(for: limit), now: store.now)
                }
                if let extra = snapshot.extra, extra.isEnabled {
                    extraUsage(extra)
                }
            } else if store.errorMessage == nil {
                Text("Checking your limits...")
                    .foregroundStyle(.secondary)
            }
            Divider()
            TokenSection(range: $range, summary: store.summary(range))
            Divider()
            footer
        }
        .padding(16)
        .frame(width: 360)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Claude usage")
                    .font(.headline)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                Task { await store.refresh(force: true) }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .disabled(store.isRefreshing)
            .help("Refresh now")
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let plan = store.plan { parts.append(plan.capitalized + " plan") }
        if let fetched = store.snapshot?.fetchedAt {
            let age = store.now.timeIntervalSince(fetched)
            parts.append(age < 90 ? "updated just now" : "updated \(Format.duration(age)) ago")
        }
        return parts.isEmpty ? "Reading your Claude Code login" : parts.joined(separator: ", ")
    }

    private func extraUsage(_ extra: ExtraUsage) -> some View {
        HStack {
            Text("Extra usage")
                .font(.subheadline.weight(.medium))
            Spacer()
            if let used = extra.utilization {
                Text("\(Format.percent(used)) of your monthly cap")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("On")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var footer: some View {
        HStack {
            Toggle("Open at login", isOn: $launchAtLogin)
                .toggleStyle(.checkbox)
                .font(.caption)
                .onChange(of: launchAtLogin) { _, enabled in
                    do {
                        if enabled {
                            try SMAppService.mainApp.register()
                        } else {
                            try SMAppService.mainApp.unregister()
                        }
                    } catch {
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }
            Spacer()
            Button("Copy raw response") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(store.rawResponse ?? "", forType: .string)
            }
            .font(.caption)
            .disabled(store.rawResponse == nil)
            .help("Copies Anthropic's last usage reply. Handy when a limit looks wrong.")
            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .font(.caption)
        }
    }
}

struct LimitCard: View {
    let limit: UsageLimit
    let pace: Pace
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(limit.title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(Format.percent(limit.utilization))
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .foregroundStyle(tint)
            }
            PaceBar(value: limit.utilization, marker: showsMarker ? pace.expected : nil, tint: tint)
            HStack {
                Text(resetText)
                Spacer()
                if let projected = pace.projected, pace.status != .maxed {
                    Text("Heading for \(Format.percent(min(projected, 999)))")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            Text(pace.advice(window: limit.window))
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }

    private var showsMarker: Bool {
        limit.resetsAt != nil && limit.window != nil
    }

    private var resetText: String {
        guard let reset = limit.resetsAt, reset > now else { return "Not running" }
        return "Resets in \(Format.duration(reset.timeIntervalSince(now)))"
    }

    private var tint: Color {
        switch pace.status {
        case .onTrack, .maxed: return .green
        case .behind: return .orange
        case .ahead: return .red
        case .idle, .justStarted: return .accentColor
        }
    }
}

/// A progress bar with a tick showing where an even burn would have you right now.
struct PaceBar: View {
    let value: Double
    let marker: Double?
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.12))
                Capsule()
                    .fill(tint)
                    .frame(width: clamp(value) * geo.size.width)
                if let marker {
                    Rectangle()
                        .fill(Color.primary)
                        .frame(width: 2, height: geo.size.height + 4)
                        .offset(x: clamp(marker) * geo.size.width - 1)
                }
            }
        }
        .frame(height: 8)
        .help("The tick marks where an even pace would put you.")
    }

    private func clamp(_ percent: Double) -> CGFloat {
        CGFloat(min(1, max(0, percent / 100)))
    }
}

struct TokenSection: View {
    @Binding var range: UsageStore.TokenRange
    let summary: TokenSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Tokens on this Mac")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Picker("Range", selection: $range) {
                    ForEach(UsageStore.TokenRange.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 180)
            }
            if summary.messages == 0 {
                Text("Nothing logged in this window. Only Claude Code on this Mac shows up here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(alignment: .firstTextBaseline) {
                    Text(Format.tokens(summary.counts.total))
                        .font(.title2.weight(.semibold).monospacedDigit())
                    Text("tokens across \(summary.messages) replies")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                    GridRow {
                        Text("")
                        Text("In")
                        Text("Out")
                        Text("Cache write")
                        Text("Cache read")
                    }
                    .foregroundStyle(.secondary)
                    row("All", summary.counts)
                        .fontWeight(.medium)
                    ForEach(summary.models) { model in
                        row(Format.modelName(model.model), model.counts)
                    }
                }
                .font(.caption.monospacedDigit())
            }
        }
    }

    private func row(_ name: String, _ counts: TokenCounts) -> some View {
        GridRow {
            Text(name)
            Text(Format.tokens(counts.input))
            Text(Format.tokens(counts.output))
            Text(Format.tokens(counts.cacheWrite))
            Text(Format.tokens(counts.cacheRead))
        }
    }
}
