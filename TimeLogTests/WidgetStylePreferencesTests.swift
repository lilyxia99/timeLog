import XCTest

final class WidgetStylePreferencesTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "WidgetStylePreferencesTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testDefaultsShowEveryCategoryOnOneMediumPage() {
        let ids = [UUID(), UUID(), UUID()]
        let layout = WidgetStylePreferences.layout(allCategoryIDs: ids, defaults: defaults)

        XCTAssertEqual(layout.orderedVisibleIDs, ids)
        XCTAssertEqual(layout.pageIDs, ids)
        XCTAssertEqual(layout.pageCount, 1)
        XCTAssertEqual(layout.currentPage, 0)
        XCTAssertEqual(layout.buttonSize, .medium)
    }

    func testHiddenCategoriesAndSavedOrderAreApplied() {
        let first = UUID()
        let second = UUID()
        let third = UUID()
        WidgetStylePreferences.setHiddenCategoryIDs([second], defaults: defaults)
        WidgetStylePreferences.setOrderedCategoryIDs([third, first, second], defaults: defaults)

        let layout = WidgetStylePreferences.layout(
            allCategoryIDs: [first, second, third],
            defaults: defaults
        )

        XCTAssertEqual(layout.orderedVisibleIDs, [third, first])
        XCTAssertEqual(layout.pageIDs, [third, first])
    }

    func testTwoPagesSplitCategoriesAndAdvance() {
        let ids = [UUID(), UUID(), UUID(), UUID(), UUID()]
        WidgetStylePreferences.setPageCount(2, defaults: defaults)

        let firstPage = WidgetStylePreferences.layout(allCategoryIDs: ids, defaults: defaults)
        XCTAssertEqual(firstPage.pageIDs, Array(ids.prefix(3)))
        XCTAssertEqual(firstPage.pageCount, 2)
        XCTAssertEqual(firstPage.currentPage, 0)

        WidgetStylePreferences.advancePage(defaults: defaults)
        let secondPage = WidgetStylePreferences.layout(allCategoryIDs: ids, defaults: defaults)
        XCTAssertEqual(secondPage.pageIDs, Array(ids.suffix(2)))
        XCTAssertEqual(secondPage.currentPage, 1)
    }

    func testButtonSizePersists() {
        WidgetStylePreferences.setButtonSize(.large, defaults: defaults)
        XCTAssertEqual(WidgetStylePreferences.buttonSize(defaults: defaults), .large)
    }

    func testTodoTitleStyleDefaultsToWrapAndPersists() {
        XCTAssertEqual(WidgetStylePreferences.todoTitleStyle(defaults: defaults), .wrap)
        WidgetStylePreferences.setTodoTitleStyle(.truncate, defaults: defaults)
        XCTAssertEqual(WidgetStylePreferences.todoTitleStyle(defaults: defaults), .truncate)
    }

    // MARK: - Lock screen categories

    func testLockScreenDefaultsToFollowingHomeOrdering() {
        let ids = [UUID(), UUID(), UUID()]
        XCTAssertTrue(WidgetStylePreferences.lockScreenFollowsHome(defaults: defaults))
        XCTAssertEqual(WidgetStylePreferences.lockScreenIDs(allCategoryIDs: ids, defaults: defaults), ids)
    }

    func testLockScreenFollowsHomeHiddenAndOrder() {
        let first = UUID(), second = UUID(), third = UUID()
        WidgetStylePreferences.setHiddenCategoryIDs([second], defaults: defaults)
        WidgetStylePreferences.setOrderedCategoryIDs([third, first], defaults: defaults)
        XCTAssertEqual(
            WidgetStylePreferences.lockScreenIDs(allCategoryIDs: [first, second, third], defaults: defaults),
            [third, first]
        )
    }

    func testLockScreenCustomSelectionOverridesHome() {
        let first = UUID(), second = UUID(), third = UUID()
        WidgetStylePreferences.setLockScreenFollowsHome(false, defaults: defaults)
        WidgetStylePreferences.setLockScreenCategoryIDs([third, second], defaults: defaults)
        XCTAssertEqual(
            WidgetStylePreferences.lockScreenIDs(allCategoryIDs: [first, second, third], defaults: defaults),
            [third, second]
        )
    }

    func testLockScreenCustomSelectionDropsDeletedCategoriesAndFallsBack() {
        let first = UUID(), second = UUID()
        let deleted = UUID()
        WidgetStylePreferences.setLockScreenFollowsHome(false, defaults: defaults)
        WidgetStylePreferences.setLockScreenCategoryIDs([deleted], defaults: defaults)
        // Custom list has no surviving categories → falls back to home order.
        XCTAssertEqual(
            WidgetStylePreferences.lockScreenIDs(allCategoryIDs: [first, second], defaults: defaults),
            [first, second]
        )
    }

    func testLockScreenAndLiveActivitySelectionIsCappedAtEight() {
        let ids = (0..<10).map { _ in UUID() }
        WidgetStylePreferences.setLockScreenFollowsHome(false, defaults: defaults)
        WidgetStylePreferences.setLockScreenCategoryIDs(ids, defaults: defaults)

        XCTAssertEqual(
            WidgetStylePreferences.lockScreenIDs(allCategoryIDs: ids, defaults: defaults),
            Array(ids.prefix(WidgetStylePreferences.maximumLockScreenCategoryCount))
        )
        XCTAssertEqual(
            WidgetStylePreferences.lockScreenCategoryIDs(defaults: defaults).count,
            WidgetStylePreferences.maximumLockScreenCategoryCount
        )
    }
}
