import SwiftUI

/// Age and region gate, unchanged in substance from the previous version: the
/// stored status keeps existing users where they were, and the two questions still
/// have to be answered before anything else renders.
enum ComplianceStatus: String {
    case pending
    case allowed
    case blockedRegion
    case blockedAge
}

enum ComplianceGateStore {
    private static let statusKey = "compliance.status"

    static var status: ComplianceStatus {
        get {
            guard let rawValue = UserDefaults.standard.string(forKey: statusKey),
                  let status = ComplianceStatus(rawValue: rawValue) else {
                return .pending
            }
            return status
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: statusKey)
        }
    }
}

/// The first screen of the app, and the only one with nothing behind it.
///
/// Nothing here is a card: this is a single question asked on a plain page, so it gets
/// one centred column, text that wraps at a readable measure, and the question at body
/// size rather than a footnote. The two answers are a filled primary and a bordered
/// secondary, so which one continues is visible without reading either.
struct ComplianceGateView: View {
    /// Called with the answer once both questions are resolved.
    let onResolve: (ComplianceStatus) -> Void

    private enum Step {
        case region
        case age
    }

    @State private var step: Step = .region
    @State private var selectedBirthYear: Int = Calendar.current.component(.year, from: Date()) - 20

    private var currentYear: Int { Calendar.current.component(.year, from: Date()) }

    private var birthYears: [Int] {
        Array(stride(from: currentYear, through: currentYear - 100, by: -1))
    }

    private var isOldEnough: Bool { selectedBirthYear <= currentYear - 20 }

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                VStack(spacing: 12) {
                    Image(systemName: "checkmark.shield")
                        .font(.system(size: 48, weight: .light))
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                    Text("Compliance Check")
                        .font(.title2.weight(.semibold))
                    Text("IQ Tool needs two answers before it can show usage data.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                switch step {
                case .region:
                    regionStep
                case .age:
                    ageStep
                }
            }
            .frame(maxWidth: 420)
            .padding(.horizontal, 24)
            .padding(.vertical, 32)
            .frame(maxWidth: .infinity)
            // Centred when it fits, scrollable when it does not - a first-run screen
            // pinned to the top with 500 points of empty page under it reads as a
            // layout that failed rather than a question waiting for an answer.
            .containerRelativeFrame(.vertical, alignment: .center)
        }
        .background(BackgroundWash())
        .sensoryFeedback(.impact(weight: .light), trigger: step)
    }

    private var regionStep: some View {
        VStack(spacing: 16) {
            Text("Are you currently located within the territory of the Republic of China?")
                .font(.body)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 10) {
                Button {
                    withAnimation(Motion.pop) { step = .age }
                } label: {
                    Text("Yes").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button {
                    onResolve(.blockedRegion)
                } label: {
                    Text("No").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
        }
    }

    private var ageStep: some View {
        VStack(spacing: 16) {
            Text("Select your birth year to confirm you are 20 years of age or older.")
                .font(.body)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Picker("Birth Year", selection: $selectedBirthYear) {
                ForEach(birthYears, id: \.self) { year in
                    Text(verbatim: String(year)).tag(year)
                }
            }
            .pickerStyle(.wheel)
            .frame(height: 130)
            .clipped()

            Button {
                onResolve(isOldEnough ? .allowed : .blockedAge)
            } label: {
                Text("Continue").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!isOldEnough)

            if !isOldEnough {
                Label(
                    "This app contains information about a nicotine product and is not intended for you.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.footnote)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .transition(.opacity.combined(with: .move(edge: .trailing)))
    }
}

struct ComplianceBlockedView: View {
    let status: ComplianceStatus

    private var message: LocalizedStringKey {
        switch status {
        case .blockedRegion:
            "This app is only available within the territory of the Republic of China."
        case .blockedAge, .pending:
            "This app is not available to you based on the answers provided."
        case .allowed:
            ""
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "nosign")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(message)
                .font(.body)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 420)
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(BackgroundWash())
    }
}
