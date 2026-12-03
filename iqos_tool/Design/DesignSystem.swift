import SwiftUI

/// The look of the app: glass cards whose edge says whether a setting is on.
///
/// Edge highlight is the primary on/off signal by design: a filled card would hide
/// the glass, and a coloured control would compete with the tint. On = a tinted,
/// brighter rim; off = a faint white rim; unknown = a neutral rim that never lies
/// about state the app has not read.
enum GlassCardState {
    case on
    case off
    case unknown
}

struct GlassCard<Content: View>: View {
    var state: GlassCardState = .unknown
    var tint: Color = .accentColor
    var padding: CGFloat = 16
    @ViewBuilder var content: Content

    private var cornerRadius: CGFloat { 24 }

    private var rimColor: Color {
        switch state {
        case .on: return tint
        case .off: return .white.opacity(0.12)
        case .unknown: return .white.opacity(0.18)
        }
    }

    private var rimWidth: CGFloat {
        switch state {
        case .on: return 2
        case .off: return 1
        case .unknown: return 1
        }
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(
                state == .on ? .regular.tint(tint.opacity(0.18)).interactive() : .regular,
                in: .rect(cornerRadius: cornerRadius)
            )
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(rimColor, lineWidth: rimWidth)
            }
            .shadow(
                color: state == .on ? tint.opacity(0.25) : .black.opacity(0.06),
                radius: state == .on ? 14 : 8,
                y: state == .on ? 2 : 4
            )
            .animation(.smooth(duration: 0.25), value: state)
    }
}

/// A section heading with an optional trailing control.
struct SectionHeading<Trailing: View>: View {
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
    }
}

extension SectionHeading where Trailing == EmptyView {
    init(_ title: LocalizedStringKey, subtitle: LocalizedStringKey? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// A chip row used for the metric and dimension pickers.
struct ChipPicker<Value: Hashable>: View {
    let options: [Value]
    let title: (Value) -> String
    @Binding var selection: Value

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(options, id: \.self) { option in
                    let isSelected = option == selection
                    Button {
                        withAnimation(.smooth(duration: 0.2)) { selection = option }
                    } label: {
                        Text(title(option))
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .foregroundStyle(isSelected ? Color.white : Color.primary)
                            .glassEffect(
                                isSelected ? .regular.tint(.accentColor).interactive() : .regular,
                                in: .capsule
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 1)
        }
    }
}

/// One number with a caption, used in grids of two or three.
struct MetricTile: View {
    let title: LocalizedStringKey
    let value: String
    var caption: String?
    var icon: String?
    var tint: Color = .accentColor

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(tint)
                }
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.title3.weight(.semibold).monospacedDigit())
                .contentTransition(.numericText())
            if let caption {
                Text(caption)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
    }
}

/// Battery-style ring used on the device card.
struct StatusRing: View {
    let progress: Double
    var tint: Color = .accentColor
    var lineWidth: CGFloat = 6

    var body: some View {
        ZStack {
            Circle()
                .stroke(.white.opacity(0.15), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.smooth(duration: 0.35), value: progress)
        }
    }
}

/// A labelled row for the device information list.
struct InfoRow: View {
    let title: LocalizedStringKey
    let value: String
    var monospaced = false
    var isCopyable = false

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .font(monospaced ? .subheadline.monospaced() : .subheadline)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}

/// Small status pill: connection, lock, pending action.
struct StatusPill: View {
    enum Tone {
        case neutral, success, warning, failure
    }

    let text: LocalizedStringKey
    var systemImage: String?
    var tone: Tone = .neutral

    private var color: Color {
        switch tone {
        case .neutral: return .secondary
        case .success: return .green
        case .warning: return .orange
        case .failure: return .red
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage).font(.caption2)
            }
            Text(text).font(.caption.weight(.medium))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(0.14), in: .capsule)
    }
}

extension Color {
    /// Tint per metric so the charts stay recognisable across screens.
    static func metricTint(_ metric: UsageMetric) -> Color {
        switch metric {
        case .sticks: return .orange
        case .puffs: return .teal
        case .heatingTime: return .purple
        case .spend: return .green
        }
    }
}

#if canImport(UIKit)
import UIKit

/// The share sheet, for anything the app produces: a rendered report image or the
/// diagnostics text.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#endif
