import AppKit
import SwiftUI

struct DashboardView: View {
    @EnvironmentObject private var store: UsageStore
    @State private var showingSettings = false
    @State private var range: TokenRange = .fiveHours

    var body: some View {
        Group {
            if showingSettings {
                SettingsView(close: { showingSettings = false })
            } else {
                dashboard
            }
        }
        .padding(16)
        .frame(width: 380)
    }

    private var dashboard: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if store.providers.isEmpty {
                Text(store.hasLoaded
                     ? "Every tool is switched off. Turn one on in Settings."
                     : "Reading your usage...")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if store.showsSampleData {
                Text("Sample data. Turn it off in Settings to see your own numbers.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            ForEach(store.providers) { state in
                ProviderSection(state: state)
            }
            Divider()
            TokenSection(range: $range, summary: store.summary(range))
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            Text("AI usage")
                .font(.headline)
            Spacer()
            Button {
                Task { await store.refresh(force: true) }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .disabled(store.isRefreshing)
            .help("Refresh now")
            Button {
                showingSettings = true
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help("Settings")
        }
    }
}

struct ProviderSection: View {
    @EnvironmentObject private var store: UsageStore
    let state: ProviderState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(state.id.name)
                    .font(.subheadline.weight(.semibold))
                if let plan = state.plan, !plan.isEmpty {
                    Text(plan.capitalized)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            switch state.access {
            case .needed:
                HStack {
                    Text("Not connected. Point the app at your \(state.id.folderName) folder.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Connect") {
                        store.connect(state.id)
                    }
                    .controlSize(.small)
                }
            case .granted:
                ForEach(state.limits) { limit in
                    LimitCard(limit: limit, pace: store.pace(for: limit), now: store.now)
                }
                if let note = state.note {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(state.limits.isEmpty ? Color.secondary : Color.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

struct LimitCard: View {
    let limit: UsageLimit
    let pace: Pace
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(limit.title)
                    .font(.callout.weight(.medium))
                Spacer()
                Text(Format.percent(limit.utilization))
                    .font(.body.weight(.semibold).monospacedDigit())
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
        .padding(8)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }

    private var showsMarker: Bool {
        guard let reset = limit.resetsAt else { return false }
        return limit.window != nil && reset > now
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
        .accessibilityElement()
        .accessibilityLabel("Usage")
        .accessibilityValue(Format.percent(value))
    }

    private func clamp(_ percent: Double) -> CGFloat {
        CGFloat(min(1, max(0, percent / 100)))
    }
}

struct TokenSection: View {
    @Binding var range: TokenRange
    let summary: TokenSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Tokens")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Picker("Range", selection: $range) {
                    ForEach(TokenRange.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 200)
            }
            if summary.messages == 0 {
                Text("Nothing logged in this window. Only tools running on this Mac show up here.")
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
                .lineLimit(1)
            Text(Format.tokens(counts.input))
            Text(Format.tokens(counts.output))
            Text(Format.tokens(counts.cacheWrite))
            Text(Format.tokens(counts.cacheRead))
        }
    }
}
