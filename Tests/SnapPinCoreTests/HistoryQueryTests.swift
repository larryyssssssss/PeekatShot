import XCTest
import SnapPinCore

final class HistoryQueryTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }()

    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 12))!
    }

    private func entry(date: Date? = nil, app: String? = "Safari", favorite: Bool = false) -> HistorySearchEntry {
        HistorySearchEntry(createdAt: date ?? now, pixelWidth: 1920, pixelHeight: 1080,
                           sourceTitle: "滚动截图", ocrText: "Project 预算", sourceAppName: app,
                           isFavorite: favorite)
    }

    func testSearchFieldsAndMultipleTerms() {
        for keyword in ["oJeC", "滚动", "1920x1080", "1920×1080", "FAR", " 预算\t截图  SAFARI\n1920X1080 "] {
            XCTAssertTrue(HistoryQuery(keyword: keyword).matches(entry()), keyword)
        }
        XCTAssertFalse(HistoryQuery(keyword: "预算 邮件").matches(entry()))
        XCTAssertTrue(HistoryQuery(keyword: " \n\t").matches(entry(app: nil)))
    }

    func testCalendarBoundariesAcrossDaylightSavingChange() {
        let today = calendar.startOfDay(for: now)
        func includes(_ filter: HistoryDateFilter, _ date: Date) -> Bool {
            filter.contains(date, now: now, calendar: calendar)
        }
        XCTAssertTrue(includes(.all, .distantFuture))
        XCTAssertTrue(includes(.today, today))
        XCTAssertTrue(includes(.today, now.addingTimeInterval(1)))
        XCTAssertFalse(includes(.today, today.addingTimeInterval(-1)))

        for (filter, offset) in [(HistoryDateFilter.last7Days, -6), (.last30Days, -29)] {
            let start = calendar.date(byAdding: .day, value: offset, to: today)!
            XCTAssertTrue(includes(filter, start))
            XCTAssertFalse(includes(filter, start.addingTimeInterval(-1)))
            XCTAssertTrue(includes(filter, now))
            XCTAssertFalse(includes(filter, now.addingTimeInterval(1)))
        }
    }

    func testFavoritesAndExactAppFilter() {
        let favorites = HistoryQuery(favoritesOnly: true)
        XCTAssertTrue(favorites.matches(entry(favorite: true)))
        XCTAssertFalse(favorites.matches(entry()))
        let safari = HistoryQuery(sourceApp: "SAFARI")
        XCTAssertTrue(safari.matches(entry()))
        XCTAssertFalse(safari.matches(entry(app: "Safari Preview")))
        XCTAssertFalse(safari.matches(entry(app: nil)))
        XCTAssertFalse(HistoryQuery(sourceApp: "").matches(entry(app: "")))
    }

    func testCombinedFilters() {
        var query = HistoryQuery(keyword: "预算 滚动", dateFilter: .today, favoritesOnly: true, sourceApp: "Safari")
        func matches(_ item: HistorySearchEntry) -> Bool {
            query.matches(item, now: now, calendar: calendar)
        }
        XCTAssertTrue(matches(entry(favorite: true)))
        XCTAssertFalse(matches(entry()))
        XCTAssertFalse(matches(entry(app: "Mail", favorite: true)))
        XCTAssertFalse(matches(entry(date: calendar.startOfDay(for: now).addingTimeInterval(-1), favorite: true)))
        query.keyword = "邮件"
        XCTAssertFalse(matches(entry(favorite: true)))
    }

    func testHasActiveFilters() {
        XCTAssertFalse(HistoryQuery().hasActiveFilters)
        XCTAssertFalse(HistoryQuery(keyword: " \n\t").hasActiveFilters)
        XCTAssertTrue(HistoryQuery(keyword: " 预算 ").hasActiveFilters)
        XCTAssertTrue(HistoryQuery(dateFilter: .today).hasActiveFilters)
        XCTAssertTrue(HistoryQuery(favoritesOnly: true).hasActiveFilters)
        XCTAssertTrue(HistoryQuery(sourceApp: "Safari").hasActiveFilters)
        XCTAssertTrue(HistoryQuery(sourceApp: "").hasActiveFilters)
    }
}
