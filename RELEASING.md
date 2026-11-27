# Releasing a new version

1. Bump the version in ONE place: `static let version` in `Sources/MetanoiaClean/Core/AppConfig.swift`.
   `scripts/build-app.sh` reads it and writes it into Info.plist and the DMG name.
2. Run `swift test` and `scripts/check-strings.sh`.
3. Run `scripts/build-app.sh`. It signs with the "Metanoia Clean Local Signing" identity
   (it falls back to ad-hoc if the certificate is missing; ad-hoc builds will be REJECTED by the updater, so check the log says `Signed with: Metanoia Clean Local Signing`).
   Output: `build/MetanoiaClean-X.Y.Z.dmg`.
4. Create a GitHub release in `juanfraguirao/metanoia-clean`:
   `gh release create vX.Y.Z build/MetanoiaClean-X.Y.Z.dmg --title "Metanoia Clean X.Y.Z" --notes-file notes.md`
   The tag must be `vX.Y.Z` and match `CFBundleShortVersionString`. Notes are markdown and are shown in the update dialog.
5. Optional forced update: add a line `minimum-version: X.Y.Z` to the notes. Installed copies below that version are blocked until they update (the line itself is hidden in the dialog).

Prereleases and drafts are ignored by the updater (`releases/latest`).

## Signing certificate: back it up
The updater only accepts a build whose certificate root has SHA-1 `AppConfig.signingCertificateSHA1`
(the "Metanoia Clean Local Signing" certificate). If you lose that certificate, existing installs
will refuse every future update. Export it from Keychain Access (My Certificates > right-click >
Export, `.p12` with a strong password) and store it somewhere safe. If you ever must change it, ship the
change by a manual download first, because old copies verify against the old hash.
