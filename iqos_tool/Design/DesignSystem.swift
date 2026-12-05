import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

/// The adaptive colours the surfaces are built from.
///
/// Written out here rather than as `Palette.separator` at each call site: the shorthand
/// needs a contextual type to resolve, and `Color(uiColor:)` on the semantic
/// `UIColor`s is the only form that follows the appearance *and* the increased-contrast
/// setting.
enum Palette {
    /// A card's own surface, over the grouped background behind it.
    static var grouped: Color {
        #if canImport(UIKit)
        Color(uiColor: .secondarySystemGroupedBackground)
        #else
        Color(nsColor: .controlBackgroundColor)
        #endif
    }

    /// A tile or field inside a card: one step lighter than the card in dark mode, one
    /// step darker in light mode, because both are the "recessed" direction there.
    static var tile: Color {
        #if canImport(UIKit)
        Color(uiColor: .tertiarySystemGroupedBackground)
        #else
        Color(nsColor: .windowBackgroundColor)
        #endif
    }

    /// The page behind the cards. Grouped screens sit on this; an ungrouped one would
    /// leave a card on the plain background with no edge to read it against.
    static var screen: Color {
        #if canImport(UIKit)
        Color(uiColor: .systemGroupedBackground)
        #else
        Color(nsColor: .windowBackgroundColor)
        #endif
    }

    /// A hairline that adapts, for card rims and the ring track.
    static var separator: Color {
        #if canImport(UIKit)
        Color(uiColor: .separator)
        #else
        Color(nsColor: .separatorColor)
        #endif
    }
}

/// The app's one card surface: a pane of glass whose edge says what state it is in.
///
/// One layer of glass per screen region. Glass earns its name by refracting what is
/// behind it, so the page carries a soft tinted wash to refract and the card stays a
/// single pane - what made the old cards unreadable was a glass tile *inside* a glass
/// card, which stacks two light surfaces and leaves the text nothing to sit on.
///
/// State is carried by the tint in the glass, a brighter rim, and a coloured shadow that
/// lifts the card off the page: on = the setting is live, off = a neutral pane, unknown
/// = a neutral pane that never claims either.
enum CardState {
    /// The setting is on, or the device is reachable.
    case on
    /// The setting is off, or the device is out of range.
    case off
    /// Nothing has been read yet. Never dressed up as either of the other two.
    case unknown
}

struct Card<Content: View>: View {
    var state: CardState = .unknown
    var tint: Color = .accentColor
    var padding: CGFloat = Metric.cardPadding
    @ViewBuilder var content: Content

    private var isOn: Bool { state == .on }

    private var rimColor: Color {
        isOn ? tint.opacity(0.70) : Color.white.opacity(0.16)
    }

    private var rimWidth: CGFloat { isOn ? 1.5 : 1 }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(
                // No `.interactive()`: it asks the glass for per-frame feedback, and a
                // device card re-renders on every status change - which the system then
                // reports as "glassEffect() tried to update multiple times per frame".
                isOn ? .regular.tint(tint.opacity(0.20)) : .regular,
                in: .rect(cornerRadius: Metric.cardRadius)
            )
            .overlay {
                RoundedRectangle(cornerRadius: Metric.cardRadius, style: .continuous)
                    .strokeBorder(rimColor, lineWidth: rimWidth)
            }
            .shadow(
                color: isOn ? tint.opacity(0.30) : .black.opacity(0.10),
                radius: isOn ? 16 : 10,
                y: isOn ? 2 : 4
            )
            .animation(Motion.settle, value: state)
    }
}

/// What the glass has to refract.
///
/// A flat background makes a pane of glass read as a slightly dirty rectangle: the
/// material has nothing to pick up. Three very soft colour fields, one per metric tint,
/// give it depth without becoming decoration of their own - they are felt, not read.
struct BackgroundWash: View {
    @Environment(\.colorScheme) private var colorScheme

    private var strength: Double { colorScheme == .dark ? 1 : 0.6 }

    var body: some View {
        ZStack {
            Palette.screen
            GeometryReader { geometry in
                let width = geometry.size.width
                ZStack {
                    RadialGradient(
                        colors: [Color.metricTint(.sticks).opacity(0.30 * strength), .clear],
                        center: .topLeading,
                        startRadius: 0,
                        endRadius: width * 1.15
                    )
                    RadialGradient(
                        colors: [Color.accentColor.opacity(0.20 * strength), .clear],
                        center: .topTrailing,
                        startRadius: 0,
                        endRadius: width * 0.95
                    )
                    RadialGradient(
                        colors: [Color.metricTint(.puffs).opacity(0.18 * strength), .clear],
                        center: .bottomTrailing,
                        startRadius: 0,
                        endRadius: width * 1.05
                    )
                }
            }
        }
        .ignoresSafeArea()
    }
}

/// The spacing and shape scale. Every value the UI uses comes from here, so a card, a
/// tile and a section gap are the same distances everywhere instead of per-call-site
/// guesses.
enum Metric {
    static let cardRadius: CGFloat = 20
    static let tileRadius: CGFloat = 14
    static let cardPadding: CGFloat = 16
    static let tilePadding: CGFloat = 12
    /// Gap between cards in a scrolling list.
    static let stackSpacing: CGFloat = 12
    /// Gap between rows inside a card.
    static let rowSpacing: CGFloat = 10
    /// Gap between tiles laid out side by side.
    static let tileSpacing: CGFloat = 8
    /// Screen margins.
    static let screenPadding: CGFloat = 16
}

/// The app's motion, as two springs and a roll.
///
/// A duration is the wrong control for a phone: it cannot be interrupted, and it makes
/// every change feel prescribed rather than physical. These are springs, described the
/// way Apple describes them - a *response* (how quickly the value reaches the target)
/// and a *damping fraction* (whether it overshoots on the way).
///
/// Overshoot is reserved for changes the user's own finger caused: a tap that commits,
/// a value landing. Anything the app does on its own - a status arriving, a card
/// changing state - settles without bounce, because nothing physical preceded it.
enum Motion {
    /// A state change the app caused. Critically damped: no overshoot.
    static let settle = Animation.spring(response: 0.36, dampingFraction: 1)

    /// A change the user committed. Slight overshoot, so the commit lands.
    static let pop = Animation.spring(response: 0.30, dampingFraction: 0.72)

    /// Touch-down and touch-up. Short and nearly damped, so it reads as contact.
    static let press = Animation.spring(response: 0.22, dampingFraction: 0.9)

    /// Digits replacing digits. Snappier than a spring needs to be, because the number
    /// underneath is what changed and the eye is already there.
    static let roll = Animation.snappy(duration: 0.28, extraBounce: 0.05)
}

/// A section heading with an optional subtitle and trailing control.
struct SectionHeading<Trailing: View>: View {
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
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

/// One figure with a label.
///
/// Two surfaces, because a tile appears in two places: standing on the page next to its
/// neighbours (a pane of glass, like the cards) or inside a card (a tinted well, never a
/// second pane - glass inside glass is what makes text impossible to read).
struct MetricTile: View {
    enum Surface {
        /// On the page, beside other tiles. Glass.
        case glass
        /// Inside a card. A tinted well.
        case inset
    }

    let title: LocalizedStringKey
    let value: String
    var caption: String?
    var icon: String?
    var tint: Color = .accentColor
    var surface: Surface = .glass

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                if let icon {
                    Image(systemName: icon)
                        .font(.caption)
                        .foregroundStyle(tint)
                }
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Text(value)
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.numericText())
                .animation(Motion.roll, value: value)
            // Always present, empty or not. A tile without a caption used to be a line
            // shorter than its neighbours, and a caption long enough to wrap used to
            // reflow after the surface behind it had already been sized - so the text
            // hung outside its own tile.
            Text(caption ?? "")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Metric.tilePadding)
        .modifier(TileSurface(surface: surface, tint: tint))
    }
}

private struct TileSurface: ViewModifier {
    let surface: MetricTile.Surface
    let tint: Color

    func body(content: Content) -> some View {
        switch surface {
        case .glass:
            content.glassEffect(.regular, in: .rect(cornerRadius: Metric.tileRadius))
        case .inset:
            content.background(tint.opacity(0.12), in: .rect(cornerRadius: Metric.tileRadius))
                .overlay {
                    RoundedRectangle(cornerRadius: Metric.tileRadius)
                        .strokeBorder(tint.opacity(0.22))
                }
        }
    }
}

/// A row that can be tapped, with the press feedback SwiftUI only gives a button.
struct TappableRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == TappableRowStyle {
    /// For navigation rows and cards that are buttons. Presses on touch-down, so the
    /// first frame of the interaction is already visible.
    static var tappableRow: TappableRowStyle { TappableRowStyle() }
}

/// A text field surface that survives both appearances.
///
/// `.roundedBorder` is a flat, near-black box in the field's context - no edge, no
/// fill, and the placeholder is the only thing visible. This draws its own surface
/// instead and lifts the border while it has focus.
struct FieldSurface: ViewModifier {
    var isFocused: Bool
    var tint: Color = .accentColor

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Palette.tile, in: .rect(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(
                        isFocused ? tint : Palette.separator,
                        lineWidth: isFocused ? 1.5 : 1
                    )
            }
            .animation(Motion.settle, value: isFocused)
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
/// the receipt - a check that appears, names what changed, and leaves on its own.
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
            .transition(.opacity.combined(with: .move(edge: .top)))
    }
}

/// Battery-style ring used on the device card.
///
/// The diameter and stroke scale with the text size, so the number inside the ring
/// stays inside it when the reader asks for larger type.
struct StatusRing: View {
    let progress: Double
    var tint: Color = .accentColor
    var diameter: CGFloat = 44
    var lineWidth: CGFloat = 5

    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    var body: some View {
        ZStack {
            Circle()
                .stroke(Palette.separator, lineWidth: lineWidth * scale)
            Circle()
                .trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth * scale, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(Motion.pop, value: progress)
        }
        .frame(width: diameter * scale, height: diameter * scale)
    }
}

/// A labelled row for the device information list.
///
/// The value truncates in the middle rather than the tail: a serial number and a
/// firmware build differ in their middle, so a tail-truncated string hides exactly the
/// part that tells two of them apart.
struct InfoRow: View {
    let title: LocalizedStringKey
    let value: String
    var monospaced = false
    var isCopyable = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(monospaced ? .subheadline.monospaced() : .subheadline)
                .multilineTextAlignment(.trailing)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }
}

/// Small status pill: connection, lock, pending action.
struct StatusPill: View {
    enum Tone {
        case neutral, success, warning, failure

        var color: Color {
            switch self {
            case .neutral: return .secondary
            case .success: return .green
            case .warning: return .orange
            case .failure: return .red
            }
        }
    }

    let text: LocalizedStringKey
    var systemImage: String?
    var tone: Tone = .neutral

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage).font(.caption2)
            }
            Text(text).font(.caption.weight(.medium))
        }
        .foregroundStyle(tone.color)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(tone.color.opacity(0.14), in: .capsule)
    }
}

extension Color {
    /// Stable colour per device, in the order devices appear.
    static func seriesColor(_ index: Int) -> Color {
        // One palette, defined in `Shared/` so the lock island cannot disagree with the chart.
        DevicePalette.color(at: index)
    }

    /// Tint per metric so the charts stay recognisable across screens.
    ///
    /// This is the definition; `Color.metric(_:)` and `metricTint(_:)` in the chart and
    /// heat-map files used to be two names for the same switch, so a metric tint change
    /// had to be made in two places or the bars and the heat map disagreed.
    static func metricTint(_ metric: UsageMetric) -> Color {
        switch metric {
        case .sticks: return .orange
        case .puffs: return .teal
        case .heatingTime: return .purple
        case .spend: return .green
        }
    }
}


/// How a log line's kind reads: one tint and one symbol, in one place.
///
/// The device card and the log screen draw the same four kinds, and two copies of this
/// switch would drift apart the first time a colour was adjusted.
extension DeviceManager.LogEntry.Kind {
    var tint: Color {
        switch self {
        case .info: return .secondary
        case .success: return .green
        case .warning: return .orange
        case .failure: return .red
        }
    }

    var symbol: String {
        switch self {
        case .info: return "info.circle"
        case .success: return "checkmark.circle"
        case .warning: return "exclamationmark.triangle"
        case .failure: return "xmark.octagon"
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
