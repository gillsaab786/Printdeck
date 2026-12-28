import XCTest

/// PrintDeck's five tabs on a phone, with a model on the plate and sliced.
final class PhoneLayoutTests: XCTestCase {
    @MainActor
    func testTabs() {
        // Every picture counts, whatever a tap before it met.
        continueAfterFailure = true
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
        // The buttons over the 3D view do not call themselves hittable.
        func press(_ button: XCUIElement) {
            guard button.exists else { return XCTFail("\(button) is missing") }
            button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        picture("1-start")
        app.buttons["Prepare"].firstMatch.tap()
        picture("2-prepare-empty")
        press(app.buttons["Add a 20 mm test cube"])
        app.acceptPrimitiveSize()
        picture("2-prepare-model")
        press(app.buttons["Expand sidebar"].firstMatch)
        picture("2-prepare-settings")
        app.swipeUp()
        picture("2-prepare-settings-lower")
        press(app.buttons["Collapse sidebar"].firstMatch)
        for (index, tab) in ["Home", "Preview", "Prints", "Device", "Settings"].enumerated() {
            app.buttons[tab].firstMatch.tap()
            picture("\(index + 3)-\(tab)")
        }
    }
}
