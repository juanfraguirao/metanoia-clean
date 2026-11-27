import XCTest
@testable import MetanoiaClean

@MainActor
final class ShellTests: XCTestCase {
    // Plurals (Localizable.stringsdict) resolved through L().
    func testPluralsResolveSingularAndPlural() {
        // Tests run with the process language; pick the table by whichever language is active.
        let isSpanish = (Bundle.module.preferredLocalizations.first ?? "en").hasPrefix("es")
        XCTAssertEqual(L("trash.items", 1), isSpanish ? "1 elemento en la Papelera" : "1 item in the Trash")
        XCTAssertEqual(L("trash.items", 5), isSpanish ? "5 elementos en la Papelera" : "5 items in the Trash")
        XCTAssertEqual(L("common.itemsCount", 0), isSpanish ? "0 elementos" : "0 items")
        XCTAssertEqual(L("result.problems", 1), isSpanish ? "1 elemento se omitió o falló" : "1 item was skipped or failed")
    }

    func testPluralsInEnglishAndSpanishBundles() throws {
        for (lang, one, other) in [("en", "1 item", "2 items"), ("es", "1 elemento", "2 elementos")] {
            let path = try XCTUnwrap(Bundle.module.path(forResource: lang, ofType: "lproj"))
            let bundle = try XCTUnwrap(Bundle(path: path))
            let format = bundle.localizedString(forKey: "common.itemsCount", value: nil, table: "Localizable")
            XCTAssertEqual(String(format: format, locale: Locale(identifier: lang), 1), one)
            XCTAssertEqual(String(format: format, locale: Locale(identifier: lang), 2), other)
        }
    }

    // Generation tokens: a cancelled scan never overwrites the state of a newer one.
    func testSystemJunkCancelThenRescanEndsInResults() async throws {
        let model = SystemJunkModel()
        model.startScan()
        model.cancelScan()
        XCTAssertEqual(model.phase, .idle)
        await model.scan()
        XCTAssertEqual(model.phase, .results)
    }

    func testTrashModelSingleOwnerScan() async {
        let model = TrashModel()
        model.startScan()
        await model.scan()     // supersedes the first one
        XCTAssertEqual(model.phase, .ready)
    }

    func testSidebarShortcutsCoverAllSections() {
        XCTAssertEqual(SidebarItem.allCases.count, 11)
    }
}
