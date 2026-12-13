import Darwin
import Foundation

@main
struct LevelGuardTests {
    private static var failures = 0

    static func main() {
        run(
            "Dimming happens once and never replaces the saved brightness with zero",
            dimsOnceAndNeverReplacesSavedBrightnessWithZero
        )
        run("An existing zero is never claimed", doesNotClaimBrightnessThatWasAlreadyZero)
        run("Brightness restores only once", restoresOnlyOnceWhenConditionsEnd)
        run(
            "A manual adjustment relinquishes ownership and suppresses re-dimming",
            manualAdjustmentRelinquishesOwnershipAndSuppressesRedimming
        )
        run("A failed restore stays pending and retries", failedRestoreRemainsPendingAndRetriesLater)
        run(
            "A crash recovery record is restored before a new dim",
            crashRecoveryRecordIsRestoredBeforeNewDimming
        )
        run(
            "Display and keyboard ownership remain independent",
            displayAndKeyboardOwnershipRemainIndependent
        )
        run(
            "Recovery records written by earlier versions are still honored",
            recoveryStoreReadsRecordsFromEarlierVersions
        )
        run(
            "An exact zero threshold treats any audible level as a manual change",
            exactZeroThresholdTreatsLowLevelsAsManualChanges
        )

        if failures == 0 {
            print("All 9 level guard tests passed.")
        } else {
            fputs("\(failures) level guard test(s) failed.\n", stderr)
            exit(1)
        }
    }

    static func dimsOnceAndNeverReplacesSavedBrightnessWithZero() throws {
        let brightness = MockLevelController(brightness: 0.72)
        let recovery = MockRecoveryStore()
        let guardUnderTest = LevelGuard(
            controller: brightness,
            recoveryStore: recovery,
            resourceName: "test output"
        )

        guardUnderTest.reconcile(shouldZero: true)
        guardUnderTest.reconcile(shouldZero: true)

        try expect(brightness.setRequests == [0], "Expected exactly one zero write")
        try expect(
            abs((recovery.savedLevel ?? 0) - 0.72) < 0.0001,
            "Expected the original brightness to remain saved"
        )
        try expect(
            guardUnderTest.state == .zeroed(savedLevel: 0.72),
            "Expected owned dim state"
        )
    }

    static func doesNotClaimBrightnessThatWasAlreadyZero() throws {
        let brightness = MockLevelController(brightness: 0)
        let recovery = MockRecoveryStore()
        let guardUnderTest = LevelGuard(
            controller: brightness,
            recoveryStore: recovery,
            resourceName: "test output"
        )

        guardUnderTest.reconcile(shouldZero: true)

        try expect(brightness.setRequests.isEmpty, "Expected no brightness write")
        try expect(recovery.savedLevel == nil, "Expected no recovery record")
        try expect(guardUnderTest.state == .idle, "Expected idle state")
    }

    static func restoresOnlyOnceWhenConditionsEnd() throws {
        let brightness = MockLevelController(brightness: 0.61)
        let recovery = MockRecoveryStore()
        let guardUnderTest = LevelGuard(
            controller: brightness,
            recoveryStore: recovery,
            resourceName: "test output"
        )

        guardUnderTest.reconcile(shouldZero: true)
        guardUnderTest.reconcile(shouldZero: false)
        guardUnderTest.reconcile(shouldZero: false)

        try expect(
            brightness.setRequests == [0, 0.61],
            "Expected one dim and one restore write"
        )
        try expect(recovery.savedLevel == nil, "Expected recovery to clear")
        try expect(guardUnderTest.state == .idle, "Expected idle state")
    }

    static func manualAdjustmentRelinquishesOwnershipAndSuppressesRedimming() throws {
        let brightness = MockLevelController(brightness: 0.84)
        let recovery = MockRecoveryStore()
        let guardUnderTest = LevelGuard(
            controller: brightness,
            recoveryStore: recovery,
            resourceName: "test output"
        )

        guardUnderTest.reconcile(shouldZero: true)
        brightness.brightness = 0.33
        guardUnderTest.reconcile(shouldZero: true)
        guardUnderTest.reconcile(shouldZero: true)

        try expect(brightness.setRequests == [0], "Expected no second dim write")
        try expect(
            abs(brightness.brightness - 0.33) < 0.0001,
            "Expected the manual value to remain"
        )
        try expect(recovery.savedLevel == nil, "Expected ownership to clear")
        try expect(
            guardUnderTest.isSuppressedForCurrentConditionCycle,
            "Expected suppression for the current cycle"
        )

        guardUnderTest.reconcile(shouldZero: false)
        try expect(
            !guardUnderTest.isSuppressedForCurrentConditionCycle,
            "Expected suppression to reset"
        )
    }

    static func failedRestoreRemainsPendingAndRetriesLater() throws {
        let brightness = MockLevelController(brightness: 0.45)
        let recovery = MockRecoveryStore()
        let guardUnderTest = LevelGuard(
            controller: brightness,
            recoveryStore: recovery,
            resourceName: "test output"
        )

        guardUnderTest.reconcile(shouldZero: true)
        brightness.nextSetError = .writeFailed(-1)
        guardUnderTest.reconcile(shouldZero: false)

        try expect(
            guardUnderTest.state == .restorePending(savedLevel: 0.45),
            "Expected restore-pending state"
        )
        try expect(
            abs((recovery.savedLevel ?? 0) - 0.45) < 0.0001,
            "Expected recovery record to remain"
        )

        guardUnderTest.reconcile(shouldZero: false)

        try expect(guardUnderTest.state == .idle, "Expected eventual idle state")
        try expect(
            abs(brightness.brightness - 0.45) < 0.0001,
            "Expected eventual restoration"
        )
        try expect(recovery.savedLevel == nil, "Expected recovery to clear")
    }

    static func crashRecoveryRecordIsRestoredBeforeNewDimming() throws {
        let brightness = MockLevelController(brightness: 0)
        let recovery = MockRecoveryStore(savedLevel: 0.69)
        let guardUnderTest = LevelGuard(
            controller: brightness,
            recoveryStore: recovery,
            resourceName: "test output"
        )

        guardUnderTest.reconcile(shouldZero: true)

        try expect(
            brightness.setRequests == [0.69],
            "Expected restoration before any new dim"
        )
        try expect(
            abs(brightness.brightness - 0.69) < 0.0001,
            "Expected the crash recovery value"
        )
        try expect(guardUnderTest.state == .idle, "Expected idle state")
        try expect(recovery.savedLevel == nil, "Expected recovery to clear")
    }

    static func displayAndKeyboardOwnershipRemainIndependent() throws {
        let display = MockLevelController(brightness: 0.76)
        let keyboard = MockLevelController(brightness: 0.42)
        let displayRecovery = MockRecoveryStore()
        let keyboardRecovery = MockRecoveryStore()
        let displayGuard = LevelGuard(
            controller: display,
            recoveryStore: displayRecovery,
            resourceName: "built-in display"
        )
        let keyboardGuard = LevelGuard(
            controller: keyboard,
            recoveryStore: keyboardRecovery,
            resourceName: "built-in keyboard backlight"
        )

        displayGuard.reconcile(shouldZero: true)
        keyboardGuard.reconcile(shouldZero: true)
        keyboard.brightness = 0.21
        keyboardGuard.reconcile(shouldZero: true)
        displayGuard.reconcile(shouldZero: false)
        keyboardGuard.reconcile(shouldZero: false)

        try expect(
            display.setRequests == [0, 0.76],
            "Expected display to dim and restore independently"
        )
        try expect(
            keyboard.setRequests == [0],
            "Expected the keyboard manual override to remain untouched"
        )
        try expect(
            abs(keyboard.brightness - 0.21) < 0.0001,
            "Expected the keyboard manual value to remain"
        )
        try expect(
            displayRecovery.savedLevel == nil
                && keyboardRecovery.savedLevel == nil,
            "Expected both ownership records to clear independently"
        )
    }

    static func recoveryStoreReadsRecordsFromEarlierVersions() throws {
        let suiteName = "LevelGuardTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            throw TestFailure(message: "Could not create a temporary defaults suite")
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(true, forKey: "brightnessRecovery.isOwned")
        defaults.set(Float(0.58), forKey: "brightnessRecovery.savedBrightness")

        let store = UserDefaultsLevelRecoveryStore(
            defaults: defaults,
            keyPrefix: "brightnessRecovery"
        )

        try expect(
            abs((store.savedLevel ?? 0) - 0.58) < 0.0001,
            "Expected the pre-rename recovery record to be read"
        )
    }

    static func exactZeroThresholdTreatsLowLevelsAsManualChanges() throws {
        let speakers = MockLevelController(brightness: 0.5)
        let recovery = MockRecoveryStore()
        let guardUnderTest = LevelGuard(
            controller: speakers,
            recoveryStore: recovery,
            resourceName: "test speakers",
            zeroThreshold: 0
        )

        guardUnderTest.reconcile(shouldZero: true)
        speakers.brightness = 0.01
        guardUnderTest.reconcile(shouldZero: true)
        guardUnderTest.reconcile(shouldZero: false)

        try expect(speakers.setRequests == [0], "Expected no restore over the manual level")
        try expect(
            abs(speakers.brightness - 0.01) < 0.0001,
            "Expected the manual low level to remain"
        )
        try expect(recovery.savedLevel == nil, "Expected ownership to clear")
    }

    private static func run(
        _ name: String,
        _ test: () throws -> Void
    ) {
        do {
            try test()
            print("✓ \(name)")
        } catch {
            failures += 1
            fputs("✗ \(name): \(error)\n", stderr)
        }
    }

    private static func expect(
        _ condition: @autoclosure () -> Bool,
        _ message: String
    ) throws {
        guard condition() else {
            throw TestFailure(message: message)
        }
    }
}

private struct TestFailure: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
}

private final class MockLevelController: LevelControlling {
    var brightness: Float
    var nextReadError: BrightnessControlError?
    var nextSetError: BrightnessControlError?
    private(set) var setRequests: [Float] = []

    init(brightness: Float) {
        self.brightness = brightness
    }

    func currentLevel() throws -> Float {
        if let error = nextReadError {
            nextReadError = nil
            throw error
        }
        return brightness
    }

    func setLevel(_ brightness: Float) throws {
        setRequests.append(brightness)
        if let error = nextSetError {
            nextSetError = nil
            throw error
        }
        self.brightness = brightness
    }
}

private final class MockRecoveryStore: LevelRecoveryStoring {
    private(set) var savedLevel: Float?

    init(savedLevel: Float? = nil) {
        self.savedLevel = savedLevel
    }

    func save(_ brightness: Float) {
        savedLevel = brightness
    }

    func clear() {
        savedLevel = nil
    }
}
