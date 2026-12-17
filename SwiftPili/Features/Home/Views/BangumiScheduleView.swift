import Foundation

enum BangumiTimelineCategory: Int, CaseIterable, Identifiable, Sendable {
    case anime = 1
    case guochuang = 4

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .anime: String(localized: "Anime")
        case .guochuang: String(localized: "Guochuang")
        }
    }
}

enum BangumiScheduleWindow {
    struct TimeGroup: Identifiable, Equatable, Sendable {
        let pubTime: String
        let episodes: [TimelineEpisode]

        var id: String { pubTime }
    }

    static func selectWeekDays(from days: [PGCTimelineDay]) -> [PGCTimelineDay] {
        let sorted = days.sorted { lhs, rhs in
            if lhs.dateTs != rhs.dateTs { return lhs.dateTs < rhs.dateTs }
            if lhs.date != rhs.date { return lhs.date < rhs.date }
            return lhs.dayOfWeek < rhs.dayOfWeek
        }
        var deduplicated: [PGCTimelineDay] = []
        var indexByKey: [String: Int] = [:]
        for day in sorted {
            let key = day.dateTs > 0 ? "ts:\(day.dateTs)" : "id:\(day.id)"
            if let existingIndex = indexByKey[key] {
                let existing = deduplicated[existingIndex]
                let prefersIncoming = (!existing.isTodayDay && day.isTodayDay)
                    || (existing.isTodayDay == day.isTodayDay && existing.episodes.isEmpty && !day.episodes.isEmpty)
                if prefersIncoming {
                    deduplicated[existingIndex] = day
                }
            } else {
                indexByKey[key] = deduplicated.count
                deduplicated.append(day)
            }
        }
        guard deduplicated.count > 7 else { return deduplicated }
        if let todayIndex = deduplicated.firstIndex(where: \.isTodayDay) {
            let weekdayOffset = max(0, min(6, deduplicated[todayIndex].dayOfWeek - 1))
            let preferredStart = todayIndex - weekdayOffset
            let clampedStart = max(0, min(deduplicated.count - 7, preferredStart))
            return Array(deduplicated[clampedStart..<(clampedStart + 7)])
        }
        return Array(deduplicated.prefix(7))
    }

    static func defaultSelectedDayID(in days: [PGCTimelineDay]) -> String? {
        days.first(where: \.isTodayDay)?.id ?? days.first?.id
    }

    static func groupByTime(_ episodes: [TimelineEpisode]) -> [TimeGroup] {
        let sorted = episodes.sorted { lhs, rhs in
            if lhs.pubTs != rhs.pubTs { return lhs.pubTs < rhs.pubTs }
            if lhs.pubTime != rhs.pubTime { return lhs.pubTime < rhs.pubTime }
            return lhs.seasonId < rhs.seasonId
        }
        var groups: [TimeGroup] = []
        var indexByTime: [String: Int] = [:]
        for episode in sorted {
            let key = episode.pubTime.isEmpty ? "--:--" : episode.pubTime
            if let index = indexByTime[key] {
                let updated = groups[index].episodes + [episode]
                groups[index] = TimeGroup(pubTime: key, episodes: updated)
            } else {
                indexByTime[key] = groups.count
                groups.append(TimeGroup(pubTime: key, episodes: [episode]))
            }
        }
        return groups
    }

    static func weekdayShortLabel(for dayOfWeek: Int) -> String {
        switch dayOfWeek {
        case 1: String(localized: "Mon")
        case 2: String(localized: "Tue")
        case 3: String(localized: "Wed")
        case 4: String(localized: "Thu")
        case 5: String(localized: "Fri")
        case 6: String(localized: "Sat")
        case 7: String(localized: "Sun")
        default: ""
        }
    }
}
