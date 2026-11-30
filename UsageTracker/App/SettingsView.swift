import AppKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: UsageStore
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button(action: close) {
                    Label("Back", systemImage: "chevron.left")
                }
                .buttonStyle(.borderless)
                Spacer()
                Text("Settings")
                    .font(.headline)
            }
            ForEach(ProviderID.allCases) { provider in
                ProviderSettings(provider: provider)
                Divider()
            }
            Toggle("Show sample data", isOn: Binding(
                get: { store.showsSampleData },
                set: { store.setShowsSampleData($0) }
            ))
            .help("Fills the app with made-up numbers so you can look around before connecting anything.")
            Toggle("Open at login", isOn: $launchAtLogin)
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
            HStack {
                Text("Usage Tracker \(version). An independent app, not affiliated with Anthropic, OpenAI or Google.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
                .controlSize(.small)
            }
        }
    }

    private var version: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? ""
    }
}

struct ProviderSettings: View {
    @EnvironmentObject private var store: UsageStore
    let provider: ProviderID

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(
                get: { store.isEnabled(provider) },
                set: { store.setEnabled(provider, $0) }
            )) {
                Text(provider.name)
                    .font(.subheadline.weight(.semibold))
            }
            if store.isEnabled(provider) {
                folderRow
                budgetRow
                if provider == .claude {
                    claudeExtras
                }
            }
        }
    }

    private var folderRow: some View {
        HStack {
            if let path = store.folderPath(provider) {
                Text("Reading \(path)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                if store.folders.hasGrant(for: provider) {
                    Button("Disconnect") {
                        store.disconnect(provider)
                    }
                    .controlSize(.small)
                }
            } else {
                Text("Not connected")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Connect") {
                    store.connect(provider)
                }
                .controlSize(.small)
            }
        }
    }

    private var budgetRow: some View {
        HStack {
            Text("Weekly budget, in millions of tokens")
                .font(.caption)
            Spacer()
            TextField("None", value: Binding(
                get: {
                    let tokens = store.weeklyBudget(provider)
                    return tokens > 0 ? Double(tokens) / 1_000_000 : nil
                },
                set: { (millions: Double?) in
                    store.setWeeklyBudget(provider, Int((millions ?? 0) * 1_000_000))
                }
            ), format: .number)
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .frame(width: 80)
            .help("Optional. Gives you a pace for tools that don't report their own limits.")
        }
    }

    @ViewBuilder
    private var claudeExtras: some View {
        #if DIRECT_BUILD
        Toggle(isOn: Binding(
            get: { store.usesClaudeLogin },
            set: { store.setUsesClaudeLogin($0) }
        )) {
            Text("Use my Claude Code login for live limits")
                .font(.caption)
        }
        .toggleStyle(.checkbox)
        if store.rawLiveResponse != nil {
            Button("Copy Anthropic's raw response") {
                copy(store.rawLiveResponse ?? "")
            }
            .controlSize(.small)
        }
        #endif
        Text("For live limits, add a status line setting to ~/.claude/settings.json. Claude Code then shares your session and weekly numbers every time it replies.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        HStack {
            Button("Copy setting") {
                copy(StatusLineLink.settingsSnippet)
            }
            .controlSize(.small)
            .help("Paste it inside the top level braces of settings.json.")
            Button("Copy line for my own script") {
                copy(StatusLineLink.scriptSnippet)
            }
            .controlSize(.small)
            .help("Already have a status line script? Put this line at the top of it.")
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
