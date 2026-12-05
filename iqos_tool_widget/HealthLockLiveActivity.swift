import ActivityKit
import SwiftUI
import WidgetKit

/// The health lock, drawn where the user will look while they are away from a charger and
/// a phone: the Dynamic Island and the Lock Screen.
///
/// Every number on it is a `Text(timerInterval:)`, which the system counts down on its own.
/// That is the whole trick: an activity that has to be refreshed cannot survive a suspended
/// app, and a lock is exactly the case where the app is not running.
struct HealthLockLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: HealthLockAttributes.self) { context in
            lockedView(context.state)
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .activityBackgroundTint(Color.black.opacity(0.22))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "lock.fill")
                        .font(.title3)
                        .foregroundStyle(.orange)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(context.state.locks) { lock in
                            HStack(spacing: 10) {
                                Text(lock.deviceName)
                                    .font(.caption)
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                countdown(until: lock.deadline, showsHours: true)
                                    .font(.caption.monospacedDigit())
                            }
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: "lock.fill")
                    .foregroundStyle(.orange)
            } compactTrailing: {
                countdown(until: context.state.nextDeadline, showsHours: false)
                    .font(.caption2.monospacedDigit())
                    .frame(maxWidth: 44)
            } minimal: {
                Image(systemName: "lock.fill")
                    .foregroundStyle(.orange)
            }
            .keylineTint(.orange)
        }
    }

    private func lockedView(_ state: HealthLockAttributes.ContentState) -> some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: "lock.fill")
                .font(.title2)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 5) {
                ForEach(state.locks) { lock in
                    HStack(spacing: 12) {
                        Text(lock.deviceName)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        countdown(until: lock.deadline, showsHours: true)
                            .font(.subheadline.monospacedDigit())
                    }
                }
            }
        }
    }

    /// The countdown, or a stopped clock once the deadline has passed.
    ///
    /// A range that ends in the past is not something `Text(timerInterval:)` accepts, and a
    /// dismissed activity can be redrawn for a moment before it goes.
    @ViewBuilder
    private func countdown(until deadline: Date?, showsHours: Bool) -> some View {
        if let deadline, deadline > Date() {
            Text(timerInterval: Date()...deadline, countsDown: true, showsHours: showsHours)
        } else {
            Text(verbatim: "0:00")
        }
    }
}
