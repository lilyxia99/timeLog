import XCTest

final class NoteShortcutTests: XCTestCase {
    func testBuildsRunShortcutURL() {
        XCTAssertEqual(
            NoteShortcut.url(shortcutName: "note").absoluteString,
            "shortcuts://run-shortcut?name=note"
        )
    }

    func testEncodesChineseName() {
        let url = NoteShortcut.url(shortcutName: "记录备注")
        XCTAssertTrue(url.absoluteString.hasPrefix("shortcuts://run-shortcut?name="))
        XCTAssertFalse(url.absoluteString.contains("记录备注"), "name must be percent-encoded")
        XCTAssertEqual(
            URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "name" })?.value,
            "记录备注"
        )
    }

    func testEncodesSpacesAndAmpersands() {
        let url = NoteShortcut.url(shortcutName: "add note & run")
        XCTAssertEqual(
            URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "name" })?.value,
            "add note & run"
        )
    }

    func testEmptyNameFallsBackToTheAppDeepLink() {
        XCTAssertEqual(NoteShortcut.url(shortcutName: "").absoluteString, "timelog://note")
        XCTAssertEqual(NoteShortcut.url(shortcutName: "   ").absoluteString, "timelog://note")
    }

    func testNamePersistsThroughDefaults() {
        let suite = "NoteShortcutTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(NoteShortcut.configuredName(defaults: defaults), "")
        NoteShortcut.setName("  记录备注  ", defaults: defaults)
        XCTAssertEqual(NoteShortcut.configuredName(defaults: defaults), "记录备注")
        XCTAssertTrue(NoteShortcut.url(defaults: defaults).absoluteString.hasPrefix("shortcuts://"))
    }
}
