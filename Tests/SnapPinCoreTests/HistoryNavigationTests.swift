import XCTest
import SnapPinCore
@testable import SnapPin

final class HistoryNavigationTests: XCTestCase {
    private let first = HistoryItem(id: UUID(), createdAt: Date(), pixelWidth: 640, pixelHeight: 480,
                                    imageFileName: "first.png", source: .screenshot, ocrText: "Hello World")
    private let second = HistoryItem(id: UUID(), createdAt: Date(), pixelWidth: 1920, pixelHeight: 1080,
                                     imageFileName: "second.png", source: .ocr, ocrText: nil)

    func testRecentSearchMatchesTextTypeAndDimensions() {
        let items = [first, second]
        XCTAssertEqual(RecentSelection(query: "  wOrLD ").matches(items), [first])
        XCTAssertEqual(RecentSelection(query: first.source.badgeTitle).matches(items), [first])
        for query in ["oCr", "1920x1080", "1920X1080", "1920×1080"] {
            XCTAssertEqual(RecentSelection(query: query).matches(items), [second], query)
        }
        XCTAssertEqual(RecentSelection(query: "  ").matches(items), items)
        XCTAssertTrue(RecentSelection(query: "1080x1920").matches(items).isEmpty)
    }

    func testBothBrowsersFilterByApplicationFavoriteAndDate() throws {
        let now = Date(timeIntervalSince1970: 1_750_000_000)
        func capture(_ daysAgo: Int, _ app: String?, favorite: Bool = false) throws -> HistoryItem {
            let date = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -daysAgo, to: now))
            return HistoryItem(id: UUID(), createdAt: date, pixelWidth: 640, pixelHeight: 480,
                               imageFileName: "fixture.png", source: .screenshot,
                               isFavorite: favorite, sourceAppName: app)
        }
        let today = try capture(0, "Safari")
        let week = try capture(6, "Safari", favorite: true)
        let month = try capture(29, "Notes", favorite: true)
        let older = try capture(30, nil)
        let items = [today, week, month, older]
        func check(_ query: HistoryQuery, _ expected: [HistoryItem], line: UInt = #line) {
            var recent = RecentSelection()
            recent.filters = query
            XCTAssertEqual(recent.matches(items, now: now), expected, line: line)
            XCTAssertEqual(HistorySearch.matches(items, query: query, now: now), expected, line: line)
        }

        XCTAssertEqual(RecentSelection(query: "sAfArI").matches(items), [today, week])
        check(HistoryQuery(keyword: "saf 640x480"), [today, week])
        check(HistoryQuery(sourceApp: "notes"), [month])
        check(HistoryQuery(favoritesOnly: true), [week, month])
        check(HistoryQuery(dateFilter: .today), [today])
        check(HistoryQuery(dateFilter: .last7Days), [today, week])
        check(HistoryQuery(dateFilter: .last30Days), [today, week, month])
        check(HistoryQuery(dateFilter: .last7Days, favoritesOnly: true, sourceApp: "Safari"), [week])
        check(HistoryQuery(dateFilter: .today, favoritesOnly: true), [])
    }

    func testPendingNavigationClearsEveryFilterOnlyForValidTargets() {
        let navigation = HistoryNavigation()
        let filters = HistoryQuery(keyword: "Hello", dateFilter: .today, favoritesOnly: true, sourceApp: "Notes")
        var query = filters
        var selection: Set<UUID> = [first.id]
        navigation.select(second.id, in: [first])
        XCTAssertNil(navigation.applyPendingSelection(query: &query, selectedIDs: &selection))
        XCTAssertEqual(query, filters)
        XCTAssertEqual(selection, [first.id])

        for _ in 0..<2 {
            query = filters
            selection = [first.id, second.id]
            navigation.select(second.id, in: [first, second])
            XCTAssertEqual(navigation.applyPendingSelection(query: &query, selectedIDs: &selection), second.id)
            XCTAssertEqual(query, HistoryQuery())
            XCTAssertEqual(selection, [second.id])
            XCTAssertTrue(HistorySearch.matches([first, second], query: query).contains(second))
            XCTAssertNil(navigation.targetID)
        }
    }

    func testNavigationReplacesFilterAndMultiSelectionEvenForRepeatedTarget() {
        let navigation = HistoryNavigation()
        let items = [first, second]
        for _ in 0..<2 {
            var query = "Hello"
            var selection: Set<UUID> = [first.id, second.id]
            navigation.select(second.id, in: items)
            XCTAssertEqual(navigation.applyPendingSelection(searchText: &query, selectedIDs: &selection), second.id)
            XCTAssertEqual(query, "")
            XCTAssertEqual(selection, [second.id])
            XCTAssertNil(navigation.targetID)
        }
    }

    func testMissingTargetLeavesDefaultOrExistingSelectionAlone() {
        let navigation = HistoryNavigation()
        var query = "Hello"
        var selection: Set<UUID> = [first.id]
        navigation.select(nil, in: [first])
        navigation.select(second.id, in: [first])
        XCTAssertNil(navigation.applyPendingSelection(searchText: &query, selectedIDs: &selection))
        XCTAssertEqual(query, "Hello")
        XCTAssertEqual(selection, [first.id])

        selection.removeAll()
        navigation.select(first.id, in: [])
        XCTAssertNil(navigation.applyPendingSelection(searchText: &query, selectedIDs: &selection))
        XCTAssertTrue(selection.isEmpty)
    }
}
