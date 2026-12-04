// NOT YET COMPILED: written without Xcode, like the first version of the phone app.
// The tap patterns, the message format and which prompt gets which taps are in the
// BayTripKit package and tested there (BayTripWearables).

import BayTripGuidance
import BayTripWearables
import os
import SwiftUI
import WatchConnectivity
import WatchKit

@main
struct BayTripWatchApp: App {
    @State private var model = WatchNavigationModel()

    var body: some Scene {
        WindowGroup {
            WatchNavigationView(model: model)
        }
    }
}

/// Taps the wrist with the Taptic Engine. A simulated watch can not buzz; there the log is the evidence.
struct WatchHapticPlayer: HapticPlayer {
    func play(_ pulse: HapticPulse) {
        let type: WKHapticType
        switch pulse {
        case .tap: type = .click
        case .strong: type = .notification
        case .success: type = .success
        }
        Task { @MainActor in
            WKInterfaceDevice.current().play(type)
        }
    }
}

/// What the watch shows: the latest update from the phone, which stays the brain.
@MainActor
@Observable
final class WatchNavigationModel: NSObject, WCSessionDelegate {
    private(set) var update: WatchUpdate?
    private(set) var isPhoneReachable = false

    @ObservationIgnored private let haptics: TurnHaptics
    @ObservationIgnored private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "BayTripWatch", category: "guidance")
    @ObservationIgnored private var playing: Task<Void, Never>?
    @ObservationIgnored private var lastPromptID: String?

    override init() {
        // Every pattern is logged, so a replayed ride can be checked on a simulated watch:
        //   log stream --predicate 'category == "guidance"'
        let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "BayTripWatch", category: "guidance")
        haptics = TurnHaptics(player: WatchHapticPlayer()) { haptic, promptID in
            log.notice("\(TurnHaptics.logLine(haptic, promptID: promptID), privacy: .public)")
        }
        super.init()
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    var isNavigating: Bool { update?.isNavigating ?? false }

    /// Name of an SF Symbol for the arrow.
    var symbolName: String {
        if let name = update?.symbolName { return name }
        switch update?.side {
        case .left: return "arrow.turn.up.left"
        case .right: return "arrow.turn.up.right"
        case .straight: return "arrow.up"
        case .uTurn: return "arrow.uturn.down"
        default: return "arrow.triangle.turn.up.right.circle"
        }
    }

    private func receive(_ data: Data) {
        guard let new = try? WatchUpdate(data: data) else {
            log.error("watch app: an update could not be read (\(data.count) bytes)")
            return
        }
        update = new
        // The same announcement can arrive twice (as a message and as the stored state); it taps once.
        guard let haptic = new.haptic, new.promptID != lastPromptID || new.promptID == nil else { return }
        lastPromptID = new.promptID
        playing?.cancel()
        playing = Task { await haptics.play(haptic, promptID: new.promptID) }
    }

    // MARK: WCSessionDelegate

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let reachable = session.isReachable
        let stored = session.receivedApplicationContext["update"] as? Data
        let line = "watch app: activation=\(activationState.rawValue) companionInstalled=\(session.isCompanionAppInstalled) reachable=\(reachable) storedUpdate=\(stored != nil) error=\(error?.localizedDescription ?? "none")"
        Task { @MainActor in
            self.log.notice("\(line, privacy: .public)")
            self.isPhoneReachable = reachable
            if let stored { self.receive(stored) }
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Task { @MainActor in self.isPhoneReachable = reachable }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessageData messageData: Data) {
        Task { @MainActor in self.receive(messageData) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let data = applicationContext["update"] as? Data else { return }
        Task { @MainActor in self.receive(data) }
    }
}

/// The next turn at a glance: arrow, distance, instruction, arrival.
struct WatchNavigationView: View {
    let model: WatchNavigationModel

    var body: some View {
        if let update = model.update, update.isNavigating {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: model.symbolName)
                        .font(.system(size: 40, weight: .bold))
                        .foregroundStyle(.green)
                        .accessibilityHidden(true)
                    if !update.detail.isEmpty {
                        Text(update.detail)
                            .font(.system(.title2, design: .rounded).weight(.bold))
                            .minimumScaleFactor(0.5)
                            .lineLimit(2)
                    }
                }
                Text(update.headline)
                    .font(.headline)
                    .lineLimit(3)
                    .minimumScaleFactor(0.7)
                    .accessibilityIdentifier("watch-instruction")
                if let arrival = update.arrivalText {
                    Text(arrival)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if let reason = update.pausedReason {
                    Text(reason)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 4)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "bicycle")
                    .font(.largeTitle)
                    .foregroundStyle(.green)
                Text("Start a trip on your iPhone")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
