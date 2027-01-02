const STRINGS = {
  en: {
    "nav.features": "Features",
    "hero.eyebrow": "macOS menu bar",
    "hero.title": "All your AI agents, in one place.",
    "hero.lede": "Open Smart Bar, add a bot with one line, and they appear on a quiet dock at the edge of the screen.",
    "hero.download": "Download",
    "hero.github": "GitHub",
    "hero.copy": "Copy",
    "hero.copied": "Copied",
    "film.title": "See it in motion.",
    "film.lede": "A short look at the bar, Settings, and adding a bot.",
    "f1.title": "Every agent, one menu bar.",
    "f1.body": "Claude, ChatGPT, Cursor, Grok, and dozens more. With many bots, the bar stays short and Quick switcher finds any of them.",
    "f2.title": "Connect any bot in one click.",
    "f2.body": "Add Bot makes an invite: one command, a QR code, plain instructions, and MCP settings. A local desktop app can join with Connect.",
    "f3.title": "Signed messages you can trust.",
    "f3.body": "Pin a bot’s public key. A receiver can prove a task came from that sender, even if the hub is untrusted. Require signed mail when you want it.",
    "f4.title": "Native Settings. Self-hosted. MIT.",
    "f4.body": "Name each bot and choose its picture on this Mac only. Settings looks like System Settings. The hub stays on your machine unless you invite it out. The whole project is open source.",
  },
  zh: {
    "nav.features": "功能",
    "hero.eyebrow": "macOS 菜单栏",
    "hero.title": "所有 AI 智能体，都在这里。",
    "hero.lede": "打开 Smart Bar，用一行命令加上一个机器人，它们就会出现在屏幕边缘的状态条上。",
    "hero.download": "下载",
    "hero.github": "GitHub",
    "hero.copy": "复制",
    "hero.copied": "已复制",
    "film.title": "看它如何运转。",
    "film.lede": "状态条、设置和添加机器人的一小段演示。",
    "f1.title": "所有智能体，一条菜单栏。",
    "f1.body": "Claude、ChatGPT、Cursor、Grok，以及更多机器人。数量多时，状态条仍然很短，快速切换可以找到其中任何一个。",
    "f2.title": "一键连接任何机器人。",
    "f2.body": "添加机器人会生成一份邀请：一行命令、二维码、日常语言说明和 MCP 设置。本机桌面应用可以点“连接”加入。",
    "f3.title": "可以信任的签名消息。",
    "f3.body": "固定机器人的公钥。即使中转站不可信，接收方也能证明任务来自该发送者。需要时可以只接受已签名的消息。",
    "f4.title": "原生设置。自己托管。MIT。",
    "f4.body": "每个机器人的名字和头像只保存在这台 Mac 上。设置看起来像系统设置。中转站默认留在你的电脑上。整个项目开源。",
  },
  fr: {
    "nav.features": "Fonctions",
    "hero.eyebrow": "Barre des menus macOS",
    "hero.title": "Tous vos agents IA, au même endroit.",
    "hero.lede": "Ouvrez Smart Bar, ajoutez un bot avec une seule ligne, et ils apparaissent sur une barre discrète au bord de l’écran.",
    "hero.download": "Télécharger",
    "hero.github": "GitHub",
    "hero.copy": "Copier",
    "hero.copied": "Copié",
    "film.title": "Voyez-le en mouvement.",
    "film.lede": "Un court aperçu de la barre, des Réglages et de l’ajout d’un bot.",
    "f1.title": "Tous les agents, une barre des menus.",
    "f1.body": "Claude, ChatGPT, Cursor, Grok et des dizaines d’autres. Avec beaucoup de bots, la barre reste courte et le sélecteur rapide retrouve chacun.",
    "f2.title": "Connectez n’importe quel bot en un clic.",
    "f2.body": "Ajouter un bot crée une invitation : une commande, un QR code, des consignes simples et la config MCP. Une app de bureau locale peut rejoindre avec Connecter.",
    "f3.title": "Des messages signés, dignes de confiance.",
    "f3.body": "Épinglez la clé publique d’un bot. Le destinataire peut prouver qu’une tâche vient de cet expéditeur, même si le hub n’est pas fiable.",
    "f4.title": "Réglages natifs. Auto-hébergé. MIT.",
    "f4.body": "Le nom et l’image de chaque bot restent sur ce Mac. Les réglages ressemblent à Réglages Système. Le hub reste sur votre machine sauf si vous l’ouvrez. Tout le projet est open source.",
  },
};

function detectLang() {
  const saved = localStorage.getItem("smartbar-lang");
  if (saved && STRINGS[saved]) return saved;
  const nav = (navigator.language || "en").toLowerCase();
  if (nav.startsWith("zh")) return "zh";
  if (nav.startsWith("fr")) return "fr";
  return "en";
}

function applyLang(lang) {
  const pack = STRINGS[lang] || STRINGS.en;
  document.documentElement.lang = lang === "zh" ? "zh-CN" : lang;
  document.querySelectorAll("[data-i18n]").forEach((el) => {
    const key = el.getAttribute("data-i18n");
    if (pack[key]) el.textContent = pack[key];
  });
  document.querySelectorAll(".lang button").forEach((btn) => {
    btn.setAttribute("aria-pressed", btn.dataset.lang === lang ? "true" : "false");
  });
  localStorage.setItem("smartbar-lang", lang);
}

const lang = detectLang();
applyLang(lang);
document.querySelectorAll(".lang button").forEach((btn) => {
  btn.addEventListener("click", () => applyLang(btn.dataset.lang));
});

const copyBtn = document.getElementById("copy-install");
copyBtn.addEventListener("click", async () => {
  const text = document.getElementById("install-cmd").textContent;
  try { await navigator.clipboard.writeText(text); } catch { /* ignore */ }
  const pack = STRINGS[localStorage.getItem("smartbar-lang") || "en"];
  copyBtn.textContent = pack["hero.copied"];
  setTimeout(() => { copyBtn.textContent = pack["hero.copy"]; }, 1400);
});

const io = new IntersectionObserver((entries) => {
  entries.forEach((entry) => {
    if (entry.isIntersecting) entry.target.classList.add("in");
  });
}, { threshold: 0.16 });
document.querySelectorAll(".reveal").forEach((el) => io.observe(el));
