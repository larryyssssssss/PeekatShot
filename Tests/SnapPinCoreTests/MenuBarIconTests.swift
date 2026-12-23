import XCTest
import SnapPinCore
@testable import SnapPin

final class MenuBarIconTests: XCTestCase {
    func testMenuBarIconPersistenceAndFallback() throws {
        let suite = "com.snappin.tests." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: prefs)
        XCTAssertEqual(settings.menuBarIcon.rawValue, "05A")
        for icon in MenuBarIcon.allCases {
            settings.menuBarIcon = icon
            XCTAssertEqual(AppSettings(defaults: prefs).menuBarIcon, icon)
        }
        prefs.set("unknown", forKey: "com.snappin.settings.menuBarIcon")
        XCTAssertEqual(AppSettings(defaults: prefs).menuBarIcon, .watch)
    }

    func testTemplatesAndPrivacyOverride() throws {
        var images = Set<Data>()
        let privacy = try XCTUnwrap(MenuBarIcon.watch.image(privateMode: true).tiffRepresentation)
        for icon in MenuBarIcon.allCases {
            let image = icon.image()
            XCTAssertTrue(image.isTemplate)
            XCTAssertEqual(icon.image(privateMode: true).tiffRepresentation, privacy)
            images.insert(try XCTUnwrap(image.tiffRepresentation))
        }
        XCTAssertFalse(images.contains(privacy))
        XCTAssertEqual(images.count, 7)
    }
}
