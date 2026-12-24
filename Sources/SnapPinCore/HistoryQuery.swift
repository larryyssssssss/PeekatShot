import Foundation

public enum HistoryDateFilter: String, CaseIterable, Identifiable, Codable, Sendable {
    case all, today, last7Days, last30Days

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return L10n.t("All", zh: "全部")
        case .today: return L10n.t("Today", zh: "今天")
        case .last7Days: return L10n.t("Last 7 Days", zh: "近 7 天")
        case .last30Days: return L10n.t("Last 30 Days", zh: "近 30 天")
        }
    }

    public func contains(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        switch self {
        case .all:
            return true
        case .today:
            return calendar.isDate(date, inSameDayAs: now)
        case .last7Days, .last30Days:
            let offset = self == .last7Days ? -6 : -29
            guard let start = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))
            else { return false }
            return date >= start && date <= now
        }
    }
}

public struct HistorySearchEntry: Sendable {
    public let createdAt: Date
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let sourceTitle: String
    public let ocrText: String?
    public let sourceAppName: String?
    public let isFavorite: Bool

    public init(createdAt: Date, pixelWidth: Int, pixelHeight: Int, sourceTitle: String,
                ocrText: String?, sourceAppName: String?, isFavorite: Bool) {
        self.createdAt = createdAt
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.sourceTitle = sourceTitle
        self.ocrText = ocrText
        self.sourceAppName = sourceAppName
        self.isFavorite = isFavorite
    }
}

public struct HistoryQuery: Equatable, Sendable {
    public var keyword: String
    public var dateFilter: HistoryDateFilter
    public var favoritesOnly: Bool
    public var sourceApp: String?

    public init(keyword: String = "", dateFilter: HistoryDateFilter = .all,
                favoritesOnly: Bool = false, sourceApp: String? = nil) {
        self.keyword = keyword
        self.dateFilter = dateFilter
        self.favoritesOnly = favoritesOnly
        self.sourceApp = sourceApp
    }

    public var hasActiveFilters: Bool {
        dateFilter != .all || favoritesOnly || sourceApp != nil || keyword.contains { !$0.isWhitespace }
    }

    public func matches(_ entry: HistorySearchEntry, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        if favoritesOnly && !entry.isFavorite { return false }
        if let sourceApp {
            guard let name = entry.sourceAppName, !name.isEmpty,
                  name.caseInsensitiveCompare(sourceApp) == .orderedSame else { return false }
        }
        guard dateFilter.contains(entry.createdAt, now: now, calendar: calendar) else { return false }

        let terms = keyword.split(whereSeparator: \.isWhitespace)
        guard !terms.isEmpty else { return true }
        let fields = [
            entry.ocrText ?? "", entry.sourceTitle, entry.sourceAppName ?? "",
            "\(entry.pixelWidth)x\(entry.pixelHeight)", "\(entry.pixelWidth)×\(entry.pixelHeight)"
        ]
        return terms.allSatisfy { term in
            fields.contains { $0.range(of: term, options: .caseInsensitive) != nil }
        }
    }
}
