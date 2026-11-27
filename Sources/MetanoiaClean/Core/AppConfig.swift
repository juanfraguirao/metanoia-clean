import Foundation

enum AppConfig {
    static let appName = "Metanoia Clean"
    // Single source of truth for the version: scripts/build-app.sh reads this line.
    static let version = "0.9.2"
    /// Release channel shown next to the version (empty string hides it).
    static let channel = "Beta"
    /// "v0.9.0 · Beta" — shown in the sidebar corner, About and Settings.
    static var versionLabel: String { channel.isEmpty ? "v\(version)" : "v\(version) · \(channel)" }
    static let bundleIdentifier = "com.studiometanoia.clean"
    /// SHA-1 of the root certificate ("Metanoia Clean Local Signing") that every update must be signed with.
    static let signingCertificateSHA1 = "8410cb437393361dc2f3346c9eeb71dbb45f4467"
    /// GitHub repo that hosts the releases used by the in-app updater.
    static let releasesAPIURL = "https://api.github.com/repos/juanfraguirao/metanoia-clean/releases/latest"
    static let studioURL = "https://juanfragh.com/studiometanoia"
    static let repoURL = "https://github.com/juanfraguirao/metanoia-clean"
    /// Set to a URL string to show the "Donate" button; nil hides it everywhere.
    static let donateURL: String? = "https://link.mercadopago.com.mx/metanoiastudio"
}
