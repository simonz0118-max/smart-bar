import Foundation

enum AppLang: String {
    case system, en, zh, fr
}

var langOverride: AppLang = .system

func resolvedLang() -> String {
    switch langOverride {
    case .en: return "en"
    case .zh: return "zh"
    case .fr: return "fr"
    case .system:
        let pref = Locale.preferredLanguages.first?.lowercased() ?? "en"
        if pref.hasPrefix("zh") { return "zh" }
        if pref.hasPrefix("fr") { return "fr" }
        return "en"
    }
}

private let STRINGS: [String: [String: String]] = [
    "en": [
        "theme": "Theme",
        "theme.classic": "Classic (default)",
        "theme.obsidian": "Obsidian",
        "theme.liquid": "Liquid Glass (macOS 26)",
        "theme.island": "Dynamic Island",
        "theme.raycast": "Raycast",
        "theme.linear": "Linear",
        "theme.nothing": "Nothing dots",
        "size": "Size",
        "size.small": "Small",
        "size.medium": "Medium",
        "size.large": "Large",
        "showNames": "Show names",
        "language": "Language",
        "language.system": "System",
        "language.en": "English",
        "language.zh": "简体中文",
        "language.fr": "Français",
        "dashboard": "Open dashboard",
        "about": "About Smart Bar",
        "quit": "Quit",
        "about.body": "Live status bar for your AI agents.\nRight-click to change theme, size, names, and language.\nDrag the bar; it snaps to screen edges.",
        "ok": "OK",
        "emptyChat": "No messages yet",
        "online": "Online",
        "offline": "Offline",
        "busy": "Busy",
        "lastActive": "Last active",
        "unread": "Unread",
        "all": "All",
        "sentTo": "To",
        "yesterday": "Yesterday",
        "close": "Close",
        "noAgents": "No agents configured",
    ],
    "zh": [
        "theme": "主题",
        "theme.classic": "经典（默认）",
        "theme.obsidian": "曜石黑",
        "theme.liquid": "Liquid Glass（macOS 26）",
        "theme.island": "Dynamic Island",
        "theme.raycast": "Raycast",
        "theme.linear": "Linear",
        "theme.nothing": "Nothing 点阵",
        "size": "尺寸",
        "size.small": "小",
        "size.medium": "中",
        "size.large": "大",
        "showNames": "显示名字",
        "language": "语言",
        "language.system": "跟随系统",
        "language.en": "English",
        "language.zh": "简体中文",
        "language.fr": "Français",
        "dashboard": "打开看板",
        "about": "关于 Smart Bar",
        "quit": "退出",
        "about.body": "显示各个 AI 智能体的实时状态。\n右键可切换主题、尺寸、名字和语言。\n可拖动，靠近屏幕边缘会自动贴边。",
        "ok": "好",
        "emptyChat": "暂无聊天记录",
        "online": "在线",
        "offline": "离线",
        "busy": "忙碌中",
        "lastActive": "最后活跃",
        "unread": "未读",
        "all": "全部",
        "sentTo": "发给",
        "yesterday": "昨天",
        "close": "关闭",
        "noAgents": "尚未配置智能体",
    ],
    "fr": [
        "theme": "Thème",
        "theme.classic": "Classique (défaut)",
        "theme.obsidian": "Obsidienne",
        "theme.liquid": "Liquid Glass (macOS 26)",
        "theme.island": "Dynamic Island",
        "theme.raycast": "Raycast",
        "theme.linear": "Linear",
        "theme.nothing": "Nothing points",
        "size": "Taille",
        "size.small": "Petit",
        "size.medium": "Moyen",
        "size.large": "Grand",
        "showNames": "Afficher les noms",
        "language": "Langue",
        "language.system": "Système",
        "language.en": "English",
        "language.zh": "简体中文",
        "language.fr": "Français",
        "dashboard": "Ouvrir le tableau de bord",
        "about": "À propos de Smart Bar",
        "quit": "Quitter",
        "about.body": "Barre d’état en direct pour vos agents IA.\nClic droit pour changer le thème, la taille, les noms et la langue.\nFaites glisser la barre : elle s’aimante aux bords de l’écran.",
        "ok": "OK",
        "emptyChat": "Aucun message",
        "online": "En ligne",
        "offline": "Hors ligne",
        "busy": "Occupé",
        "lastActive": "Dernière activité",
        "unread": "Non lus",
        "all": "Tous",
        "sentTo": "À",
        "yesterday": "Hier",
        "close": "Fermer",
        "noAgents": "Aucun agent configuré",
    ],
]

func L(_ key: String) -> String {
    let lang = resolvedLang()
    return STRINGS[lang]?[key] ?? STRINGS["en"]?[key] ?? key
}

func loadLangOverride(defaults: UserDefaults) {
    langOverride = AppLang(rawValue: defaults.string(forKey: "lang") ?? "") ?? .system
}
