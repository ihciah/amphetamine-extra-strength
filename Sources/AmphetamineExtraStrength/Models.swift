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

enum FocusState: Equatable {
    case on
    case off
    case unavailable(FocusUnavailableReason)

    var label: String {
        switch self {
        case .on:
            return "On"
        case .off:
            return "Off"
        case .unavailable(let reason):
            return reason.label
        }
    }
}

enum FocusUnavailableReason: Equatable {
    /// The build lacks the Communication Notifications entitlement that macOS
    /// requires before it reports Focus status (ad-hoc and source builds).
    case notEntitled
    case permissionRequired
    case permissionDenied
    case restricted
    case statusUnknown

    var label: String {
        switch self {
        case .notEntitled:
            return "Unavailable in this build"
        case .permissionRequired:
            return "Permission required"
        case .permissionDenied:
            return "Permission denied"
        case .restricted:
            return "Restricted"
        case .statusUnknown:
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
    var focus: FocusState = .unavailable(.statusUnknown)
    var speakerOwnership: LevelOwnershipState = .idle
    var launchError: String?
    var brightnessError: String?
    var keyboardBacklightError: String?
    var speakerError: String?
    var isMonitoring = false

    var utilityStatus: String {
        if case .restorePending = brightnessOwnership {
            return "Waiting to restore brightness"
        }
        if case .restorePending = keyboardBacklightOwnership {
            return "Waiting to restore keyboard backlight"
        }
        if case .restorePending = speakerOwnership {
            return "Waiting to restore the built-in speakers"
        }
        if let brightnessError {
            return brightnessError
        }
        if let keyboardBacklightError {
            return keyboardBacklightError
        }
        if let speakerError {
            return speakerError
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

    var hasSpeakersMuted: Bool {
        if case .zeroed = speakerOwnership {
            return true
        }
        return false
    }

    var ownsAnyOutput: Bool {
        brightnessOwnership.isOwned
            || keyboardBacklightOwnership.isOwned
            || speakerOwnership.isOwned
    }

    var firstError: String? {
        launchError ?? brightnessError ?? keyboardBacklightError ?? speakerError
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
