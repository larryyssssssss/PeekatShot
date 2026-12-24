import XCTest
@testable import SnapPinCore

final class HotKeyAndSettingsUpgradeTests: XCTestCase {
    private let newActions: [HotKeyAction] = [.restoreClosedPin, .ocrCapture]

    func testNumericIDsAreUniqueAndStable() {
        let ids = HotKeyAction.allCases.map { $0.numericID }
        XCTAssertEqual(Set(ids).count, ids.count)
        let original: [HotKeyAction] = [.capture, .pinClipboard, .toggleAllPins, .recentHistory]
        XCTAssertEqual((original + newActions).map { $0.numericID }, [1, 2, 3, 4, 6, 7])
    }

    func testNewActionsRoundTripAndHaveLabels() throws {
        for action in newActions {
            let data = try JSONEncoder().encode(action)
            XCTAssertEqual(try JSONDecoder().decode(HotKeyAction.self, from: data), action)
            XCTAssertFalse(action.title.isEmpty)
            XCTAssertFalse(action.subtitle.isEmpty)
        }
    }

    func testLegacyHistoryHotKeysMigrateWithoutLosingOtherBindings() throws {
        let old = KeyCombo(keyCode: 4, carbonModifiers: KeyCombo.cmdMask)
        let recent = KeyCombo(keyCode: 15, carbonModifiers: KeyCombo.optionMask)
        let key = "com.snappin.settings.hotKeys"
        let encoder = JSONEncoder()
        let oldJSON = String(decoding: try encoder.encode(old), as: UTF8.self)
        let recentJSON = String(decoding: try encoder.encode(recent), as: UTF8.self)

        for (json, expected) in [
            (#"["manageHistory", "# + oldJSON + #", "capture", "# + recentJSON + "]", old),
            (#"["manageHistory", "# + oldJSON + #", "recentHistory", "# + recentJSON + #", "capture", "# + oldJSON + "]", recent),
            (#"{"manageHistory":"# + oldJSON + #","capture":"# + recentJSON + #","unknownAction":"# + oldJSON + "}", old),
            (#"["recentHistory", "# + oldJSON + #", "capture", "# + recentJSON + "]", old)
        ] {
            let suite = "com.snappin.tests." + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            let language = L10n.currentSetting
            defer {
                defaults.removePersistentDomain(forName: suite)
                L10n.currentSetting = language
            }
            defaults.set(Data(json.utf8), forKey: key)
            let settings = AppSettings(defaults: defaults)
            XCTAssertEqual(settings.hotKeys, [.recentHistory: expected, .capture: expected == old ? recent : old])
            XCTAssertEqual(AppSettings(defaults: defaults).hotKeys, settings.hotKeys)
            if json.contains("manageHistory") {
                let persisted = try XCTUnwrap(defaults.data(forKey: key))
                let bindings = try JSONDecoder().decode([String: KeyCombo].self, from: persisted)
                XCTAssertNil(bindings["manageHistory"])
                XCTAssertEqual(bindings["recentHistory"], expected)
            }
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
