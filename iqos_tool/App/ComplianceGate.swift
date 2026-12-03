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
            VStack(spacing: 20) {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.shield")
                        .font(.system(size: 44, weight: .light))
                        .foregroundStyle(.tint)
                    Text("Compliance Check")
                        .font(.title2.weight(.semibold))
                    Text("IQ Tool needs two answers before it can show usage data.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 24)

                switch step {
                case .region:
                    regionStep
                case .age:
                    ageStep
                }
            }
            .padding(20)
        }
        .background(.clear)
    }

    private var regionStep: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                Text("Are you currently located within the territory of the Republic of China?")
                    .font(.subheadline)
                HStack(spacing: 10) {
                    Button("Yes") { step = .age }
                        .buttonStyle(.glassProminent)
                        .controlSize(.large)
                    Button("No") { onResolve(.blockedRegion) }
                        .buttonStyle(.glass)
                        .controlSize(.large)
                }
            }
        }
    }

    private var ageStep: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                Text("Select your birth year to confirm you are 20 years of age or older.")
                    .font(.subheadline)
                Picker("Birth Year", selection: $selectedBirthYear) {
                    ForEach(birthYears, id: \.self) { year in
                        Text(verbatim: String(year)).tag(year)
                    }
                }
                .pickerStyle(.wheel)
                .frame(height: 140)

                Button {
                    onResolve(isOldEnough ? .allowed : .blockedAge)
                } label: {
                    Text("Continue").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .disabled(!isOldEnough)

                if !isOldEnough {
                    Text("This app contains information about a nicotine product and is not intended for you.")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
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
        VStack(spacing: 16) {
            Image(systemName: "nosign")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.secondary)
            Text(message)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .padding(28)
    }
}
