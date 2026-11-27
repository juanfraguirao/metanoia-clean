# Metanoia Clean — Architecture

SwiftPM executable (`MetanoiaClean`), macOS 14+, Swift language mode 5, dark only, not sandboxed.
`swift build` · `swift test` · `scripts/build-app.sh` (universal .app + DMG) · `scripts/check-strings.sh` (en/es key parity).

## Layout
`Sources/MetanoiaClean/{App,Core,DesignSystem,Features/<Module>,Resources}`. Each sidebar module is ONE folder under
`Features/`; unfinished ones are placeholder files (`LargeFilesView`, `SpaceLensView`, `DuplicatesView`, `UninstallerView`,
`LoginItemsView`, `PrivacyView`, `MaintenanceView`, `MonitorView`): replace the file contents, keep the type name and a no-arg init.
Add more files in the same folder as needed. `RootView` already routes to them.

## Rules for modules
- Strings: `L("key")` / `L("key", args)`; add the key to BOTH `Resources/en.lproj` and `es.lproj` (Mexican Spanish, "tú"). Run `scripts/check-strings.sh`.
- Deleting: ONLY via `Cleaner().clean(items)` (moves to Trash, passes `SafetyPolicy`). Never `rm`/`removeItem` (sole exception: `TrashService.emptyTrash`).
- Heavy work off the main thread (`async` nonisolated functions, `Task.isCancelled` checks). State in an `@MainActor ObservableObject` model; shared models are injected as environment objects in `MetanoiaCleanApp`.
- Navigation: `@EnvironmentObject Router` (`router.selection = .trash`). No animation on sidebar navigation (`RootView` uses `.transaction(value: router.selection)`; entrance animations inside sections still run).
- Feature state survives navigation: `LargeFilesModel`, `DuplicatesModel`, `SpaceLensModel`, `UninstallerModel`, `PrivacyModel` (plus the junk/trash/smart models) are created once in `MetanoiaCleanApp` and injected as `@EnvironmentObject`; views must NOT create them with `@StateObject`.
- Single main window: `Window(AppConfig.appName, id: "main")`. To show it use `@Environment(\.openWindow)` → `openWindow(id: "main")` + `NSApp.activate()`. Dark appearance is forced app-wide via `NSApp.appearance` (no `.preferredColorScheme` needed).
- Scans have ONE owner (the model): starting a scan cancels the previous one and bumps a `generation` token; stale tasks must check it before writing state (see `SystemJunkModel`).
- Plurals: count strings go in `Resources/<lang>.lproj/Localizable.stringsdict` (`%#@count@`, one/other), not in `.strings`. `L("key", n)` resolves them. `scripts/check-strings.sh` checks key parity (including stringsdict) and that `%` specifiers match between en and es.
- Motion: everything lives in `DesignSystem/Motion.swift` (+ `Animation.mcOut` / `PressableButtonStyle` in `Theme.swift`). Ask "how often is this seen?": nothing animates on sidebar/keyboard actions; delight is for scan start, results, done, empty states. Strong ease-out `mcOut` for enter/feedback, `mcInOut` for on-screen movement, `mcSpring`/`mcSpringQuick` for interruptible morphs, linear only for progress. Only transform/opacity/blur<=8; always respect `accessibilityReduceMotion` (fades stay, movement/scale/loops go).
  - Entrances: `.mcEnter(index:animate:)` (cards, scale 0.95) and `.mcReveal(index:animate:)` (headers/bars, 8pt rise) with `Stagger.delay(i)` (non-uniform, capped at 8 slots). Pass `animate: !model.entranceDone` so they play only on the first appearance of results (models: SmartScan, SystemJunk, LargeFiles, Duplicates, Privacy, Uninstaller).
  - Numbers: `CountingSizeText` (0 -> value, 0.9 s; `countUp:false`, `delay:`, `memoryKey:` to avoid replays), `CountingNumberText`, `SectionHeader(highlightBytes:countUp:countKey:)`; live totals use `SizeText(animated: true)` / `.mcNumeric(value)` (numericText, 0.25 s; no chart animation).
  - Loops only while active: `BreathingGlow` (idle hero), `ProgressRing(active: true)` (scanning sweep + pulse), both paused when the window is inactive or Reduce Motion is on. `BlurFadeText` for step labels.
  - Done: `DrawCheck` (stroke draw + gold ring burst + <=14-dot particle burst that removes itself); `CleanResultView` uses it.
  - Small pieces: `GlassCard(hoverLift: true)` / `.mcHoverLift`, `.mcDisclosureItem(index:)` (first 8 rows only), `.mcSheetIn()` (ConfirmSheet), `.mcFloatIn()` (EmptyState icon), `.mcBeat(trigger:)` (Donate heart), `.mcPanelIn(index:)` (menu bar panel).
  - Toasts: `ToastCenter` (`.mcToastHost()` installed in `RootView`); call `ToastCenter.post(msg)`, `.pathCopied()`, `.settingsOpened()`, `.movedToTrash(n)` from anywhere. Use it for every Copy Path action.

## Core API
```swift
func L(_ key: String, _ args: CVarArg...) -> String
enum AppConfig { appName, version, studioURL, repoURL, donateURL: String? }

struct ScanItem { url, size: Int64, isSelected, kind: ScanItemKind, name, note: String?, ownerBundleID: String? }
struct ScanCategory { id, titleKey, subtitleKey, icon, items, defaultSelected; totalSize, selectedItems, selectedSize, selectionState }
struct CleanResult { freedBytes, trashedCount, skippedBySafety: [URL], failures: [Failure] }

enum SizeCalculator {
  static func sizes(of: [URL]) async -> [Int64]     // bounded fan-out on a dedicated queue, keeps order, skips symlinks, descends packages
  static func syncSize(of: URL) -> Int64            // blocking; call from background contexts
}
struct SafetyPolicy {
  static let shared; init(home:allowedExternalRoots:)
  func verdict(for: URL) -> Verdict  // .allowed / .refused(reason)
  func isAllowed(_: URL) -> Bool
  func verdictForEmptyTrash(_: URL) -> Verdict
}
struct Cleaner { var policy; var trash: @Sendable (URL) throws -> Void   // injectable for tests
  func clean(_ items: [ScanItem], progress: ((Int, Int) -> Void)?) async -> CleanResult }
enum RunningApps { static func snapshot() async -> Set<String>; static func matches(folderName:running:) -> Bool; @MainActor isRunning(bundleID:) }
enum Permissions { static func hasFullDiskAccess() -> Bool; static func openFullDiskAccessSettings() }
enum AdminRunner { enum AdminCommand (whitelist); static func run(_ cmd: AdminCommand) async throws -> String }  // add commands to the enum only
```
`SafetyPolicy` refuses: outside $HOME (unless in `allowedExternalRoots`), system dirs, home root, ~/Library root, Documents/Desktop/Pictures/Movies/Music/Downloads roots, iCloud, Mail, Messages, Keychains, Containers/Group Containers roots, CloudKit, `com.apple.bird`, `com.apple.nsurlsessiond`, any path containing "..".

## DesignSystem API
```swift
enum Theme { canvas, surface, text, muted, line, line2, purple, gold, green, gradient, cornerRadius }
Color(hex: 0x101010)
Font.mcHeadline(_ size), Font.mcLabel(_ size)
View.mcLabel(size:), .mcHeadline(size:), .gradientFill(), .mcEnter(index:animate:)
Animation.mcOut(_ duration)        PressableButtonStyle
PrimaryButton(title:icon:style:.solid/.gradient size:.regular/.large isDisabled:action:)
SecondaryButton(title:icon:isDisabled:action:)
GlassCard(padding:material:) { content }   // flat fill; material: true only for floating bars
PurpleGlow()
SectionHeader(label:title:highlight:)
SizeText(bytes:font:gold:)         SizeFormat.string(_ bytes: Int64)
ProgressRing(progress:lineWidth:size:)
EmptyState(icon:title:message:actionTitle:action:)
CheckBox(state:label:action:)            CategoryRow(category:isExpanded:index:animateEntrance:onToggleCategory:onToggleItem:onToggleExpanded:)
ItemRow(item:onToggle:)            ConfirmSheet(title:message:bytes:confirmTitle:destructive:onConfirm:onCancel:)
FullDiskAccessCard()               CleanResultView(result:showTrashNote:onDone:)
ResourceImage.logo / .icon        // cached; ResourceImage.load(name) for others
```

## Menu commands and focused values (`App/Commands.swift`)
`AppCommands` builds the menus (Scan, Go ⌘1…⌘9/⌘0, Help → GitHub, `SidebarCommands`). Scan-related items are enabled only when the visible section publishes the matching action; publish with `.focusedSceneValue(\.scanAction, cond ? { … } : nil)` (use `nil`, not a no-op, when it does not apply):
- `scanAction` — Scan / Rescan (⌘R). `stopAction` — Stop (⌘.), publish only while scanning (also give the Cancel button `.keyboardShortcut(.cancelAction)`).
- `trashSelectionAction` — "Move Selection to Trash…" (⌘⌫); it must open the confirmation sheet, never delete directly.
- `emptyTrashAction` — "Empty Trash…" (⇧⌘⌫), used by the Trash section only.
Wired today: SmartScan, SystemJunk, Trash. The other sections can publish the same keys later.

## Implemented features
- `SystemJunk`: `SystemJunkScanner` (categories) → `SystemJunkModel` (idle/scanning/results/cleaning/done) → `SystemJunkView`.
- `Trash`: `TrashService` (scan, emptyTrash), `TrashModel`, `TrashView`.
- `SmartScan`: `SmartScanModel` runs both scans in parallel; cleans only default-selected junk (never empties the Trash).
- `About`: `AboutView` sheet (`router.showAbout = true`).
- Menu bar hook for the Monitor: commented `MenuBarExtra` in `App/MetanoiaCleanApp.swift`.

## Updates
`Core/Updater/`: `UpdateChecker` (GitHub Releases `latest` of `juanfraguirao/metanoia-clean`; parse + `evaluate`, all failures silent unless the user asked), `SemanticVersion`, `UpdateInstaller` (download, `hdiutil` mount, code-signature check, staged replace via a detached shell script), `UpdateManager` (`@MainActor` model injected as environment object), `UpdateSheet` / `RequiredUpdateOverlay` / `UpdateCheckButton` (UI).
- Auto check ~5 s after launch and at most every 24 h (`updateLastCheck`), gated by `@AppStorage("autoCheckUpdates")` (default on). Menu "Check for Updates…", Settings > Updates and About always check manually.
- A release body line `minimum-version: X.Y.Z` makes the update required when running below it: `RootView` shows a blocking overlay (no "Later").
- Security: an update is installed only if the new app satisfies `identifier "com.studiometanoia.clean" and certificate root = H"<AppConfig.signingCertificateSHA1>"` and its version equals the release tag. Never bypass this.
- Not self-installable from a DMG volume or a `.build` path (only shows the release page); unwritable app folder falls back to opening the DMG from ~/Downloads (no admin escalation).
- Strings live in the `Updater` table (`update.*`). Release procedure: see `RELEASING.md`.

## Apps & System notes
- `Core/IconCache.swift`: `IconCache.shared.icon(for:)` (async, NSCache) and `CachedIcon(path:size:)`; never call `NSWorkspace.icon(forFile:)` in `body`.
- Sampler safety net: `SystemSampler.heartbeat()` marks a consumer as alive. Once any heartbeat arrived during a run, the sampler stops itself if none comes for 5 s. `View.samplerConsumer(processes:)` does acquire/release + heartbeat; the menu bar panel (`MonitorMenuBarView`) should use `.samplerConsumer()` instead of onAppear/onDisappear (or call `sampler.heartbeat()` on every published sample). Consumers that never heartbeat keep the old behaviour (no timeout).
- Uninstaller: if moving the .app to the Trash fails with a permission error, `PrivilegedRemoval.finderDelete` asks Finder (AppleScript, native password prompt) for exactly the selected bundle (never /System or com.apple.*). Needs `NSAppleEventsUsageDescription`. Leftovers are trashed only after the bundle is gone.
