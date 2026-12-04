import Foundation

/// The app-group defaults suite, resolved once.
///
/// A sideloaded build is re-signed without the `application-groups` entitlement, so
/// every lookup of the container logs `client is not entitled` - the log had fourteen
/// of them in five seconds while a read pass was saving. Resolving once keeps the
/// behaviour identical (writes still land in the app's own container) and turns the
/// flood into a single line at launch.
enum SharedDefaults {
    static let appGroupIdentifier = "group.iqos-tool.iqos-tool"

    static let shared: UserDefaults = {
        UserDefaults(suiteName: appGroupIdentifier) ?? .standard
    }()
}
