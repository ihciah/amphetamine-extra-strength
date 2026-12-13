import AppKit
import Combine
import Foundation
import os

@MainActor
final class UtilityController: ObservableObject {
    let settings: SettingsStore

    @Published private(set) var snapshot = UtilitySnapshot()
    @Published private(set) var loginItemState: LoginItemState
    @Published private(set) var loginItemError: String?

    var onOpenSettings: (() -> Void)?

    private let amphetamineService: AmphetamineServicing
    private let lidService: LidStateReading
    private let brightnessController: LevelControlling
    private let brightnessGuard: LevelGuard
    private let keyboardBacklightController: LevelControlling
    private let keyboardBacklightGuard: LevelGuard
    private let speakerGuard: LevelGuard
    private let focusService: FocusStatusReading
    private let loginItemService: LoginItemService
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.eflyn.AmphetamineExtraStrength",
        category: "monitor"
    )

    private var timer: Timer?
    private var notificationTokens: [NSObjectProtocol] = []
    private var settingsCancellable: AnyCancellable?
    private var refreshInProgress = false
    private var refreshQueued = false
    private var launchInProgress = false
    private var nextAutomaticLaunchAttempt = Date.distantPast
    private var consecutiveLaunchFailures = 0
    private var consecutiveRunningSamples = 0
    private var consecutiveActiveSessionSamples = 0
    private var hasObservedAmphetamineRunning = false
    private var pendingTermination = false

    init(
        settings: SettingsStore? = nil,
        amphetamineService: AmphetamineServicing = SystemAmphetamineService(),
        lidService: LidStateReading = SystemLidStateService(),
        brightnessController: LevelControlling = SystemBrightnessService(),
        recoveryStore: LevelRecoveryStoring = UserDefaultsLevelRecoveryStore(
            keyPrefix: "brightnessRecovery"
        ),
        keyboardBacklightController: LevelControlling = SystemKeyboardBacklightService(),
        keyboardBacklightRecoveryStore: LevelRecoveryStoring =
            UserDefaultsLevelRecoveryStore(
                keyPrefix: "keyboardBacklightRecovery"
            ),
        speakerController: LevelControlling = SystemSpeakerService(),
        speakerRecoveryStore: LevelRecoveryStoring =
            UserDefaultsLevelRecoveryStore(keyPrefix: "speakerRecovery"),
        focusService: FocusStatusReading = SystemFocusStatusService(),
        loginItemService: LoginItemService? = nil
    ) {
        let resolvedLoginItemService = loginItemService ?? LoginItemService()
        self.settings = settings ?? SettingsStore()
        self.amphetamineService = amphetamineService
        self.lidService = lidService
        self.brightnessController = brightnessController
        self.brightnessGuard = LevelGuard(
            controller: brightnessController,
            recoveryStore: recoveryStore,
            resourceName: "built-in display"
        )
        self.keyboardBacklightController = keyboardBacklightController
        self.keyboardBacklightGuard = LevelGuard(
            controller: keyboardBacklightController,
            recoveryStore: keyboardBacklightRecoveryStore,
            resourceName: "built-in keyboard backlight"
        )
        self.speakerGuard = LevelGuard(
            controller: speakerController,
            recoveryStore: speakerRecoveryStore,
            resourceName: "built-in speakers",
            // Muting reads as exactly 0, so any audible volume is a manual change.
            zeroThreshold: 0
        )
        self.focusService = focusService
        self.loginItemService = resolvedLoginItemService
        self.loginItemState = resolvedLoginItemService.state
    }

    func start() {
        guard timer == nil else {
            return
        }

        logger.info(
            "Starting monitor with auto-launch \(self.settings.automaticallyLaunchAmphetamine, privacy: .public), relaunch \(self.settings.relaunchAmphetamine, privacy: .public), auto-dim \(self.settings.dimWhenLidClosed, privacy: .public), mute speakers during Focus \(self.settings.muteSpeakersDuringFocus, privacy: .public), require active session \(self.settings.requireActiveSession, privacy: .public)"
        )

        installNotifications()
        if settings.launchAtLogin, loginItemService.state == .disabled {
            switch loginItemService.setEnabled(true) {
            case .success(let state):
                loginItemState = state
            case .failure(let error):
                loginItemError =
                    "Launch at login could not be restored: \(error.localizedDescription)"
            }
        }
        settingsCancellable = settings.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async {
                self?.refresh(reason: .settingsChanged)
            }
        }

        // Recover any persisted ownership record before considering a new cycle.
        levelGuards.forEach { $0.reconcile(shouldZero: false) }
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refresh(reason: .timer)
            }
        }
        timer?.tolerance = 0.5
        refresh(reason: .startup)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        settingsCancellable = nil
        notificationTokens.forEach {
            NotificationCenter.default.removeObserver($0)
            NSWorkspace.shared.notificationCenter.removeObserver($0)
        }
        notificationTokens.removeAll()
        snapshot.isMonitoring = false
    }

    func refresh(reason: RefreshReason) {
        if refreshInProgress {
            refreshQueued = true
            return
        }

        refreshInProgress = true
        defer {
            refreshInProgress = false
            if refreshQueued {
                refreshQueued = false
                DispatchQueue.main.async { [weak self] in
                    self?.refresh(reason: .manual)
                }
            }
        }

        let installedURL = amphetamineService.installedApplicationURL()
        let isRunning = installedURL != nil && amphetamineService.isRunning()

        if isRunning {
            hasObservedAmphetamineRunning = true
            consecutiveRunningSamples += 1
            consecutiveLaunchFailures = 0
            snapshot.launchError = nil
        } else {
            consecutiveRunningSamples = 0
        }
        if installedURL == nil {
            snapshot.launchError = nil
        }

        let sessionState: AmphetamineSessionState
        if installedURL == nil {
            sessionState = .notInstalled
            consecutiveActiveSessionSamples = 0
        } else if !isRunning {
            sessionState = .notRunning
            consecutiveActiveSessionSamples = 0
        } else {
            sessionState = amphetamineService.sessionState(
                accessRequested: settings.sessionAccessRequested
            )
            if sessionState == .active {
                consecutiveActiveSessionSamples += 1
            } else {
                consecutiveActiveSessionSamples = 0
            }
        }

        let lidState = lidService.currentLidState()
        maybeLaunchAmphetamine(installedURL: installedURL, isRunning: isRunning)

        let amphetamineMeetsRequirement: Bool
        if settings.requireActiveSession {
            // Two consecutive positive samples prevent a transient application
            // launch or stale Apple event reply from triggering a dim.
            amphetamineMeetsRequirement =
                sessionState == .active && consecutiveActiveSessionSamples >= 2
        } else {
            amphetamineMeetsRequirement =
                isRunning && consecutiveRunningSamples >= 2
        }

        let focusState = focusService.currentState()
        let closedLidConditionsMet =
            !pendingTermination
            && lidState == .closed
            && amphetamineMeetsRequirement
        let shouldDim = closedLidConditionsMet && settings.dimWhenLidClosed
        let shouldMuteSpeakers =
            closedLidConditionsMet
            && settings.muteSpeakersDuringFocus
            && focusState == .on

        brightnessGuard.reconcile(shouldZero: shouldDim)
        keyboardBacklightGuard.reconcile(shouldZero: shouldDim)
        speakerGuard.reconcile(shouldZero: shouldMuteSpeakers)

        var currentBrightness: Float?
        var brightnessReadError: String?
        do {
            currentBrightness = try brightnessController.currentLevel()
        } catch {
            brightnessReadError = error.localizedDescription
        }

        var currentKeyboardBacklightBrightness: Float?
        var keyboardBacklightReadError: String?
        do {
            currentKeyboardBacklightBrightness =
                try keyboardBacklightController.currentLevel()
        } catch {
            keyboardBacklightReadError = error.localizedDescription
        }

        snapshot.installation = installedURL.map {
            AmphetamineInstallationState.installed($0)
        } ?? .notInstalled
        snapshot.amphetamineRunning = isRunning
        snapshot.session = sessionState
        snapshot.lid = lidState
        snapshot.builtInBrightness = currentBrightness
        snapshot.brightnessOwnership = brightnessGuard.state
        snapshot.brightnessError = brightnessGuard.lastError ?? brightnessReadError
        snapshot.keyboardBacklightBrightness = currentKeyboardBacklightBrightness
        snapshot.keyboardBacklightOwnership = keyboardBacklightGuard.state
        snapshot.keyboardBacklightError =
            keyboardBacklightGuard.lastError ?? keyboardBacklightReadError
        snapshot.focus = focusState
        snapshot.speakerOwnership = speakerGuard.state
        snapshot.speakerError = speakerGuard.lastError
        snapshot.isMonitoring = true
        loginItemState = loginItemService.state

        logger.debug(
            "Refresh \(reason.rawValue, privacy: .public): installed \(installedURL != nil, privacy: .public), running \(isRunning, privacy: .public), running samples \(self.consecutiveRunningSamples, privacy: .public), session \(sessionState.label, privacy: .public), active samples \(self.consecutiveActiveSessionSamples, privacy: .public), lid \(lidState.label, privacy: .public), Focus \(focusState.label, privacy: .public), should dim \(shouldDim, privacy: .public), should mute speakers \(shouldMuteSpeakers, privacy: .public), owns display brightness \(self.brightnessGuard.state.isOwned, privacy: .public), owns keyboard backlight \(self.keyboardBacklightGuard.state.isOwned, privacy: .public), owns speakers \(self.speakerGuard.state.isOwned, privacy: .public)"
        )

        if pendingTermination, !ownsAnyLevel {
            logger.info("Pending output restoration completed; terminating normally")
            pendingTermination = false
            stop()
            NSApp.terminate(nil)
        }
    }

    func launchAmphetamineNow() {
        guard !launchInProgress else {
            return
        }
        nextAutomaticLaunchAttempt = .distantPast
        performAmphetamineLaunch(isManual: true)
    }

    func restoreOutputsNow() {
        levelGuards.forEach { $0.restoreNow() }
        refresh(reason: .manual)
    }

    func requestSessionAccess() {
        settings.sessionAccessRequested = true
        refresh(reason: .manual)
    }

    func setMuteSpeakersDuringFocus(_ enabled: Bool) {
        settings.muteSpeakersDuringFocus = enabled
        if enabled, focusService.currentState() == .unavailable(.permissionRequired) {
            requestFocusAccess()
        }
    }

    func requestFocusAccess() {
        focusService.requestAccess { [weak self] in
            self?.refresh(reason: .manual)
        }
    }

    func openFocusPrivacySettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Focus"
        ) else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    func openAutomationPrivacySettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
        ) else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        loginItemError = nil
        switch loginItemService.setEnabled(enabled) {
        case .success(let state):
            settings.launchAtLogin = enabled
            loginItemState = state
            if state == .requiresApproval {
                loginItemError = "Approve launch at login in System Settings."
            }
        case .failure(let error):
            settings.launchAtLogin = loginItemService.state == .enabled
            loginItemState = loginItemService.state
            loginItemError = "Launch at login could not be changed: \(error.localizedDescription)"
        }
    }

    func openLoginItemSettings() {
        loginItemService.openSystemSettings()
    }

    func openSettings() {
        onOpenSettings?()
    }

    func requestQuit() {
        if pendingTermination {
            // A restore can stay pending for a long time (for example while an
            // Intel Mac's speakers are routed to headphones). A second Quit
            // stops waiting; the persisted recovery records are retried on the
            // next launch.
            logger.warning(
                "Quit requested again while output restoration is pending; quitting and leaving recovery records for the next launch"
            )
            stop()
            NSApp.terminate(nil)
            return
        }

        if settings.restoreBrightnessOnExit, ownsAnyLevel {
            levelGuards.forEach { $0.restoreNow() }
            if ownsAnyLevel {
                pendingTermination = true
                snapshot.brightnessOwnership = brightnessGuard.state
                snapshot.keyboardBacklightOwnership = keyboardBacklightGuard.state
                snapshot.speakerOwnership = speakerGuard.state
                snapshot.brightnessError =
                    brightnessGuard.state.isOwned
                    ? "Waiting for the built-in display to restore brightness before quitting; Quit again to skip"
                    : nil
                snapshot.keyboardBacklightError =
                    keyboardBacklightGuard.state.isOwned
                    ? "Waiting for the keyboard backlight to restore before quitting; Quit again to skip"
                    : nil
                snapshot.speakerError =
                    speakerGuard.state.isOwned
                    ? "Waiting for the built-in speakers to restore before quitting; Quit again to skip"
                    : nil
                logger.warning(
                    "Normal quit deferred because output restoration is pending; monitoring will continue"
                )
                return
            }
        }

        stop()
        NSApp.terminate(nil)
    }

    func prepareForSystemTermination() {
        if settings.restoreBrightnessOnExit {
            levelGuards.forEach { $0.restoreNow() }
        }
        stop()
    }

    func completeOnboarding() {
        settings.completedOnboarding = true
    }

    private var levelGuards: [LevelGuard] {
        [brightnessGuard, keyboardBacklightGuard, speakerGuard]
    }

    private var ownsAnyLevel: Bool {
        levelGuards.contains { $0.state.isOwned }
    }

    private func maybeLaunchAmphetamine(installedURL: URL?, isRunning: Bool) {
        guard installedURL != nil, !isRunning, !launchInProgress else {
            return
        }
        guard settings.automaticallyLaunchAmphetamine else {
            return
        }

        let shouldKeepRunning =
            !hasObservedAmphetamineRunning || settings.relaunchAmphetamine
        guard shouldKeepRunning, Date() >= nextAutomaticLaunchAttempt else {
            return
        }

        performAmphetamineLaunch(isManual: false)
    }

    private func performAmphetamineLaunch(isManual: Bool) {
        launchInProgress = true
        let attemptDate = Date()
        nextAutomaticLaunchAttempt = attemptDate.addingTimeInterval(10)
        logger.info(
            "Launching Amphetamine; manual request: \(isManual, privacy: .public), prior consecutive failures: \(self.consecutiveLaunchFailures, privacy: .public)"
        )

        amphetamineService.launch { [weak self] result in
            DispatchQueue.main.async {
                guard let self else {
                    return
                }
                self.launchInProgress = false

                switch result {
                case .success:
                    self.consecutiveLaunchFailures = 0
                    self.snapshot.launchError = nil
                    self.nextAutomaticLaunchAttempt = Date().addingTimeInterval(10)
                    self.logger.info("Amphetamine background launch request succeeded")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                        self?.refresh(reason: .applicationChanged)
                    }
                case .failure(let error):
                    self.consecutiveLaunchFailures += 1
                    let exponent = min(self.consecutiveLaunchFailures - 1, 5)
                    let cooldown = min(120.0, 5.0 * pow(2.0, Double(exponent)))
                    self.nextAutomaticLaunchAttempt = Date().addingTimeInterval(cooldown)
                    self.snapshot.launchError =
                        "Amphetamine could not be launched: \(error.localizedDescription)"
                    self.logger.error(
                        "Amphetamine launch failed; retry cooldown \(cooldown, privacy: .public) seconds: \(error.localizedDescription, privacy: .public)"
                    )
                }
            }
        }
    }

    private func installNotifications() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        let center = NotificationCenter.default

        notificationTokens.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.didLaunchApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                guard let application = notification.userInfo?[
                    NSWorkspace.applicationUserInfoKey
                ] as? NSRunningApplication,
                    application.bundleIdentifier == SystemAmphetamineService.bundleIdentifier
                else {
                    return
                }
                Task { @MainActor in
                    self?.refresh(reason: .applicationChanged)
                }
            }
        )

        notificationTokens.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.didTerminateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                guard let application = notification.userInfo?[
                    NSWorkspace.applicationUserInfoKey
                ] as? NSRunningApplication,
                    application.bundleIdentifier == SystemAmphetamineService.bundleIdentifier
                else {
                    return
                }
                Task { @MainActor in
                    self?.refresh(reason: .applicationChanged)
                }
            }
        )

        let workspaceEvents: [(Notification.Name, RefreshReason)] = [
            (NSWorkspace.didWakeNotification, .wake),
            (NSWorkspace.screensDidWakeNotification, .wake),
            (NSWorkspace.sessionDidBecomeActiveNotification, .sessionChanged),
            (NSWorkspace.sessionDidResignActiveNotification, .sessionChanged)
        ]

        for (name, reason) in workspaceEvents {
            notificationTokens.append(
                workspaceCenter.addObserver(
                    forName: name,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    Task { @MainActor in
                        self?.refresh(reason: reason)
                    }
                }
            )
        }

        notificationTokens.append(
            center.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.refresh(reason: .screenConfiguration)
                }
            }
        )
    }
}
