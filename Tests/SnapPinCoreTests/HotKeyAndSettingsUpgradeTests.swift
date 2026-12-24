import XCTest
@testable import SnapPinCore

final class HotKeyAndSettingsUpgradeTests: XCTestCase {
    private let newActions: [HotKeyAction] = [.manageHistory, .restoreClosedPin, .ocrCapture]

    func testNumericIDsAreUniqueAndStable() {
        let ids = HotKeyAction.allCases.map { $0.numericID }
        XCTAssertEqual(Set(ids).count, ids.count)
        let original: [HotKeyAction] = [.capture, .pinClipboard, .toggleAllPins, .recentHistory]
        XCTAssertEqual((original + newActions).map { $0.numericID }, [1, 2, 3, 4, 5, 6, 7])
    }

    func testNewActionsRoundTripAndHaveLabels() throws {
        for action in newActions {
            let data = try JSONEncoder().encode(action)
            XCTAssertEqual(try JSONDecoder().decode(HotKeyAction.self, from: data), action)
            XCTAssertFalse(action.title.isEmpty)
            XCTAssertFalse(action.subtitle.isEmpty)
        }
    }

    func testIndexingDefaultsToEnabledAndPersistsChanges() throws {
        let suite = "com.snappin.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let language = L10n.currentSetting
        defer {
            defaults.removePersistentDomain(forName: suite)
            L10n.currentSetting = language
        }

        let settings = AppSettings(defaults: defaults)
        for action in newActions {
            XCTAssertNil(settings.hotKeys[action])
        }
        XCTAssertTrue(settings.autoIndexHistoryOCR)
        for enabled in [false, true] {
            settings.autoIndexHistoryOCR = enabled
            XCTAssertEqual(defaults.object(forKey: "com.snappin.settings.autoIndexHistoryOCR") as? Bool, enabled)
            XCTAssertEqual(AppSettings(defaults: defaults).autoIndexHistoryOCR, enabled)
        }
    }
}
