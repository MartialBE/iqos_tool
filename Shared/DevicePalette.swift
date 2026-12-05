import SwiftUI

/// The colour a device keeps everywhere it appears.
///
/// The device list, the chart bars, the picker and the lock island all tint a device by its
/// position, so the palette has to be defined once and seen by both the app and the extension:
/// a device that is orange in the chart cannot be teal on the Lock Screen.
enum DevicePalette {
    static let colors: [Color] = [.orange, .teal, .purple, .green, .blue, .pink]

    /// A colour that survives an index from anywhere, including a negative one.
    static func color(at index: Int) -> Color {
        colors[abs(index) % colors.count]
    }
}
