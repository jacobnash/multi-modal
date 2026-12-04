// NOT YET COMPILED, see ios/README.md.

import BayTripGuidance
import BayTripNavigation
import BayTripWearables
import os
import WatchConnectivity

/// Sends what the navigation screen shows to the companion watch app. The phone stays the brain;
/// the watch shows the next turn and taps the wrist.
@MainActor
final class WatchLink: NSObject, WCSessionDelegate {
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "BayTrip", category: "guidance")
    private var lastSent: WatchUpdate?

    override init() {
        super.init()
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    /// Sends the current state. With `prompt`, the watch also taps the wrist for it.
    func send(_ navigation: NavigationModel, prompt: GuidancePrompt? = nil) {
        guard let status = navigation.status else { return }
        let update = WatchUpdate(status: status, prompt: prompt, arrivalText: navigation.arrivalText, symbolName: navigation.symbolName)
        // The screen changes many times a second while riding; the watch only needs what is new.
        guard prompt != nil || update != lastSent else { return }
        lastSent = update
        deliver(update)
    }

    func sendEnded() {
        lastSent = nil
        deliver(.ended)
    }

    private func deliver(_ update: WatchUpdate) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, let data = try? update.encoded() else { return }
        let session = WCSession.default
        if let haptic = update.haptic {
            log.info("watch: \(TurnHaptics.logLine(haptic, promptID: update.promptID), privacy: .public) reachable=\(session.isReachable)")
        }
        if session.isReachable {
            // Straight away while the watch app is in front.
            session.sendMessageData(data, replyHandler: nil) { [log] error in
                log.error("watch message failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        // And as the stored state, which the watch app picks up when it next comes to the front.
        try? session.updateApplicationContext(["update": data])
    }

    // MARK: WCSessionDelegate

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {}
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        // After a switch to another watch.
        session.activate()
    }
}
