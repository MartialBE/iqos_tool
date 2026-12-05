import SwiftUI

/// The health lock, drawn the way the app draws a card.
///
/// This lives in `Shared/` so the extension and any preview of it compile the same view: a
/// lock is a state, so it gets the app's tinted badge (a rounded tile with the lock's orange
/// and a rim), the countdown is a rounded monospaced figure rather than body text, and each
/// device carries the colour it has everywhere else in the app.
struct HealthLockActivityCard: View {
    let state: HealthLockAttributes.ContentState

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            HealthLockActivityBadge(size: 44)
            VStack(alignment: .leading, spacing: 6) {
                Text("Locked")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.orange)
                    .frame(height: 15, alignment: .topLeading)
                if state.locks.count == 1, let lock = state.locks.first {
                    HealthLockCountdown(deadline: lock.deadline, size: 28)
                    HealthLockActivityDeviceLine(lock: lock)
                } else {
                    VStack(spacing: 5) {
                        ForEach(state.locks) { lock in
                            HealthLockActivityRow(lock: lock)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// What the expanded island shows: the same rows, at island size.
struct HealthLockActivityRows: View {
    let state: HealthLockAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(state.locks) { lock in
                HStack(spacing: 7) {
                    HealthLockActivityDot(colorIndex: lock.colorIndex, size: 6)
                    Text(lock.deviceName)
                        .font(.caption2)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    HealthLockCountdown(deadline: lock.deadline, size: 13, showsHours: false)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The lock, as a tile: the same shape and tint the app's metric tiles use, with the rim that
/// `GlassCard` uses to say a state is on.
struct HealthLockActivityBadge: View {
    var size: CGFloat = 44

    private var corner: CGFloat { size * 0.32 }

    var body: some View {
        RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(.orange.opacity(0.16))
            .overlay {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(.orange.opacity(0.32), lineWidth: 1)
            }
            .overlay {
                Image(systemName: "lock.fill")
                    .font(.system(size: size * 0.40, weight: .semibold))
                    .foregroundStyle(.orange)
            }
            .frame(width: size, height: size)
    }
}

private struct HealthLockActivityRow: View {
    let lock: HealthLockAttributes.Lock

    var body: some View {
        HStack(spacing: 8) {
            HealthLockActivityDot(colorIndex: lock.colorIndex, size: 8)
            Text(lock.deviceName)
                .font(.subheadline)
                .lineLimit(1)
            Spacer(minLength: 8)
            HealthLockCountdown(deadline: lock.deadline, size: 17)
        }
    }
}

private struct HealthLockActivityDeviceLine: View {
    let lock: HealthLockAttributes.Lock

    var body: some View {
        HStack(spacing: 7) {
            HealthLockActivityDot(colorIndex: lock.colorIndex, size: 7)
            Text(lock.deviceName)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

private struct HealthLockActivityDot: View {
    let colorIndex: Int
    var size: CGFloat = 8

    var body: some View {
        Circle()
            .fill(DevicePalette.color(at: colorIndex))
            .frame(width: size, height: size)
    }
}

/// A countdown the system ticks, or a stopped clock once the deadline has passed.
///
/// A range that ends in the past is not something `Text(timerInterval:)` accepts, and a
/// dismissed activity can be redrawn for a moment before it goes.
struct HealthLockCountdown: View {
    let deadline: Date
    var size: CGFloat
    var showsHours = true

    private var font: Font {
        .system(size: size, weight: .semibold, design: .rounded)
    }

    var body: some View {
        if deadline > Date() {
            Text(timerInterval: Date()...deadline, countsDown: true, showsHours: showsHours)
                .font(font)
                .monospacedDigit()
        } else {
            Text(verbatim: "0:00")
                .font(font)
                .monospacedDigit()
        }
    }
}
