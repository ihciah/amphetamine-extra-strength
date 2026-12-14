# Contributing

Thanks for helping improve Amphetamine Extra Strength.

## Development setup

You need macOS 13 or newer and either Xcode or the Apple Command Line Tools.

```sh
git clone https://github.com/eflyn/amphetamine-extra-strength.git
cd amphetamine-extra-strength
./scripts/run-tests.sh
./scripts/build-app.sh
```

The app is intentionally a small Swift package with no third-party runtime
dependencies. Keep changes focused, preserve the built-in-device safety checks,
and add diagnostic logging for new state transitions or hardware interactions.

## Testing changes

Before opening a pull request:

```sh
./scripts/run-tests.sh
swift build
./scripts/build-app.sh
```

Hardware behavior should also be checked on a MacBook. Never test new
brightness-control behavior on a machine you cannot recover directly.

## Pull requests

- Explain the user-visible behavior and failure modes.
- Include tests for state-machine changes.
- Include relevant unified-log excerpts when diagnosing hardware behavior, but
  remove personal or machine-specific information first.
- Do not commit `.build`, `dist`, signing credentials, or provisioning data.

## Releases

Releases are published by the **Release** workflow in one click:

1. Make sure every user-visible change is described under `## [Unreleased]` in
   `CHANGELOG.md`. The workflow refuses to release an empty section.
2. Open **Actions → Release → Run workflow** on `main` and choose `patch`,
   `minor`, or `major`.

The `build` job bumps `CFBundleShortVersionString` and `CFBundleVersion`,
promotes the Unreleased section, and runs the tests. It builds the universal
app, signs it with Developer ID and the hardened runtime (embedding the
provisioning profile), notarizes and staples it, and packages the ZIP and
checksum. Its last step pushes the `Release v<version>` commit and annotated
`v<version>` tag to `main` in a single atomic push. If it fails before that,
nothing on GitHub has changed and you can run the workflow again.

The `publish` job then creates the GitHub release from that tag, attaching the
ZIP and checksum, with the promoted changelog section as the notes. It is
idempotent: if it fails, choose **Re-run failed jobs**.

In the rare case that the `build` job reports it could not verify its push,
check whether the tag exists on the commit named in the error. If it does,
download the run's `release` artifact and publish it by hand:

```sh
gh release create v<version> --repo <owner>/<repository> --verify-tag \
    --title "Amphetamine Extra Strength <version>" \
    --notes-file release-notes.md \
    Amphetamine-Extra-Strength-<version>-macOS.zip \
    Amphetamine-Extra-Strength-<version>-macOS.zip.sha256
```

### One-time signing setup

The workflow reads these repository secrets (**Settings → Secrets and variables
→ Actions**):

| Secret | Contents |
| --- | --- |
| `DEVELOPER_ID_P12_BASE64` | Base64 of a `.p12` export of the **Developer ID Application** certificate and its private key |
| `DEVELOPER_ID_P12_PASSWORD` | Password chosen when exporting the `.p12` |
| `DEVELOPER_ID_PROVISIONING_PROFILE_BASE64` | Base64 of the Developer ID provisioning profile described below |
| `NOTARY_API_KEY` | Contents of the App Store Connect API key file `AuthKey_<key id>.p8` |
| `NOTARY_API_KEY_ID` | The API key's Key ID |
| `NOTARY_API_ISSUER_ID` | The API key's Issuer ID |

1. **Certificate.** Create a Developer ID Application certificate (Xcode →
   Settings → Accounts → Manage Certificates, or the Apple Developer website).
   Export it with its private key from Keychain Access as a `.p12`.
2. **App ID.** In Certificates, Identifiers & Profiles, register an explicit
   App ID whose bundle ID equals `CFBundleIdentifier` in `Config/Info.plist`.
   Enable the **Communication Notifications** capability. macOS reports Focus
   status only to apps with this entitlement.
3. **Provisioning profile.** Create a **Developer ID** distribution profile for
   that App ID and the certificate from step 1, then download it.
4. **Notary key.** In App Store Connect → Users and Access → Integrations →
   App Store Connect API, create a team key with the Developer role and
   download the `.p8` file. You can download it only once.

```sh
gh secret set DEVELOPER_ID_P12_BASE64 < <(base64 -i DeveloperID.p12)
gh secret set DEVELOPER_ID_P12_PASSWORD
gh secret set DEVELOPER_ID_PROVISIONING_PROFILE_BASE64 \
    < <(base64 -i AmphetamineExtraStrength.provisionprofile)
gh secret set NOTARY_API_KEY < AuthKey_XXXXXXXXXX.p8
gh secret set NOTARY_API_KEY_ID
gh secret set NOTARY_API_ISSUER_ID
```

### Signed builds on your own Mac

`build-app.sh` signs ad hoc by default. With a Developer ID identity in your
keychain, the same scripts produce a notarized build:

```sh
CODESIGN_IDENTITY="Developer ID Application: <name> (<team id>)" \
PROVISIONING_PROFILE=path/to/AmphetamineExtraStrength.provisionprofile \
    ./scripts/build-app.sh
NOTARY_API_KEY_PATH=path/to/AuthKey_XXXXXXXXXX.p8 \
NOTARY_API_KEY_ID=XXXXXXXXXX NOTARY_API_ISSUER_ID=<issuer id> \
    ./scripts/notarize-app.sh
./scripts/package-release.sh
```

Never commit certificates, provisioning profiles, or API keys.
