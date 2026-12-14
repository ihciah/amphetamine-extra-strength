import SwiftUI

struct SettingsView: View {
    @ObservedObject var controller: UtilityController
    @ObservedObject private var settings: SettingsStore

    init(controller: UtilityController) {
        self.controller = controller
        settings = controller.settings
    }

    var body: some View {
        Form {
            Section("Amphetamine") {
                Toggle(
                    "Automatically launch Amphetamine",
                    isOn: $settings.automaticallyLaunchAmphetamine
                )
                Toggle(
                    "Relaunch Amphetamine if it quits",
                    isOn: $settings.relaunchAmphetamine
                )
                .disabled(!settings.automaticallyLaunchAmphetamine)

                LabeledContent("Installation", value: controller.snapshot.installation.label)
                LabeledContent(
                    "Running",
                    value: controller.snapshot.amphetamineRunning ? "Yes" : "No"
                )
                LabeledContent("Session", value: controller.snapshot.session.label)

                HStack {
                    Button("Launch Amphetamine Now") {
                        controller.launchAmphetamineNow()
                    }
                    .disabled(
                        controller.snapshot.installation == .notInstalled
                            || controller.snapshot.amphetamineRunning
                    )

                    sessionAccessButton
                }
            }

            Section("Built-in display and keyboard") {
                Toggle(
                    "Dim the display and keyboard backlight when the lid is closed",
                    isOn: $settings.dimWhenLidClosed
                )
                Toggle(
                    "Require an active Amphetamine session",
                    isOn: $settings.requireActiveSession
                )

                LabeledContent("MacBook lid", value: controller.snapshot.lid.label)
                LabeledContent(
                    "Display brightness",
                    value: percentLabel(controller.snapshot.builtInBrightness)
                )
                LabeledContent(
                    "Dimmed by this utility",
                    value: controller.snapshot.hasDisplayDimmed ? "Yes" : "No"
                )
                if let saved = controller.snapshot.brightnessOwnership.savedLevel {
                    LabeledContent(
                        "Saved display brightness",
                        value: percentLabel(saved)
                    )
                }
                LabeledContent(
                    "Keyboard backlight",
                    value: percentLabel(
                        controller.snapshot.keyboardBacklightBrightness
                    )
                )
                LabeledContent(
                    "Keyboard dimmed by this utility",
                    value: controller.snapshot.hasKeyboardBacklightDimmed ? "Yes" : "No"
                )
                if let saved =
                    controller.snapshot.keyboardBacklightOwnership.savedLevel
                {
                    LabeledContent(
                        "Saved keyboard backlight",
                        value: percentLabel(saved)
                    )
                }

                Button("Restore Display, Keyboard, and Speakers Now") {
                    controller.restoreOutputsNow()
                }
                .disabled(!controller.snapshot.ownsAnyOutput)
            }

            Section("Built-in speakers") {
                Toggle(
                    "Mute the speakers when the lid is closed while a Focus is on",
                    isOn: Binding(
                        get: { settings.muteSpeakersDuringFocus },
                        set: { controller.setMuteSpeakersDuringFocus($0) }
                    )
                )
                Text(
                    "Uses the same lid and Amphetamine conditions as dimming. Any Focus, including Do Not Disturb, counts. The speakers are unmuted at their original volume when the lid opens or the Focus ends. Headphones and other outputs are never changed."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

                LabeledContent("Focus", value: controller.snapshot.focus.label)
                if settings.muteSpeakersDuringFocus {
                    focusAccessHint
                }
                LabeledContent(
                    "Muted by this utility",
                    value: controller.snapshot.hasSpeakersMuted ? "Yes" : "No"
                )
                if let saved = controller.snapshot.speakerOwnership.savedLevel {
                    LabeledContent("Saved volume", value: percentLabel(saved))
                }
            }

            Section("Background operation") {
                Toggle(
                    "Launch the utility when I log in",
                    isOn: Binding(
                        get: {
                            controller.loginItemState == .enabled
                                || controller.loginItemState == .requiresApproval
                        },
                        set: { controller.setLaunchAtLogin($0) }
                    )
                )
                Toggle(
                    "Restore display, keyboard, and speakers when the utility exits",
                    isOn: $settings.restoreBrightnessOnExit
                )
                Toggle("Show the icon in the menu bar", isOn: $settings.showMenuBarIcon)
                if !settings.showMenuBarIcon {
                    Text(
                        "The utility keeps running without an icon. Open it again from Finder, Launchpad, or Spotlight to return to these settings."
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }

                LabeledContent("Launch at login", value: controller.loginItemState.label)
                if controller.loginItemState == .requiresApproval {
                    Button("Open Login Items Settings…") {
                        controller.openLoginItemSettings()
                    }
                }
                if let error = controller.loginItemError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                }
            }

            if let error = controller.snapshot.firstError {
                Section("Needs attention") {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }

            // The menu-bar icon can be hidden, so the window must offer Quit too.
            Section {
                HStack {
                    Spacer()
                    Button("Quit Amphetamine Extra Strength") {
                        controller.requestQuit()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 680)
        .padding()
    }

    @ViewBuilder
    private var focusAccessHint: some View {
        switch controller.snapshot.focus {
        case .unavailable(.permissionRequired):
            Button("Allow Focus Status Access…") {
                controller.requestFocusAccess()
            }
        case .unavailable(.permissionDenied):
            Button("Open Focus Privacy Settings…") {
                controller.openFocusPrivacySettings()
            }
        case .unavailable(.notEntitled):
            Text(
                "macOS reports Focus status only to signed release builds. This build cannot mute the speakers."
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var sessionAccessButton: some View {
        switch controller.snapshot.session {
        case .unavailable(.permissionRequired):
            Button("Allow Session Checking…") {
                controller.requestSessionAccess()
            }
            .help(
                "Allows this utility to ask Amphetamine whether a session is active. It cannot start or stop sessions."
            )
        case .unavailable(.permissionDenied):
            Button("Open Automation Privacy Settings…") {
                controller.openAutomationPrivacySettings()
            }
        default:
            EmptyView()
        }
    }

    private func percentLabel(_ brightness: Float?) -> String {
        guard let brightness else {
            return "Unavailable"
        }
        return "\(Int((brightness * 100).rounded()))%"
    }
}

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    init(controller: UtilityController) {
        let hostingController = NSHostingController(
            rootView: SettingsView(controller: controller)
        )
        let window = NSWindow(contentViewController: hostingController)
        window.title = "Amphetamine Extra Strength Settings"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        showWindow(nil)
        window?.center()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}
