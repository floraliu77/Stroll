import Foundation

/// How fast the guide talks: one setting for the whole app, remembered between walks. Changed on
/// the phone's story sheet or the watch (0.75× | 1× | 1.25×, like podcast apps); the phone's
/// player applies it, so recorded clips change speed without changing pitch.
enum GuideSpeed {
    static let key = "guide.speed"
    static let choices: [Double] = [0.75, 1, 1.25]

    static var current: Double {
        let value = UserDefaults.standard.double(forKey: key)
        return choices.contains(value) ? value : 1
    }

    /// "1×", "1.25×"…
    static func label(_ speed: Double) -> String {
        (speed == speed.rounded() ? String(Int(speed)) : String(format: "%g", speed)) + "×"
    }
}
