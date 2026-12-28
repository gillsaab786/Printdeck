import XCTest

/// PrintDeck's five tabs on a phone, with a model on the plate and sliced.
final class PhoneLayoutTests: XCTestCase {
    @MainActor
    func testTabs() {
        let app = XCUIApplication()
        app.launch()
        app.ready()
        func picture(_ name: String) {
            Thread.sleep(forTimeInterval: 1)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.drawnScreenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        picture("1-start")
        app.buttons["Prepare"].firstMatch.tap()
        app.buttons["Add a 20 mm test cube"].tap()
        app.acceptPrimitiveSize()
        picture("2-prepare")
        for (index, tab) in ["Home", "Preview", "Prints", "Device", "Settings"].enumerated() {
            app.buttons[tab].firstMatch.tap()
            picture("\(index + 3)-\(tab)")
        }
    }
}
