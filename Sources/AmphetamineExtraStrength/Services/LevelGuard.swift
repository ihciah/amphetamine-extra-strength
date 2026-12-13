import Foundation
import os

/// A hardware output whose level (0...1) the utility can temporarily force to
/// zero, such as display brightness, keyboard backlight, or speaker volume.
protocol LevelControlling: AnyObject {
    func currentLevel() throws -> Float
    func setLevel(_ level: Float) throws
}

protocol LevelRecoveryStoring: AnyObject {
    var savedLevel: Float? { get }
    func save(_ level: Float)
    func clear()
}

final class UserDefaultsLevelRecoveryStore: LevelRecoveryStoring {
    private let defaults: UserDefaults
    private let ownershipKey: String
    private let savedLevelKey: String

    init(defaults: UserDefaults = .standard, keyPrefix: String) {
        self.defaults = defaults
        ownershipKey = "\(keyPrefix).isOwned"
        // The key name predates the generic guard; keep it so recovery records
        // written by earlier versions are still honored after an upgrade.
        savedLevelKey = "\(keyPrefix).savedBrightness"
    }

    var savedLevel: Float? {
        guard defaults.bool(forKey: ownershipKey) else {
            return nil
        }
        return defaults.float(forKey: savedLevelKey)
    }

    func save(_ level: Float) {
        defaults.set(level, forKey: savedLevelKey)
        defaults.set(true, forKey: ownershipKey)
    }

    func clear() {
        defaults.removeObject(forKey: savedLevelKey)
        defaults.removeObject(forKey: ownershipKey)
    }
}

/// Owns one output level while the caller's conditions hold: saves the current
/// level, sets it to zero, and restores it once the conditions end. A nonzero
/// level observed while owned is a manual adjustment and relinquishes
/// ownership. Ownership is persisted first so a crash can be recovered.
final class LevelGuard {
    private let controller: LevelControlling
    private let recoveryStore: LevelRecoveryStoring
    private let logger: Logger
    private let resourceName: String
    private let zeroThreshold: Float

    private(set) var state: LevelOwnershipState
    private(set) var isSuppressedForCurrentConditionCycle = false
    private(set) var lastError: String?

    init(
        controller: LevelControlling,
        recoveryStore: LevelRecoveryStoring,
        resourceName: String,
        // Levels at or below this count as zero. The default absorbs hardware
        // brightness jitter; outputs that report an exact zero can pass 0.
        zeroThreshold: Float = 0.015,
        logger: Logger = Logger(
            subsystem: Bundle.main.bundleIdentifier ?? "com.eflyn.AmphetamineExtraStrength",
            category: "level-guard"
        )
    ) {
        self.controller = controller
        self.recoveryStore = recoveryStore
        self.resourceName = resourceName
        self.zeroThreshold = zeroThreshold
        self.logger = logger

        if let savedLevel = recoveryStore.savedLevel {
            state = .restorePending(savedLevel: savedLevel)
            logger.warning(
                "Found an unfinished \(resourceName, privacy: .public) recovery record for \(savedLevel, privacy: .public); restoration will be attempted before a new zero cycle"
            )
        } else {
            state = .idle
        }
    }

    func reconcile(shouldZero: Bool) {
        lastError = nil

        if !shouldZero {
            isSuppressedForCurrentConditionCycle = false
            restoreIfNeeded(reason: "conditions ended")
            return
        }

        switch state {
        case .zeroed(let savedLevel):
            detectManualOverride(savedLevel: savedLevel)
        case .restorePending:
            // A stale recovery record always wins over a new zero request. This
            // prevents a crash/relaunch from replacing the original level.
            restoreIfNeeded(reason: "unfinished recovery before a new zero cycle")
        case .idle:
            guard !isSuppressedForCurrentConditionCycle else {
                return
            }
            zeroIfPossible()
        }
    }

    func restoreNow() {
        lastError = nil
        isSuppressedForCurrentConditionCycle = true
        restoreIfNeeded(reason: "manual restore")
    }

    private func zeroIfPossible() {
        do {
            let currentLevel = try controller.currentLevel()
            guard currentLevel > zeroThreshold else {
                logger.debug(
                    "\(self.resourceName, privacy: .public) is already at zero; no ownership or recovery record will be created"
                )
                return
            }

            // Persist ownership before changing hardware so a crash between the
            // write and the next monitor cycle can be recovered on next launch.
            recoveryStore.save(currentLevel)
            do {
                try controller.setLevel(0)
                state = .zeroed(savedLevel: currentLevel)
                logger.info(
                    "Set \(self.resourceName, privacy: .public) to zero and saved original level \(currentLevel, privacy: .public)"
                )
            } catch {
                recoveryStore.clear()
                state = .idle
                lastError = error.localizedDescription
                logger.error(
                    "Setting \(self.resourceName, privacy: .public) to zero failed; discarded ownership record: \(error.localizedDescription, privacy: .public)"
                )
            }
        } catch {
            lastError = error.localizedDescription
            logger.error(
                "Cannot save \(self.resourceName, privacy: .public) level before setting it to zero: \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    private func restoreIfNeeded(reason: String) {
        guard let savedLevel = state.savedLevel else {
            return
        }

        do {
            let currentLevel = try controller.currentLevel()
            if currentLevel > zeroThreshold {
                // A user adjustment after our zero write takes precedence. We no
                // longer own the level and must not replace their value.
                recoveryStore.clear()
                state = .idle
                logger.info(
                    "\(self.resourceName, privacy: .public) level is \(currentLevel, privacy: .public), not zero; treating it as a manual adjustment and relinquishing ownership without restoration"
                )
                return
            }

            do {
                try controller.setLevel(savedLevel)
                recoveryStore.clear()
                state = .idle
                logger.info(
                    "Restored \(self.resourceName, privacy: .public) level to \(savedLevel, privacy: .public) after \(reason, privacy: .public)"
                )
            } catch {
                state = .restorePending(savedLevel: savedLevel)
                lastError = "\(resourceName.capitalized) could not be restored; retrying"
                logger.error(
                    "\(self.resourceName, privacy: .public) restoration to \(savedLevel, privacy: .public) failed after \(reason, privacy: .public): \(error.localizedDescription, privacy: .public)"
                )
            }
        } catch {
            state = .restorePending(savedLevel: savedLevel)
            lastError = "\(resourceName.capitalized) restore pending"
            logger.error(
                "\(self.resourceName, privacy: .public) level unavailable while restoring after \(reason, privacy: .public); will retry: \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    private func detectManualOverride(savedLevel: Float) {
        do {
            let currentLevel = try controller.currentLevel()
            guard currentLevel > zeroThreshold else {
                return
            }
            recoveryStore.clear()
            state = .idle
            isSuppressedForCurrentConditionCycle = true
            logger.info(
                "Detected manual \(self.resourceName, privacy: .public) change to \(currentLevel, privacy: .public) while zeroed (saved value \(savedLevel, privacy: .public)); suppressing until conditions reset"
            )
        } catch {
            // The device often disappears temporarily during a clamshell or
            // display reconfiguration. Keep ownership and retry later.
            return
        }
    }
}
