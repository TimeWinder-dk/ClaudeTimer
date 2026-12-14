import AppKit
import ClaudeTimerCore
import SwiftUI

extension UsageLevel {
    var color: Color {
        switch self {
        case .good: .green
        case .warning: .orange
        case .critical: .red
        }
    }
}

struct MenuBarLabel: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "timer")
            if !model.menuBarText.isEmpty {
                Text(model.menuBarText).monospacedDigit()
            }
        }
    }
}

struct PopoverView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            if model.accounts.count > 1 {
                Picker("Konto", selection: Binding(
                    get: { model.selectedAccount?.id ?? "" },
                    set: { model.selectedAccountId = $0 })
                ) {
                    ForEach(model.accounts) { account in
                        Text(account.shortName).tag(account.id)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            if let account = model.selectedAccount {
                AccountView(account: account, now: model.now)
            } else {
                Text(model.statusText)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
            }

            footer
        }
        .padding(16)
        .frame(width: 380)
    }

    private var header: some View {
        HStack {
            Image(systemName: "timer").font(.title2).foregroundStyle(.tint)
            Text("ClaudeTimer").font(.headline)
            Spacer()
            Button {
                Task { await model.refresh() }
            } label: {
                if model.isRefreshing {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .buttonStyle(.borderless)
            .help("Opdater nu")
            .disabled(model.isRefreshing)

            Menu {
                Toggle("Start ved login", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }))
                Divider()
                Button("Afslut ClaudeTimer") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            } label: {
                Image(systemName: "gearshape")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider()
            Text(model.statusText).font(.caption).foregroundStyle(.secondary)
            if !model.expiredLogins.isEmpty {
                Text("Udløbet login: \(model.expiredLogins.joined(separator: ", ")). Brug kontoen i Claude Code, så fornyes det.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error = model.launchAtLoginError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
    }
}

struct AccountView: View {
    let account: AccountState
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(account.displayName).font(.subheadline.weight(.semibold))
                Text(account.subtitle).font(.caption).foregroundStyle(.secondary)
            }

            if let error = account.errorText {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if account.windows.isEmpty, account.errorText == nil {
                ProgressView("Henter forbrug…").controlSize(.small)
            }

            ForEach(account.windows, id: \.key) { window in
                UsageCard(window: window, now: now)
            }
        }
    }
}

struct UsageCard: View {
    let window: UsageWindow
    let now: Date

    var body: some View {
        let level = UsageLevel.of(window.utilization)
        let length = Labels.windowLength(window)
        let pace = Forecast.pace(utilization: window.utilization, resetsAt: window.resetsAt, windowLength: length, now: now)
        let forecast = Forecast.projected(utilization: window.utilization, resetsAt: window.resetsAt, windowLength: length, now: now)

        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(Labels.eyebrow(window))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(Labels.title(window)).font(.headline)
                }
                Spacer()
                Text(Labels.percentage(window.utilization))
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(level.color)
            }

            UsageBar(utilization: window.utilization, forecast: forecast, color: level.color)

            HStack {
                Text(Labels.countdown(until: window.resetsAt, now: now))
                    .font(.system(.body, design: .monospaced))
                Spacer()
                Text(Labels.localResetTime(window.resetsAt))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !pace.text.isEmpty {
                Text(pace.text)
                    .font(.caption)
                    .foregroundStyle(pace.warning ? Color.orange : Color.secondary)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Forbrugsbjælke med en markør for prognosen ved nulstilling.
struct UsageBar: View {
    let utilization: Double
    let forecast: Double?
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(color).frame(width: width * min(max(utilization, 0), 100) / 100)
                if let forecast, forecast > utilization {
                    Rectangle()
                        .fill(forecast >= 100 ? Color.red : Color.primary.opacity(0.6))
                        .frame(width: 2, height: 12)
                        .offset(x: width * min(forecast, 100) / 100 - 1)
                        .help("Prognose: \(Int(forecast.rounded())) %")
                }
            }
        }
        .frame(height: 8)
    }
}
