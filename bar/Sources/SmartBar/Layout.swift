import Foundation

enum BarLayout: String, CaseIterable {
    case automatic, classic, compact, groups
    var title: String {
        switch self {
        case .automatic: return L("layout.auto")
        case .classic: return L("layout.classic")
        case .compact: return L("layout.compact")
        case .groups: return L("layout.groups")
        }
    }
}

struct BarBot: Equatable {
    var id: String
    var unread: Int
    var busy: Bool
    var online: Bool
    var pinned: Bool
    var group: String
}

/// Which faces the bar shows. Classic lists every bot. The other layouts keep the bar short.
enum BarSlots {
    static let more = "__more"
    static let groupPrefix = "__group:"

    static func isFolder(_ id: String) -> Bool { id == more || id.hasPrefix(groupPrefix) }
    static func groupName(_ id: String) -> String { String(id.dropFirst(groupPrefix.count)) }

    static func resolved(_ choice: BarLayout, count: Int) -> BarLayout {
        if choice == .automatic { return count > 10 ? .compact : .classic }
        return choice
    }

    /// Height of the classic capsule on a vertical edge, medium size, names shown.
    static func barHeight(slots: Int) -> CGFloat {
        let count = max(slots, 1)
        return (44 + CGFloat(count) * 76) * 0.7
    }

    static func visible(_ bots: [BarBot], layout: BarLayout, expandedGroup: String?, byActivity: Bool, screen: CGFloat = 900) -> [String] {
        let ordered = byActivity ? bots.sorted(by: activityFirst) : bots
        let mode = resolved(layout, count: bots.count)
        let budget = maxSlots(screen: screen)
        switch mode {
        case .classic, .automatic:
            return ordered.map(\.id)
        case .compact:
            return compact(ordered, budget: budget)
        case .groups:
            return grouped(ordered, expanded: expandedGroup, budget: budget)
        }
    }

    static func maxSlots(screen: CGFloat) -> Int {
        var n = 1
        while barHeight(slots: n + 1) <= screen - 16 { n += 1 }
        return n
    }

    private static func activityFirst(_ a: BarBot, _ b: BarBot) -> Bool {
        let sa = (a.unread > 0 ? 4 : 0) + (a.busy ? 2 : 0) + (a.online ? 1 : 0) + (a.pinned ? 8 : 0)
        let sb = (b.unread > 0 ? 4 : 0) + (b.busy ? 2 : 0) + (b.online ? 1 : 0) + (b.pinned ? 8 : 0)
        if sa != sb { return sa > sb }
        return a.id < b.id
    }

    private static func compact(_ bots: [BarBot], budget: Int) -> [String] {
        let featured = bots.filter { $0.pinned || $0.unread > 0 || $0.busy || $0.online }
        let rest = bots.filter { bot in !featured.contains(where: { $0.id == bot.id }) }
        let cap = max(1, min(10, budget - 1))
        var shown = Array(featured.prefix(cap))
        if shown.count < cap {
            shown += rest.prefix(cap - shown.count)
        }
        let hidden = bots.count - shown.count
        var ids = shown.map(\.id)
        if hidden > 0 { ids.append(more) }
        return ids
    }

    private static func grouped(_ bots: [BarBot], expanded: String?, budget: Int) -> [String] {
        var ids: [String] = []
        var seen = Set<String>()
        for bot in bots where bot.group.isEmpty {
            ids.append(bot.id)
        }
        for bot in bots where !bot.group.isEmpty && seen.insert(bot.group).inserted {
            let folder = groupPrefix + bot.group
            ids.append(folder)
            if expanded == bot.group {
                ids += bots.filter { $0.group == bot.group }.map(\.id)
            }
        }
        if ids.count > budget {
            let keep = Array(ids.prefix(budget - 1))
            return keep + [more]
        }
        return ids
    }
}
