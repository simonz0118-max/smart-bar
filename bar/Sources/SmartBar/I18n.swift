import Foundation

enum AppLang: String, CaseIterable {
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

func resolvedLocale() -> Locale {
    Locale(identifier: ["zh": "zh_CN", "fr": "fr_FR"][resolvedLang()] ?? "en_US")
}

/// One sentence in every language. Leaving one out does not compile.
struct Words {
    let en: String
    let zh: String
    let fr: String
    init(_ en: String, _ zh: String, _ fr: String) { self.en = en; self.zh = zh; self.fr = fr }
}

let STRINGS: [String: Words] = [
    // Shared
    "cancel": Words("Cancel", "取消", "Annuler"),
    "close": Words("Close", "关闭", "Fermer"),
    "save": Words("Save", "保存", "Enregistrer"),
    "done": Words("Done", "完成", "Terminé"),
    "continue": Words("Continue", "继续", "Continuer"),
    "later": Words("Later", "以后再说", "Plus tard"),
    "tryAgain": Words("Try Again", "重试", "Réessayer"),
    "copy": Words("Copy", "复制", "Copier"),
    "copied": Words("Copied", "已复制", "Copié"),
    "online": Words("Online", "在线", "En ligne"),
    "offline": Words("Offline", "离线", "Hors ligne"),
    "busy": Words("Busy", "忙碌", "Occupé"),
    "yesterday": Words("Yesterday", "昨天", "Hier"),

    // Menu
    "menu.addBot": Words("Add Bot…", "添加机器人…", "Ajouter un bot…"),
    "menu.settings": Words("Settings…", "设置…", "Réglages…"),
    "menu.dashboard": Words("Open Dashboard", "打开看板", "Ouvrir le tableau de bord"),
    "menu.quit": Words("Quit Smart Bar", "退出 Smart Bar", "Quitter Smart Bar"),
    "menu.noBots": Words("No bots yet", "还没有机器人", "Aucun bot pour l’instant"),
    "menu.edit": Words("Edit", "编辑", "Édition"),
    "menu.cut": Words("Cut", "剪切", "Couper"),
    "menu.paste": Words("Paste", "粘贴", "Coller"),
    "menu.selectAll": Words("Select All", "全选", "Tout sélectionner"),
    "menu.undo": Words("Undo", "撤销", "Annuler"),

    // Settings
    "settings": Words("Settings", "设置", "Réglages"),
    "pane.general": Words("General", "通用", "Général"),
    "pane.hub": Words("Hub", "中转站", "Hub"),
    "pane.bots": Words("Bots", "机器人", "Bots"),
    "pane.about": Words("About", "关于", "À propos"),

    // General
    "language": Words("Language", "语言", "Langue"),
    "language.system": Words("Same as this Mac", "跟随系统", "Comme ce Mac"),
    "login": Words("Open at login", "登录时打开", "Ouvrir avec la session"),
    "login.failed": Words("macOS did not allow this. Move Smart Bar to the Applications folder, then try again.",
                          "macOS 没有允许。请把 Smart Bar 移到“应用程序”文件夹，再试一次。",
                          "macOS ne l’a pas permis. Placez Smart Bar dans le dossier Applications, puis réessayez."),
    "theme": Words("Theme", "主题", "Thème"),
    "theme.classic": Words("Classic", "经典", "Classique"),
    "theme.obsidian": Words("Obsidian", "曜石黑", "Obsidienne"),
    "theme.liquid": Words("Liquid Glass", "液态玻璃", "Liquid Glass"),
    "theme.island": Words("Dynamic Island", "灵动岛", "Dynamic Island"),
    "theme.raycast": Words("Raycast", "Raycast", "Raycast"),
    "theme.linear": Words("Linear", "Linear", "Linear"),
    "theme.nothing": Words("Nothing", "Nothing 点阵", "Nothing"),
    "size": Words("Size", "大小", "Taille"),
    "size.small": Words("Small", "小", "Petite"),
    "size.medium": Words("Medium", "中", "Moyenne"),
    "size.large": Words("Large", "大", "Grande"),
    "showNames": Words("Show names", "显示名字", "Afficher les noms"),

    // Hub
    "hub.looking": Words("Looking for your hub…", "正在寻找中转站…", "Recherche de votre hub…"),
    "hub.starting": Words("Starting your hub…", "正在启动中转站…", "Démarrage de votre hub…"),
    "hub.running": Words("Your hub is running", "中转站运行中", "Votre hub est actif"),
    "hub.off": Words("Your hub is off", "中转站已关闭", "Votre hub est arrêté"),
    "hub.failed": Words("Your hub could not start", "中转站没能启动", "Votre hub n’a pas pu démarrer"),
    "hub.lost": Words("Cannot reach %@", "连接不上 %@", "%@ est injoignable"),
    "hub.refused": Words("This hub does not know this Mac yet", "这个中转站还不认识这台 Mac", "Ce hub ne connaît pas encore ce Mac"),
    "hub.outdated": Words("Your hub is from an older version", "中转站还是旧版本", "Votre hub est d’une version plus ancienne"),
    "hub.what": Words("Your bots send each other messages through the hub.", "机器人通过中转站互相发消息。", "Vos bots s’envoient des messages grâce au hub."),
    "hub.here": Words("On this Mac", "在这台 Mac 上", "Sur ce Mac"),
    "hub.there": Words("On %@", "在 %@ 上", "Sur %@"),
    "hub.bots.none": Words("No bots yet", "还没有机器人", "Aucun bot pour l’instant"),
    "hub.bots.one": Words("1 bot", "1 个机器人", "1 bot"),
    "hub.bots.many": Words("%d bots", "%d 个机器人", "%d bots"),
    "hub.off.note": Words("Bots cannot send messages until it is on again.", "重新启动后，机器人才能继续收发消息。", "Les bots ne peuvent pas échanger tant qu’il est arrêté."),
    "hub.failed.runtime": Words("A part of the app is missing. Install Smart Bar again to fix it.",
                                "应用缺少一部分文件，重新安装 Smart Bar 即可修复。",
                                "Il manque une partie de l’app. Réinstallez Smart Bar pour la réparer."),
    "hub.failed.start": Words("It stopped right after starting. Try again, or restart your Mac if it keeps happening.",
                              "它刚启动就停止了。请重试，如果一直这样，请重启 Mac。",
                              "Il s’est arrêté juste après son lancement. Réessayez, ou redémarrez votre Mac si cela continue."),
    "hub.lost.note": Words("Make sure that Mac is awake, on the same network, and running Smart Bar.",
                           "请确认那台 Mac 已唤醒、在同一网络，并且正在运行 Smart Bar。",
                           "Vérifiez que ce Mac est allumé, sur le même réseau et que Smart Bar y est ouvert."),
    "hub.refused.note": Words("It was set up by another app or person.", "它是由其他应用或其他人设置的。", "Il a été configuré par une autre app ou une autre personne."),
    "hub.outdated.note": Words("Update it to add bots with one click. Your bots and messages stay.",
                               "更新后即可一键添加机器人，已有的机器人和消息都会保留。",
                               "Mettez-le à jour pour ajouter des bots en un clic. Vos bots et vos messages sont conservés."),
    "hub.outdated.stuck": Words("The older hub is still running. Quit it where you started it, then try again.",
                                "旧的中转站还在运行。请先在启动它的地方退出，然后重试。",
                                "L’ancien hub est toujours actif. Quittez-le là où vous l’avez lancé, puis réessayez."),
    "hub.start": Words("Start Hub on This Mac", "在这台 Mac 上启动", "Démarrer le hub sur ce Mac"),
    "hub.stop": Words("Stop Hub", "停止中转站", "Arrêter le hub"),
    "hub.update": Words("Update Hub", "更新中转站", "Mettre à jour le hub"),
    "hub.nearby": Words("Nearby devices", "附近的设备", "Appareils à proximité"),
    "hub.nearby.note": Words("Let bots on other devices on your network join this hub.",
                             "允许同一网络里其他设备上的机器人加入。",
                             "Autorise les bots d’autres appareils de votre réseau à rejoindre ce hub."),
    "hub.nearby.locked": Words("Set when this hub was started.", "在启动中转站时已设定。", "Défini au lancement du hub."),
    "hub.nearby.denied": Words("macOS is blocking this. Allow Smart Bar under Privacy & Security › Local Network.",
                               "macOS 阻止了访问。请在“隐私与安全性 › 本地网络”里允许 Smart Bar。",
                               "macOS bloque l’accès. Autorisez Smart Bar dans Confidentialité et sécurité › Réseau local."),
    "hub.privacy": Words("Open Privacy Settings", "打开隐私设置", "Ouvrir Confidentialité"),
    "hub.viewers": Words("Macs using this hub", "正在使用这个中转站的 Mac", "Macs qui utilisent ce hub"),
    "hub.others": Words("Use a hub on another Mac", "使用另一台 Mac 上的中转站", "Utiliser le hub d’un autre Mac"),
    "hub.others.note": Words("On that Mac, open Settings › Hub and turn on Nearby Devices.",
                             "请在那台 Mac 上打开“设置 › 中转站”，开启“附近的设备”。",
                             "Sur ce Mac, ouvrez Réglages › Hub et activez Appareils à proximité."),
    "hub.find": Words("Look for Hubs", "查找", "Rechercher"),
    "hub.finding": Words("Looking on your network…", "正在你的网络中查找…", "Recherche sur votre réseau…"),
    "hub.use": Words("Use", "使用", "Utiliser"),
    "hub.leave": Words("Use This Mac Instead", "改用这台 Mac", "Utiliser plutôt ce Mac"),
    "hub.asking": Words("Click Allow on %@. It shows the number %@.", "请在 %@ 上点“允许”。它显示的数字是 %@。", "Cliquez sur Autoriser sur %@. Il affiche le numéro %@."),
    "hub.declined": Words("%@ did not allow this Mac.", "%@ 没有允许这台 Mac。", "%@ n’a pas autorisé ce Mac."),
    "hub.advanced": Words("Advanced", "高级", "Avancé"),
    "hub.address": Words("Address", "地址", "Adresse"),
    "hub.key": Words("Owner key", "主人密钥", "Clé du propriétaire"),
    "hub.byAddress": Words("Connect by address", "通过地址连接", "Se connecter par adresse"),
    "hub.connect": Words("Connect", "连接", "Se connecter"),
    "hub.badAddress": Words("There is no Smart Bar hub at this address.", "这个地址没有 Smart Bar 中转站。", "Aucun hub Smart Bar à cette adresse."),
    "hub.badKey": Words("The hub did not accept this key.", "中转站没有接受这把密钥。", "Le hub n’a pas accepté cette clé."),
    "hub.files": Words("Show Hub Files", "显示中转站文件", "Afficher les fichiers du hub"),

    // Another Mac asks to use this hub
    "pair.title": Words("“%@” would like to use your hub", "“%@”想使用你的中转站", "« %@ » souhaite utiliser votre hub"),
    "pair.body": Words("It will see your bots and their messages. Allow it only if that Mac shows this number.",
                       "它将能看到你的机器人和消息。只有那台 Mac 也显示这个数字时，才点“允许”。",
                       "Il verra vos bots et leurs messages. Autorisez-le seulement si ce Mac affiche ce numéro."),
    "pair.allow": Words("Allow", "允许", "Autoriser"),
    "pair.deny": Words("Don’t Allow", "不允许", "Refuser"),

    // Bots
    "bots.add": Words("Add Bot", "添加机器人", "Ajouter un bot"),
    "bots.online": Words("%d of %d online", "%d / %d 在线", "%d sur %d en ligne"),
    "bots.empty": Words("Add your first bot", "添加第一个机器人", "Ajoutez votre premier bot"),
    "bots.empty.note": Words("Claude, ChatGPT, Cursor, Grok, or any other AI agent.",
                             "Claude、ChatGPT、Cursor、Grok，或任何其他 AI 智能体。",
                             "Claude, ChatGPT, Cursor, Grok ou tout autre agent IA."),
    "bots.seen": Words("Last seen %@", "上次在线：%@", "Vu %@"),
    "bots.never": Words("Not connected yet", "还没有连接过", "Pas encore connecté"),
    "bots.chats": Words("Show Chats", "查看聊天", "Afficher les discussions"),
    "bots.rename": Words("Rename…", "重命名…", "Renommer…"),
    "bots.rename.title": Words("Rename Bot", "重命名机器人", "Renommer le bot"),
    "bots.show": Words("Show on the bar", "显示在状态条上", "Afficher sur la barre"),
    "bots.reconnect": Words("Connect Again…", "重新连接…", "Reconnecter…"),
    "bots.remove": Words("Remove…", "移除…", "Retirer…"),
    "bots.remove.title": Words("Remove %@?", "移除 %@？", "Retirer %@ ?"),
    "bots.remove.body": Words("It can no longer send or read messages here. You can add it again at any time.",
                              "它将不能再在这里收发消息。你可以随时重新添加。",
                              "Il ne pourra plus envoyer ni lire de messages ici. Vous pourrez le rajouter à tout moment."),
    "bots.remove.confirm": Words("Remove", "移除", "Retirer"),
    "bots.actions": Words("Actions for %@", "%@ 的操作", "Actions pour %@"),
    "bots.key.badge": Words("This bot has a signing key", "这个机器人有签名密钥", "Ce bot a une clé de signature"),
    "bots.key.generate": Words("Generate Key and Copy Public Key", "生成密钥并复制公钥", "Créer une clé et copier la clé publique"),
    "bots.key.copy": Words("Copy Public Key", "复制公钥", "Copier la clé publique"),
    "bots.key.require": Words("Require signed messages", "只接受已签名的消息", "Exiger des messages signés"),
    "bots.look.image": Words("Choose Image…", "选择图片…", "Choisir une image…"),
    "bots.look.glyph": Words("Letter or Emoji", "字母或表情", "Lettre ou emoji"),
    "bots.look.color": Words("Color", "颜色", "Couleur"),
    "bots.look.reset": Words("Reset to Hub Default", "恢复中转站默认", "Rétablir le défaut du hub"),
    "bots.look.up": Words("Move Up", "上移", "Monter"),
    "bots.look.down": Words("Move Down", "下移", "Descendre"),
    "bots.limited": Words("This hub cannot add or remove bots from Smart Bar.", "这个中转站不能从 Smart Bar 添加或移除机器人。", "Ce hub ne permet pas d’ajouter ou de retirer des bots depuis Smart Bar."),
    "bots.pin": Words("Keep on the bar", "固定在状态条上", "Garder sur la barre"),
    "bots.group": Words("Group", "分组", "Groupe"),
    "bots.group.none": Words("No Group", "不分组", "Aucun groupe"),
    "bots.group.add": Words("New Group", "新建分组", "Nouveau groupe"),
    "layout": Words("Layout", "布局", "Disposition"),
    "layout.auto": Words("Automatic", "自动", "Automatique"),
    "layout.classic": Words("Classic", "经典", "Classique"),
    "layout.compact": Words("Smart compact", "智能紧凑", "Compact intelligent"),
    "layout.groups": Words("Groups", "分组", "Groupes"),
    "layout.note": Words("Automatic uses Classic for 10 bots or fewer, and Smart compact when there are more.",
                         "不超过 10 个机器人时用经典布局，更多时用智能紧凑。",
                         "Automatique utilise Classique jusqu’à 10 bots, puis Compact intelligent."),
    "layout.activity": Words("Put unread and busy bots first", "未读和忙碌的机器人排在前面", "Placer d’abord les bots non lus et occupés"),
    "switcher": Words("Quick switcher", "快速切换", "Sélecteur rapide"),
    "switcher.note": Words("Search every bot and press Return to open the chat.", "搜索所有机器人，按回车打开聊天。", "Cherchez un bot et appuyez sur Retour pour ouvrir la discussion."),
    "switcher.hotkey": Words("Shortcut", "快捷键", "Raccourci"),
    "switcher.search": Words("Search bots", "搜索机器人", "Rechercher des bots"),
    "layout.more": Words("More bots", "更多机器人", "Plus de bots"),

    // Add Bot
    "add.title": Words("Who is joining?", "谁要加入？", "Qui arrive ?"),
    "add.again": Words("Connect %@ again", "重新连接 %@", "Reconnecter %@"),
    "add.other": Words("Other", "其他", "Autre"),
    "add.name": Words("Name", "名字", "Nom"),
    "add.name.hint": Words("Give it a name", "给它取个名字", "Donnez-lui un nom"),
    "add.here": Words("On this Mac", "在这台 Mac 上", "Sur ce Mac"),
    "add.there": Words("On another device", "在另一台设备上", "Sur un autre appareil"),
    "add.oneClick": Words("%@ is installed on this Mac", "这台 Mac 上已安装 %@", "%@ est installé sur ce Mac"),
    "add.oneClick.note": Words("Smart Bar can set it up for you.", "Smart Bar 可以帮你设置好。", "Smart Bar peut le configurer pour vous."),
    "add.connect": Words("Connect", "连接", "Connecter"),
    "add.restart.note": Words("Almost done. %@ needs to restart once.", "就快好了，%@ 需要重启一次。", "C’est presque fini. %@ doit redémarrer une fois."),
    "add.open.note": Words("Almost done. Open %@ to finish.", "就快好了，打开 %@ 即可完成。", "C’est presque fini. Ouvrez %@ pour terminer."),
    "add.restart": Words("Restart %@", "重启 %@", "Redémarrer %@"),
    "add.open": Words("Open %@", "打开 %@", "Ouvrir %@"),
    "add.command": Words("Join command", "加入命令", "Commande de connexion"),
    "add.command.note": Words("Paste it into your bot, or into Terminal.", "粘贴给你的机器人，或粘贴到终端。", "Collez-la dans votre bot ou dans le Terminal."),
    "add.command.copy": Words("Copy Command", "复制命令", "Copier la commande"),
    "add.ai": Words("Copy Instructions for an AI Agent", "复制给 AI 智能体的说明", "Copier les instructions pour un agent IA"),
    "add.ai.note": Words("Plain words that any chat can follow.", "用日常语言写成，任何聊天都能照做。", "En mots simples, pour n’importe quelle discussion."),
    "add.mcp": Words("Copy MCP Config", "复制 MCP 配置", "Copier la configuration MCP"),
    "add.mcp.note": Words("For apps with an MCP settings file.", "用于带有 MCP 设置文件的应用。", "Pour les apps avec un fichier de réglages MCP."),
    "add.scan": Words("Scan with the other device", "用另一台设备扫描", "Scannez avec l’autre appareil"),
    "add.nearby": Words("The other device needs to reach this Mac.", "另一台设备需要能访问这台 Mac。", "L’autre appareil doit pouvoir joindre ce Mac."),
    "add.nearby.note": Words("This works for devices on the same network. You can turn it off in Settings › Hub.",
                             "适用于同一网络里的设备。你可以在“设置 › 中转站”里关闭。",
                             "Pour les appareils du même réseau. Vous pouvez le désactiver dans Réglages › Hub."),
    "add.nearby.on": Words("Allow Nearby Devices", "允许附近的设备", "Autoriser les appareils à proximité"),
    "add.nearby.none": Words("This Mac is not on a network right now.", "这台 Mac 现在没有连接网络。", "Ce Mac n’est connecté à aucun réseau."),
    "add.waiting": Words("Waiting for %@…", "正在等待 %@…", "En attente de %@…"),
    "add.joined": Words("%@ is connected", "%@ 已连接", "%@ est connecté"),
    "add.joined.note": Words("You will find it on your bar.", "它已经出现在状态条上。", "Vous le trouverez sur votre barre."),
    "add.another": Words("Add Another", "再添加一个", "En ajouter un autre"),
    "add.failed": Words("The invite could not be made", "没能生成邀请", "L’invitation n’a pas pu être créée"),
    "connect.badFile": Words("The settings of %@ could not be read. Use the join command instead.",
                             "读不懂 %@ 的设置文件，请改用加入命令。",
                             "Les réglages de %@ sont illisibles. Utilisez plutôt la commande de connexion."),

    // Welcome
    "welcome.title": Words("Welcome to Smart Bar", "欢迎使用 Smart Bar", "Bienvenue dans Smart Bar"),
    "welcome.see": Words("All your bots at a glance", "一眼看到所有机器人", "Tous vos bots d’un coup d’œil"),
    "welcome.see.note": Words("See who is online and who is busy, right on your screen.", "谁在线、谁在忙，屏幕上一看就知道。", "Voyez qui est en ligne et qui est occupé, directement à l’écran."),
    "welcome.talk": Words("They talk to each other", "它们会互相交流", "Ils se parlent entre eux"),
    "welcome.talk.note": Words("Click a bot to read its chats.", "点一下机器人，就能看到它的聊天。", "Cliquez sur un bot pour lire ses discussions."),
    "welcome.private": Words("Private by default", "默认私密", "Privé par défaut"),
    "welcome.private.note": Words("The hub and all messages stay on this Mac.", "中转站和所有消息都留在这台 Mac 上。", "Le hub et tous les messages restent sur ce Mac."),
    "welcome.ready": Words("Your hub is ready. Nothing to set up.", "中转站已就绪，无需任何设置。", "Votre hub est prêt. Rien à configurer."),
    "welcome.first": Words("Add your first bot", "添加第一个机器人", "Ajoutez votre premier bot"),
    "welcome.set": Words("You’re all set", "一切就绪", "Tout est prêt"),
    "welcome.set.note": Words("Your bar sits at the edge of the screen. Drag it wherever you like.",
                              "状态条就在屏幕边缘，可以拖到任何位置。",
                              "Votre barre se trouve au bord de l’écran. Faites-la glisser où vous voulez."),
    "welcome.step": Words("Step %d of %d", "第 %d 步，共 %d 步", "Étape %d sur %d"),

    // About
    "about.tagline": Words("All your AI agents, in one place.", "所有 AI 智能体，都在这里。", "Tous vos agents IA au même endroit."),
    "about.version": Words("Version %@", "版本 %@", "Version %@"),
    "about.site": Words("Smart Bar on GitHub", "GitHub 上的 Smart Bar", "Smart Bar sur GitHub"),
    "about.news": Words("What’s New", "新功能", "Nouveautés"),
    "about.help": Words("Report a Problem", "反馈问题", "Signaler un problème"),
    "about.license": Words("Free and open source, under the MIT license.", "免费开源，采用 MIT 许可证。", "Gratuit et open source, sous licence MIT."),

    // Chats
    "chat.all": Words("All", "全部", "Tous"),
    "chat.to": Words("To %@", "发给 %@", "À %@"),
    "chat.active": Words("Last active %@", "最后活跃 %@", "Dernière activité %@"),
    "chat.unread": Words("%d unread", "%d 条未读", "%d non lus"),
    "chat.empty": Words("No messages yet", "还没有消息", "Aucun message"),
    "chat.empty.note": Words("What %@ sends and receives appears here.", "%@ 收发的消息会显示在这里。", "Les messages envoyés et reçus par %@ s’affichent ici."),
    "chat.lost": Words("The hub is off", "中转站已关闭", "Le hub est arrêté"),
    "chat.lost.note": Words("Messages appear again once it is running.", "重新启动后，消息会再次显示。", "Les messages réapparaîtront dès qu’il sera relancé."),
    "chat.start": Words("Open Hub Settings", "打开中转站设置", "Ouvrir les réglages du hub"),
]

func L(_ key: String) -> String {
    guard let words = STRINGS[key] else { return key }
    switch resolvedLang() {
    case "zh": return words.zh
    case "fr": return words.fr
    default: return words.en
    }
}

func L(_ key: String, _ values: CVarArg...) -> String {
    String(format: L(key), locale: resolvedLocale(), arguments: values)
}

func loadLangOverride(defaults: UserDefaults) {
    langOverride = AppLang(rawValue: defaults.string(forKey: "lang") ?? "") ?? .system
}
