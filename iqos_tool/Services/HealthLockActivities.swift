import ActivityKit
import Foundation

/// Keeps the Lock Screen / Dynamic Island activity in step with the locks the app holds.
///
/// One activity for every lock rather than one per device: two devices locked at once would
/// otherwise stack two islands, and the user cannot act on either of them from there.
///
/// The split matters and is the bug this file was written twice for: `sync` starts or updates
/// an activity and never ends one, while `end` is called from the two places a lock actually
/// goes away - released by hand, or the device dropped. Ending from `sync` on an empty list
/// looked tidy and was wrong, because the app calls `sync` on foreground and after every read,
/// and a read pass that has not yet picked up a lock ended the activity four seconds after the
/// lock started it.
///
/// A lock never depends on any of this: the device is locked by the app, not by the island, and
/// a user who has Live Activities turned off simply does not get one.
enum HealthLockActivities {
    static func sync(_ locks: [HealthLockAttributes.Lock], now: Date = Date()) {
        let live = locks
            .filter { $0.deadline > now }
            .sorted { $0.deadline < $1.deadline }
        guard !live.isEmpty, ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        Task {
            let running = Activity<HealthLockAttributes>.activities
            guard let latest = live.map(\.deadline).max() else { return }

            if let activity = running.first {
                // An activity's dismissal policy is fixed where it was requested, so a lock
                // that now runs past the old one needs a new activity to outlive it.
                if let current = activity.content.state.locks.map(\.deadline).max(), latest > current {
                    await activity.end(nil, dismissalPolicy: .immediate)
                    await request(live, latest: latest)
                } else {
                    await activity.update(
                        ActivityContent(
                            state: HealthLockAttributes.ContentState(locks: live),
                            staleDate: latest
                        )
                    )
                }
                for extra in running.dropFirst() {
                    await extra.end(nil, dismissalPolicy: .immediate)
                }
            } else {
                await request(live, latest: latest)
            }
        }
    }

    /// Drop the activity, and with it every lock it was showing.
    ///
    /// Called when the lock is released before its deadline; one that runs out on its own is
    /// dismissed by the policy it was requested with, without the app having to wake up.
    static func end() {
        Task {
            for activity in Activity<HealthLockAttributes>.activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    private static func request(_ locks: [HealthLockAttributes.Lock], latest: Date) async {
        do {
            _ = try Activity.request(
                attributes: HealthLockAttributes(),
                content: ActivityContent(
                    state: HealthLockAttributes.ContentState(locks: locks),
                    staleDate: latest
                ),
                pushType: nil
            )
        } catch {
            // A display, not the lock: the device is already locked by the time this runs, and
            // a user who does not want an island should not be told about a failure to draw one.
        }
    }
}
