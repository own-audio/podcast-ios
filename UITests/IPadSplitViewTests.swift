import XCTest

/// On a wide iPad the Shows tab is a split view: choosing a show opens its page beside the
/// list. Needs the network (the Podcasting 2.0 feed).
final class IPadSplitViewTests: XCTestCase {
    func testChoosingAShowOpensItBeside() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestReset", "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-debugFeedURL", "https://feeds.podcastindex.org/pc20.xml"]
        app.launchChecked()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'play.'")).firstMatch.waitForExistence(timeout: 60), "the feed is followed")
        // In the iPad's tab bar the tabs aren't buttons.
        let tabs = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Shows'"))
        _ = tabs.firstMatch.waitForExistence(timeout: 20)
        (tabs.allElementsBoundByIndex.first { $0.isHittable } ?? tabs.firstMatch).tap()
        XCTAssertTrue(app.staticTexts["Choose a Show"].waitForExistence(timeout: 10), "nothing chosen yet")
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'show.'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'play.'")).firstMatch.waitForExistence(timeout: 30), "its episodes open beside the list")
        XCTAssertTrue(row.exists, "with the list still there")
    }
}
