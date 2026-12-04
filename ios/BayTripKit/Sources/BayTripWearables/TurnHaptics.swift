import BayTripGuidance
import Foundation

/// One tap on the wrist.
public enum HapticPulse: String, Equatable, Sendable {
    /// A light single tap.
    case tap
    /// A stronger tap that reads as "pay attention".
    case strong
    case success
}

/// Plays single taps. On the watch this is the Taptic Engine; in tests and on a simulated watch
/// (which can not buzz) it is a recorder or the log.
public protocol HapticPlayer: Sendable {
    func play(_ pulse: HapticPulse)
}

/// The tap patterns for navigation, told apart without looking:
/// - left: three quick pairs (tap-tap, tap-tap, tap-tap)
/// - right: a steady run of six taps
/// - straight on: one strong tap
/// - attention (board, your stop is next, off the route): two strong taps
/// - arrived: the success tap
public struct TurnHaptics: Sendable {
    public struct Step: Equatable, Sendable {
        public let pulse: HapticPulse
        /// Seconds to wait before this tap.
        public let delay: TimeInterval
    }

    public static func pattern(for haptic: WristHaptic) -> [Step] {
        switch haptic {
        case .left:
            return [0, 0.15, 0.45, 0.15, 0.45, 0.15].map { Step(pulse: .tap, delay: $0) }
        case .right:
            return [0, 0.3, 0.3, 0.3, 0.3, 0.3].map { Step(pulse: .tap, delay: $0) }
        case .straight:
            return [Step(pulse: .strong, delay: 0)]
        case .attention:
            return [Step(pulse: .strong, delay: 0), Step(pulse: .strong, delay: 0.4)]
        case .success:
            return [Step(pulse: .success, delay: 0)]
        }
    }

    private let player: HapticPlayer
    /// Called once per pattern, before it plays: the place to log it.
    private let onPlay: (@Sendable (WristHaptic, String?) -> Void)?

    public init(player: HapticPlayer, onPlay: (@Sendable (WristHaptic, String?) -> Void)? = nil) {
        self.player = player
        self.onPlay = onPlay
    }

    /// Plays the pattern for a haptic. `promptID` says which announcement it belongs to.
    public func play(_ haptic: WristHaptic, promptID: String? = nil) async {
        onPlay?(haptic, promptID)
        for step in TurnHaptics.pattern(for: haptic) {
            if step.delay > 0 {
                do {
                    try await Task.sleep(for: .milliseconds(Int(step.delay * 1000)))
                } catch {
                    // Cancelled: a newer announcement takes over.
                    return
                }
            }
            player.play(step.pulse)
        }
    }

    /// "haptic left prompt=leg0-m1-approach": the line that is logged for every pattern.
    public static func logLine(_ haptic: WristHaptic, promptID: String?) -> String {
        "haptic \(haptic.rawValue) prompt=\(promptID ?? "-")"
    }
}
