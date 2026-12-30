import XCTest

/// Walks through the app with made-up data. Nothing here touches the user's own file or the network.
final class FolioUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        // Says in the log what was on the screen instead.
        if testRun?.hasSucceeded == false { print(app.debugDescription) }
    }

    private enum Contents: String { case empty, sample }

    private func launch(_ contents: Contents = .empty, importing statement: URL? = nil, dark: Bool = false) {
        app = XCUIApplication()
        app.launchEnvironment["FOLIO_TEST"] = contents.rawValue
        app.launchEnvironment["FOLIO_IMPORT"] = statement?.path
        app.launchEnvironment["FOLIO_DARK"] = dark ? "1" : nil
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        app.activate()
    }

    // MARK: Tests

    func testAddingAnInvestmentByHand() {
        launch()
        XCTAssert(app.staticTexts["Welcome to Folio"].waitForExistence(timeout: 30))
        capture("welcome")

        button(containing: "Add an investment by hand").click()
        let search = app.textFields["investment-search"]
        XCTAssert(search.waitForExistence(timeout: 10))
        search.click()
        search.typeText("Bit")
        XCTAssert(button(containing: "Bitcoin").waitForExistence(timeout: 5))
        capture("search")
        search.typeKey("a", modifierFlags: .command)
        search.typeText("Pension fund")
        link(containing: "without a live price").click()
        button(containing: "Add “Pension fund”").click()

        type("10", into: "quantity")
        type("100", into: "price")
        capture("transaction")
        app.buttons["save"].firstMatch.click()

        let total = app.staticTexts["headline-value"]
        XCTAssert(total.waitForExistence(timeout: 10))
        XCTAssertEqual(text(of: total), "€1,000.00")

        // Undo takes it back, and there is nothing left to show.
        app.typeKey("z", modifierFlags: .command)
        XCTAssert(app.staticTexts["Welcome to Folio"].waitForExistence(timeout: 10))
    }

    func testBuyingACoin() {
        launch()
        XCTAssert(app.staticTexts["Welcome to Folio"].waitForExistence(timeout: 30))
        app.typeKey("n", modifierFlags: .command)
        type("Bitc", into: "investment-search")
        button(containing: "Bitcoin").click()
        type("0.5", into: "quantity")
        type("40000", into: "price")
        capture("coin")
        app.buttons["save"].firstMatch.click()
        // Coins are paid in the main currency unless another one is chosen.
        let total = app.staticTexts["headline-value"]
        XCTAssert(total.waitForExistence(timeout: 10))
        XCTAssertEqual(text(of: total), "€20,000.00")
    }

    func testImportingAStatement() throws {
        launch(importing: try XCTUnwrap(Bundle(for: Self.self).url(forResource: "revolut-stocks", withExtension: "csv")))
        let summary = app.staticTexts["import-summary"]
        XCTAssert(summary.waitForExistence(timeout: 30))
        XCTAssertEqual(text(of: summary), "5 new transactions")
        capture("import")
        app.buttons["import"].firstMatch.click()

        XCTAssert(app.staticTexts["Imports"].waitForExistence(timeout: 10))
        capture("imported-account")
    }

    func testMatchingColumnsOfAnUnknownFile() throws {
        launch(importing: try XCTUnwrap(Bundle(for: Self.self).url(forResource: "other-broker", withExtension: "csv")))
        XCTAssert(app.staticTexts["What is in each column?"].waitForExistence(timeout: 30))
        capture("columns")
    }

    func testAddingABankBalance() {
        launch()
        XCTAssert(app.staticTexts["Welcome to Folio"].waitForExistence(timeout: 30))
        button(containing: "Add a bank balance").click()
        type("2500", into: "amount")
        type("Everyday", into: "account-name")
        capture("balance")
        app.buttons["save"].firstMatch.click()
        let total = app.staticTexts["headline-value"]
        XCTAssert(total.waitForExistence(timeout: 10))
        XCTAssertEqual(text(of: total), "€2,500.00")
    }

    func testAddingAnAccount() {
        launch()
        XCTAssert(app.staticTexts["Welcome to Folio"].waitForExistence(timeout: 30))
        app.menuBars.menuBarItems["File"].click()
        app.menuBars.menuItems["Add Account…"].click()
        type("Savings", into: "account-name")
        type("1500", into: "amount")
        capture("editor-account")
        app.buttons["save"].firstMatch.click()
        XCTAssert(app.buttons["Enter Balance…"].firstMatch.waitForExistence(timeout: 10))
        app.typeKey("1", modifierFlags: .command)
        let total = app.staticTexts["headline-value"]
        XCTAssert(total.waitForExistence(timeout: 10))
        XCTAssertEqual(text(of: total), "€1,500.00")
    }

    /// What is added while the sample is open must not end up in the sample.
    func testAddingClosesTheSample() {
        launch(.sample)
        XCTAssert(app.buttons["close-sample"].waitForExistence(timeout: 30))
        app.typeKey("n", modifierFlags: .command)
        XCTAssert(app.textFields["investment-search"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["close-sample"].exists)
    }

    func testEditingAnInvestment() {
        launch(.sample)
        XCTAssert(app.buttons["close-sample"].waitForExistence(timeout: 30))
        app.typeKey("2", modifierFlags: .command)
        let row = app.staticTexts["Bitcoin"].firstMatch
        XCTAssert(row.waitForExistence(timeout: 10))
        row.doubleClick()
        let edit = app.buttons["Edit"].firstMatch
        XCTAssert(edit.waitForExistence(timeout: 10))
        edit.click()
        XCTAssert(app.buttons["Change"].firstMatch.waitForExistence(timeout: 10))
        capture("editor-investment")
    }

    func testLookingAroundTheSample() {
        launch(.sample)
        lookAround("light")
    }

    func testHidingAmounts() {
        launch(.sample)
        XCTAssert(app.staticTexts["headline-value"].waitForExistence(timeout: 30))
        app.buttons["Hide Amounts"].firstMatch.click()
        XCTAssert(app.buttons["Show Amounts"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(text(of: app.staticTexts["headline-value"]).contains("€"))
        pointAtTheChart()
        capture("hidden")
    }

    func testLookingAroundInTheDark() {
        launch(.sample, dark: true)
        lookAround("dark")
    }

    private func lookAround(_ style: String) {
        // One page that goes wrong should not hide the others.
        continueAfterFailure = true
        XCTAssert(app.buttons["close-sample"].waitForExistence(timeout: 30))
        XCTAssert(app.staticTexts["headline-value"].exists)
        // The history is worked out in the background.
        Thread.sleep(forTimeInterval: 3)
        capture("overview-\(style)")
        pointAtTheChart()
        capture("tooltip-\(style)")
        app.radioButtons["Investments"].firstMatch.click()
        scrollDown()
        capture("overview-below-\(style)")

        app.typeKey("2", modifierFlags: .command)
        let row = app.staticTexts["Bitcoin"].firstMatch
        XCTAssert(row.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        capture("holdings-\(style)")
        row.doubleClick()
        XCTAssert(label(containing: "Average price").waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        capture("holding-\(style)")
        scrollDown()
        capture("holding-below-\(style)")

        app.typeKey("3", modifierFlags: .command)
        Thread.sleep(forTimeInterval: 1)
        capture("activity-\(style)")

        app.staticTexts["Trading 212"].firstMatch.click()
        XCTAssert(app.staticTexts["Holdings"].firstMatch.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        capture("account-\(style)")

        app.typeKey(",", modifierFlags: .command)
        XCTAssert(app.windows.element(boundBy: 1).waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        capture("settings-\(style)")
    }

    // MARK: Helpers

    private func label(containing text: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)).firstMatch
    }

    private func link(containing text: String) -> XCUIElement {
        app.links.matching(NSPredicate(format: "label CONTAINS %@ OR title CONTAINS %@", text, text)).firstMatch
    }

    private func button(containing text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@ OR title CONTAINS %@", text, text)).firstMatch
    }

    private func type(_ text: String, into identifier: String) {
        let field = app.textFields.matching(identifier: identifier).firstMatch
        XCTAssert(field.waitForExistence(timeout: 5), "No field \(identifier)")
        field.click()
        // A slow Mac can miss a click while the sheet is still opening.
        let isReady = NSPredicate(format: "identifier == %@ AND hasKeyboardFocus == true", identifier)
        if !app.textFields.matching(isReady).firstMatch.waitForExistence(timeout: 3) { field.click() }
        field.typeText(text)
    }

    private func pointAtTheChart() {
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).hover()
        Thread.sleep(forTimeInterval: 1)
    }

    private func scrollDown() {
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.8)).scroll(byDeltaX: 0, deltaY: -900)
        Thread.sleep(forTimeInterval: 1)
    }

    private func text(of element: XCUIElement) -> String {
        if let value = element.value as? String, !value.isEmpty { return value }
        return element.label
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
