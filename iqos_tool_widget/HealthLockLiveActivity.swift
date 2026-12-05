import ActivityKit
import SwiftUI
import WidgetKit

/// The health lock, drawn where the user will look while they are away from a charger and a
/// phone: the Dynamic Island and the Lock Screen.
///
/// The shapes live in `Shared/HealthLockActivityView.swift`, because they are the app's card
/// language - badge, device colour, rounded countdown - and the extension cannot import it.
/// Every number here is a `Text(timerInterval:)`, which the system counts down on its own:
/// an activity that has to be refreshed cannot survive a suspended app, and a lock is exactly
/// the case where the app is not running.
struct HealthLockLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: HealthLockAttributes.self) { context in
            HealthLockActivityCard(state: context.state)
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HealthLockActivityBadge(size: 34)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    HealthLockActivityRows(state: context.state)
                }
            } compactLeading: {
                Image(systemName: "lock.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.orange)
            } compactTrailing: {
                if let deadline = context.state.nextDeadline {
                    HealthLockCountdown(deadline: deadline, size: 13, showsHours: false)
                        .frame(maxWidth: 46)
                }
            } minimal: {
                Image(systemName: "lock.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.orange)
            }
            .keylineTint(.orange)
        }
    }
}
