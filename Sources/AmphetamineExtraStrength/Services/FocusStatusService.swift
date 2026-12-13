import Foundation
import Intents
import Security
import os

protocol FocusStatusReading: AnyObject {
    func currentState() -> FocusState
    func requestAccess(completion: @escaping () -> Void)
}

/// Reads whether any Focus (including Do Not Disturb) is on through
/// `INFocusStatusCenter`, the only Focus API macOS offers third-party apps.
/// macOS answers only for builds signed with the Communication Notifications
/// entitlement and after the user grants Focus status access; without the
/// entitlement it silently reports "not focused", so that case is detected up
/// front instead of being mistaken for "off".
final class SystemFocusStatusService: FocusStatusReading {
    static let requiredEntitlement = "com.apple.developer.usernotifications.communication"

    private let isEntitled: Bool
    private var lastState: FocusState?
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.eflyn.AmphetamineExtraStrength",
        category: "focus"
    )

    init() {
        isEntitled = Self.hasEntitlement(Self.requiredEntitlement)
        logger.info(
            "Focus status service initialized; Communication Notifications entitlement present: \(self.isEntitled, privacy: .public)"
        )
    }

    func currentState() -> FocusState {
        let state = readState()
        if state != lastState {
            logger.info("Focus status is now \(state.label, privacy: .public)")
            lastState = state
        }
        return state
    }

    func requestAccess(completion: @escaping () -> Void) {
        guard isEntitled else {
            completion()
            return
        }
        INFocusStatusCenter.default.requestAuthorization { [logger] status in
            logger.info(
                "Focus status authorization request finished with status \(status.rawValue, privacy: .public)"
            )
            DispatchQueue.main.async(execute: completion)
        }
    }

    private func readState() -> FocusState {
        guard isEntitled else {
            return .unavailable(.notEntitled)
        }

        let center = INFocusStatusCenter.default
        switch center.authorizationStatus {
        case .notDetermined:
            return .unavailable(.permissionRequired)
        case .denied:
            return .unavailable(.permissionDenied)
        case .restricted:
            return .unavailable(.restricted)
        case .authorized:
            guard let isFocused = center.focusStatus.isFocused else {
                return .unavailable(.statusUnknown)
            }
            return isFocused ? .on : .off
        @unknown default:
            return .unavailable(.statusUnknown)
        }
    }

    private static func hasEntitlement(_ entitlement: String) -> Bool {
        guard let task = SecTaskCreateFromSelf(nil) else {
            return false
        }
        let value = SecTaskCopyValueForEntitlement(task, entitlement as CFString, nil)
        return (value as? Bool) == true
    }
}
