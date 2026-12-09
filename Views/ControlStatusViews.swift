import SwiftUI

/// Who controls the fans, plus live state: writes in progress and stale sensor data
/// (CLAUDE.md invariant 5; KNOWN_ISSUES P1-8, UI-2).
struct ControlStatusPill: View {
    @ObservedObject var viewModel: FanViewModel

    private var tint: Color { Theme.color(for: viewModel.displayedOwner) }

    var body: some View {
        HStack(spacing: 6) {
            if viewModel.isApplyingFanCommand {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(Text("Applying fan changes"))
            } else {
                Image(systemName: viewModel.displayedOwner.symbolName)
                    .foregroundStyle(tint)
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityHidden(true)
            }
            Text(viewModel.displayedOwner.menuDescription)
                .font(.callout.weight(.semibold))

            if viewModel.isSensorDataStale {
                Label {
                    Text("Sensor data stale")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .font(.callout.weight(.semibold))
                .foregroundStyle(.orange)
                .symbolEffect(.pulse)
            }
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.vertical, Theme.Spacing.xs + 2)
        .background(tint.opacity(0.15), in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

/// Fan write failures and automatic changes of control, shown above everything else
/// (KNOWN_ISSUES P1-1).
struct ControlBanners: View {
    @ObservedObject var viewModel: FanViewModel

    var body: some View {
        VStack(spacing: 8) {
            if let error = viewModel.fanCommandError {
                StatusBanner(
                    message: error,
                    systemImage: "exclamationmark.octagon.fill",
                    tint: .red,
                    onDismiss: { viewModel.dismissFanCommandError() }
                )
            }
            if let notice = viewModel.controlNotice {
                StatusBanner(
                    message: notice,
                    systemImage: "info.circle.fill",
                    tint: .blue,
                    onDismiss: { viewModel.controlNotice = nil }
                )
            }
        }
    }
}

struct StatusBanner: View {
    let message: String
    let systemImage: String
    let tint: Color
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(message)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("Dismiss"))
        }
        .padding(Theme.Spacing.m)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                .strokeBorder(tint.opacity(0.3), lineWidth: 1)
        )
    }
}

/// Shown when the helper reports no fans (MacBook Air and other fanless Macs).
struct NoFansView: View {
    var body: some View {
        ContentUnavailableView {
            Label("This Mac has no fans", systemImage: "fanblades.slash")
        } description: {
            Text("Temperatures are still recorded above. There is nothing to control.")
        }
        .card()
    }
}
