import Foundation

enum AmphetamineInstallationState: Equatable {
    case installed(URL)
    case notInstalled

    var label: String {
        switch self {
        case .installed:
            return "Installed"
        case .notInstalled:
            return "Not installed"
        }
    }
}

enum AmphetamineSessionState: Equatable {
    case active
    case inactive
    case unavailable(SessionUnavailableReason)
    case notRunning
    case notInstalled

    var label: String {
        switch self {
        case .active:
            return "Active"
        case .inactive:
            return "No active session"
        case .unavailable(let reason):
            return reason.label
        case .notRunning:
            return "Unavailable — Amphetamine is not running"
        case .notInstalled:
            return "Unavailable — Amphetamine is not installed"
        }
    }
}

enum SessionUnavailableReason: Equatable {
    case permissionRequired
    case permissionDenied
    case timedOut
    case error(String)

    var label: String {
        switch self {
        case .permissionRequired:
            return "Permission required"
        case .permissionDenied:
            return "Permission denied"
        case .timedOut:
            return "Unavailable — request timed out"
        case .error:
            return "Unavailable"
        }
    }
}

enum LidState: Equatable {
    case open
    case closed
    case unavailable

    var label: String {
        switch self {
        case .open:
            return "Open"
        case .closed:
            return "Closed"
        case .unavailable:
            return "Unavailable"
        }
    }
}

enum LevelOwnershipState: Equatable {
    case idle
    case zeroed(savedLevel: Float)
    case restorePending(savedLevel: Float)

    var savedLevel: Float? {
        switch self {
        case .idle:
            return nil
        case .zeroed(let saved), .restorePending(let saved):
            return saved
        }
    }

    var isOwned: Bool {
        if case .idle = self {
            return false
        }
        return true
    }
}

struct UtilitySnapshot: Equatable {
    var installation: AmphetamineInstallationState = .notInstalled
    var amphetamineRunning = false
    var session: AmphetamineSessionState = .notInstalled
    var lid: LidState = .unavailable
    var builtInBrightness: Float?
    var brightnessOwnership: LevelOwnershipState = .idle
    var keyboardBacklightBrightness: Float?
    var keyboardBacklightOwnership: LevelOwnershipState = .idle
    var launchError: String?
    var brightnessError: String?
    var keyboardBacklightError: String?
    var isMonitoring = false

    var utilityStatus: String {
        if case .restorePending = brightnessOwnership {
            return "Waiting to restore brightness"
        }
        if case .restorePending = keyboardBacklightOwnership {
            return "Waiting to restore keyboard backlight"
        }
        if let brightnessError {
            return brightnessError
        }
        if let keyboardBacklightError {
            return keyboardBacklightError
        }
        if let launchError {
            return launchError
        }
        return isMonitoring ? "Monitoring" : "Starting"
    }

    var hasDisplayDimmed: Bool {
        if case .zeroed = brightnessOwnership {
            return true
        }
        return false
    }

    var hasKeyboardBacklightDimmed: Bool {
        if case .zeroed = keyboardBacklightOwnership {
            return true
        }
        return false
    }

    var ownsAnyBrightness: Bool {
        brightnessOwnership.isOwned || keyboardBacklightOwnership.isOwned
    }
}

enum RefreshReason: String {
    case startup
    case timer
    case settingsChanged
    case applicationChanged
    case wake
    case screenConfiguration
    case sessionChanged
    case manual
}
