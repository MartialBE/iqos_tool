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
                // No `.interactive()`: it asks the glass for per-frame feedback, and a
                // device card re-renders on every status change - which the system then
                // reports as "glassEffect() tried to update multiple times per frame".
                state == .on ? .regular.tint(tint.opacity(0.18)) : .regular,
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
            .lineLimit(1)
            Text(value)
                .font(.title3.weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.numericText())
            // Always present, empty or not. A tile without a caption used to be a line
            // shorter than its neighbours, and a caption long enough to wrap used to
            // reflow after the glass behind it had already been sized - so the text
            // hung outside its own tile.
            Text(caption ?? "")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
    }
}

/// A text field that survives both appearances.
///
/// `.roundedBorder` is a flat, near-black box on a dark card - no edge, no fill, and
/// the placeholder is the only thing visible. This draws its own surface instead
/// (opaque in both schemes) and lifts the border while it has focus.
struct FieldSurface: ViewModifier {
    var isFocused: Bool
    var tint: Color = .accentColor

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(OpaqueSurface.field, in: .rect(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(
                        isFocused ? tint.opacity(0.8) : Color.primary.opacity(0.12),
                        lineWidth: isFocused ? 1.5 : 1
                    )
            }
            .animation(.easeOut(duration: 0.15), value: isFocused)
    }
}

extension View {
    func fieldSurface(isFocused: Bool, tint: Color = .accentColor) -> some View {
        modifier(FieldSurface(isFocused: isFocused, tint: tint))
    }
}

/// A short confirmation that something was saved.
///
/// Settings screens write straight to storage, so a save that worked looked exactly
/// like one that did nothing: the value in the field is the same either way. This is
/// the receipt - a check that appears over the field, names what changed, and leaves
/// on its own.
struct SaveConfirmation: Equatable {
    var message: String
    /// Distinguishes two saves of the same text, so the animation runs again.
    var nonce = UUID()

    static func == (lhs: SaveConfirmation, rhs: SaveConfirmation) -> Bool {
        lhs.nonce == rhs.nonce
    }
}

/// The receipt itself: a check and what was stored.
///
/// A row of its own rather than an overlay on the field - a floating pill sits on top
/// of the very text it is confirming, and the field is only 64 points wide for the
/// lock length.
struct SaveReceipt: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "checkmark.circle.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.green)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.green.opacity(0.14), in: .capsule)
            .overlay { Capsule().strokeBorder(.green.opacity(0.35)) }
            .transition(.opacity.combined(with: .move(edge: .top)))
    }
}

/// Opaque backdrops, for the places where a material or a hierarchical style resolved
/// to something invisible (the chart tooltip, the settings fields).
enum OpaqueSurface {
    static var field: Color {
        #if os(iOS)
        Color(uiColor: .secondarySystemGroupedBackground)
        #else
        Color(nsColor: .controlBackgroundColor)
        #endif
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
    /// Stable colour per device, in the order devices appear.
    static func seriesColor(_ index: Int) -> Color {
        let palette: [Color] = [.orange, .teal, .purple, .green, .blue, .pink]
        return palette[abs(index) % palette.count]
    }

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
