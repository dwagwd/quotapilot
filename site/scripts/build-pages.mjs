// Generates static, search-friendly pages from site/data: one page per product's plans and the reset history, in English and Traditional Chinese,
// the /models/ pages in every language, the localized home and tools pages,
// plus sitemap.xml and robots.txt. No JavaScript is needed to read them.
// Usage: node scripts/build-pages.mjs [outDir] [--base https://example.com/path/]
import { readFileSync, writeFileSync, mkdirSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { loadCore, modelsPages } from "./models-pages.mjs";
import { datesFrom, stampDates } from "./stamp-dates.mjs";
import { fillCards, fillLatest, homeCards } from "./home-cards.mjs";
import { dictOf as textOf, runScripts } from "./site-text.mjs";

const root = fileURLToPath(new URL("..", import.meta.url));
const args = process.argv.slice(2);
const baseIndex = args.indexOf("--base");
const BASE = (baseIndex >= 0 ? args[baseIndex + 1] : process.env.SITE_URL || "https://aiquotawatch.pages.dev/").replace(/\/?$/, "/");
const OUT = args.find((a, i) => !a.startsWith("--") && args[i - 1] !== "--base") || root;

const load = (f) => JSON.parse(readFileSync(join(root, "data", f), "utf8"));
const plans = load("plans.json"), changes = load("changes.json"), resets = load("resets.json"), notices = load("notices.json"), models = load("models.json"), community = load("community.json");
const DATES = datesFrom({ plans, changes, resets, models, community });

// Sponsor link comes from the same config the home page uses (assets/config.js); empty or non-https = no sponsor link.
// "<" is escaped so no name in the data can close the script element.
const jsonLdText = (j) => JSON.stringify(j).replace(/</g, "\\u003c");
const runBrowserScript = (file) => runScripts(root, file);
const SITE_CONFIG = runBrowserScript("config.js").SITE_CONFIG || {};
const SPONSOR = runBrowserScript("community-state.js").AQW_STATE.sponsorHref(SITE_CONFIG);
const REPO = "https://github.com/dwagwd/quotapilot";
const HEART = `<svg class="ico" viewBox="0 0 24 24" width="16" height="16" aria-hidden="true" focusable="false"><path fill="currentColor" d="M12 21.35l-1.45-1.32C5.4 15.36 2 12.28 2 8.5 2 5.42 4.42 3 7.5 3c1.74 0 3.41.81 4.5 2.09C13.09 3.81 14.76 3 16.5 3 19.58 3 22 5.42 22 8.5c0 3.78-3.4 6.86-8.55 11.54L12 21.35z"/></svg>`;
const THEME_ICONS = `<svg class="ico ico-auto" viewBox="0 0 24 24" width="18" height="18" aria-hidden="true" focusable="false" fill="none" stroke="currentColor" stroke-width="2"><circle cx="12" cy="12" r="9"/><path d="M12 3a9 9 0 0 1 0 18z" fill="currentColor"/></svg><svg class="ico ico-sun" viewBox="0 0 24 24" width="18" height="18" aria-hidden="true" focusable="false" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/></svg><svg class="ico ico-moon" viewBox="0 0 24 24" width="18" height="18" aria-hidden="true" focusable="false" fill="none" stroke="currentColor" stroke-width="2" stroke-linejoin="round"><path d="M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8z"/></svg>`;

const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const host = (u) => { try { return new URL(u).hostname.replace(/^www\./, ""); } catch { return u; } };
const money = (v) => v == null ? "—" : v === 0 ? "$0" : "$" + (v % 1 ? v.toFixed(2) : v);
const monthYear = (iso, lang) => new Date(iso + "T00:00:00Z").toLocaleDateString(lang === "zh" ? "zh-TW" : "en-US", { year: "numeric", month: "long", timeZone: "UTC" });

const T = {
  en: {
    home: "AI Quota Watch", all: "All products", dataAsOf: "Data checked", source: "Source", checked: "checked",
    official: "Official", reported: "Reported", tracker: "Tracker", priceIs: "· price:",
    plansTitle: (n, d) => `${n} usage limits and plans (${d})`,
    plansIntro: (p) => `How much ${p.name} each plan really gives you, how the limit resets, and what changed recently. Every row links to its source.`,
    plan: "Plan", price: "Price / month", usage: "Usage vs. baseline", notes: "Notes", window: "How the limit resets",
    notPublished: "not published", varies: "varies",
    changesTitle: "Recent changes", noChanges: "No tracked changes yet.",
    faqTitle: "Questions",
    faq: (p, base, top) => [
      [`Does ${p.vendor} publish exact ${p.name} message limits?`, p.publishesNumbers ? "Yes." : `No. ${p.vendor} publishes relative multiples, not message counts. Your account's usage page shows the live percentage.`],
      [`How does the ${p.name} limit reset?`, p.windowText],
      [`Which ${p.name} plan gives the most usage?`, top ? `${top.name} (${money(top.priceUsd)}/month) at ${top.multiple}x the ${base ? base.name : "baseline"} plan.` : "The vendor does not publish multiples for every plan."]
    ],
    resetsTitle: "Codex usage limit reset history", resetsIntro: "Every Codex usage-limit reset we can trace to a post by OpenAI's Codex lead Tibo (@thsottiaux), with the time of the post. Your account may update a little later.",
    when: "Posted (UTC)", kind: "Type", what: "What happened", full: "Full reset", banked: "Banked reset card",
    stats: (n, m, gap) => `${n} resets on record, ${m} in the last 30 days. Average gap over the last 90 days: ${gap} days.`,
    openTool: "Open the live dashboard", lang: "中文", plansIndex: "Plans by product",
    plansIndexDesc: "Usage limits and plans for ChatGPT, Claude, Gemini and Grok: plan names, monthly prices, how each limit resets, and what changed recently. Every row links to its source.",
    plansLine: (p, loc) => `${p.plans.map((pl) => (pl.priceUsd ? `${pl.name} ${money(pl.priceUsd)}` : pl.name)).join(", ")} · limit window: ${loc(p.window)}`,
    resetsPageTitle: (y) => `Codex usage limit reset history (${y}): every reset, with times`,
    claudeTitle: "Claude usage limit reset history", claudeIntro: "Every Claude usage-limit reset announced by Anthropic (@ClaudeDevs or Anthropic staff), with the time of the post. Your account may update a little later.",
    claudePageTitle: (y) => `Claude usage limit reset history (${y}): every reset, with times`,
    confirmedH: "Confirmed: posted by the vendor", reportedH: "Reported: third-party trackers only", noneYet: "None on record.",
    resetsIndexIntro: "Usage-limit resets for Codex and Claude, each linked to its source. Confirmed resets come from the vendor's own posts; reported ones only from third-party trackers.",
    resetsNav: "Reset history", notAffiliated: "Independent tracker, not affiliated with OpenAI, Anthropic, Google or xAI.",
    privacy: "Privacy", method: "How the numbers are made", sourceCode: "Source on GitHub", report: "Report a problem", feedback: "Ideas and feedback", sponsor: "Sponsor",
    modelsNav: "Model ranking", resetsFoot: "Codex reset history", installLine: "Free macOS app: Coderation",
    installTitle: "See your own quota before you hit the limit", installBody: "Coderation is a free, open-source macOS app that shows how much Codex and Claude Code quota you have left and when it resets. No account; nothing leaves your Mac unless you choose to share.", installCta: "Install notes and other systems",
    theme: "Theme", themeAuto: "Auto", themeLight: "Light", themeDark: "Dark"
  },
  zh: {
    home: "AI Quota Watch", all: "所有產品", dataAsOf: "資料查證於", source: "來源", checked: "查證於",
    official: "官方", reported: "第三方", tracker: "追蹤站", priceIs: "· 價格：",
    plansTitle: (n, d) => `${n} 用量額度與方案（${d}）`,
    plansIntro: (p) => `${p.name} 各方案實際能用多少、額度怎麼重置，以及最近的變動。每一列都附上來源。`,
    plan: "方案", price: "月費", usage: "相對基準用量", notes: "說明", window: "額度如何重置",
    notPublished: "未公布", varies: "依地區",
    changesTitle: "近期變動", noChanges: "目前沒有追蹤到的變動。",
    faqTitle: "常見問題",
    faq: (p, base, top) => [
      [`${p.vendor} 有公布 ${p.name} 的確切訊息上限嗎？`, p.publishesNumbers ? "有。" : `沒有。${p.vendor} 只公布相對倍數，不公布訊息數。你帳號的用量頁會顯示即時百分比。`],
      [`${p.name} 的額度怎麼重置？`, p.windowText],
      [`哪個 ${p.name} 方案用量最多？`, top ? `${top.name}（每月 ${money(top.priceUsd)}），是 ${base ? base.name : "基準"} 方案的 ${top.multiple} 倍。` : "廠商沒有公布每個方案的倍數。"]
    ],
    resetsTitle: "Codex 額度重置紀錄", resetsIntro: "整理所有能對應到 OpenAI Codex 負責人 Tibo（@thsottiaux）貼文的 Codex 額度重置，時間為貼文發布時間，實際帳號生效可能稍晚。",
    when: "發布時間（UTC）", kind: "類型", what: "內容", full: "完整重置", banked: "可儲存重置卡",
    stats: (n, m, gap) => `共 ${n} 筆紀錄，近 30 天 ${m} 次。近 90 天平均間隔 ${gap} 天。`,
    openTool: "開啟即時儀表板", lang: "English", plansIndex: "各產品方案",
    plansIndexDesc: "ChatGPT、Claude、Gemini、Grok 的用量額度與方案：方案名稱、月費、額度如何重置，以及最近的變動。每一列都附上來源。",
    plansLine: (p, loc) => `${p.plans.map((pl) => (pl.priceUsd ? `${pl.name} ${money(pl.priceUsd)}` : pl.name)).join("、")} · 額度重置：${loc(p.window)}`,
    resetsPageTitle: (y) => `Codex 額度重置紀錄（${y}）：每一次重置與時間`,
    claudeTitle: "Claude 額度重置紀錄", claudeIntro: "整理所有 Anthropic（@ClaudeDevs 或 Anthropic 員工）宣布的 Claude 額度重置，時間為貼文發布時間，實際帳號生效可能稍晚。",
    claudePageTitle: (y) => `Claude 額度重置紀錄（${y}）：每一次重置與時間`,
    confirmedH: "已確認：廠商本身發文", reportedH: "回報：僅第三方追蹤站", noneYet: "目前沒有紀錄。",
    resetsIndexIntro: "Codex 與 Claude 的額度重置紀錄，每筆附來源。已確認的來自廠商自己的貼文，回報的只來自第三方追蹤站。",
    resetsNav: "重置紀錄", notAffiliated: "獨立追蹤網站，與 OpenAI、Anthropic、Google、xAI 無關。",
    privacy: "隱私政策", method: "數據怎麼來的", sourceCode: "GitHub 原始碼", report: "回報問題", feedback: "建議與回饋", sponsor: "贊助",
    modelsNav: "模型排行", resetsFoot: "Codex 重置紀錄", installLine: "免費 macOS App：Coderation",
    installTitle: "在撞到上限之前，先看到自己的額度", installBody: "Coderation 是免費、開源的 macOS App，顯示 Codex 與 Claude Code 還剩多少額度、什麼時候重置。不需要帳號；除非你選擇分享，資料不會離開你的 Mac。", installCta: "安裝說明與其他系統",
    theme: "主題", themeAuto: "自動", themeLight: "淺色", themeDark: "深色"
  }
};

// The app's install commands on every generated page (the pages people land on from search), from the same config
// the home page uses. Plain text, no script: these pages allow no inline JavaScript.
const INSTALL = (SITE_CONFIG.install && Array.isArray(SITE_CONFIG.install.commands) ? SITE_CONFIG.install.commands : []).filter((c) => typeof c === "string" && c.trim());
const installCard = (t, tools) => !INSTALL.length ? "" : `<aside class="page-install" aria-label="${esc(t.installTitle)}">
  <h2>${esc(t.installTitle)}</h2>
  <p>${esc(t.installBody)}</p>
  <div class="table-scroll" tabindex="0"><pre><code>${esc(INSTALL.join("\n"))}</code></pre></div>
  <p><a class="btn btn-primary" href="${tools}#install">${esc(t.installCta)}</a></p>
</aside>`;

const pages = [];
// Cloudflare Pages (and GitHub Pages) serve "plans/claude.html" at "plans/claude"; link to that form.
const pretty = (path) => path.replace(/index\.html$/, "").replace(/\.html$/, "");
function page({ lang, path, title, description, body, alt, jsonLd, lastmod, scripts = [] }) {
  const t = T[lang];
  const depth = path.split("/").length - 1;
  const up = "../".repeat(depth);
  const altPath = alt;
  const zh = lang === "zh" ? "zh/" : "";
  const home = `${up}${zh}` || "./";
  const tools = `${up}${zh}tools/`;
  const sponsorChip = SPONSOR ? `<a class="sponsor-chip" href="${esc(SPONSOR)}" target="_blank" rel="noopener">${HEART}<span class="chip-text">${t.sponsor}</span></a>` : "";
  const html = `<!doctype html>
<html lang="${lang === "zh" ? "zh-Hant" : "en"}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'self'; script-src 'self' https://static.cloudflareinsights.com; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self' https://aiquotawatch.pages.dev https://cloudflareinsights.com; font-src 'self'; object-src 'none'; base-uri 'self'; form-action 'none'">
<meta name="referrer" content="strict-origin-when-cross-origin">
<meta name="color-scheme" content="light dark">
<script src="${up}assets/theme.js"></script>
<title>${esc(title)}</title>
<meta name="description" content="${esc(description)}">
<link rel="canonical" href="${BASE}${pretty(path)}">
<link rel="alternate" hreflang="${lang === "zh" ? "zh-Hant" : "en"}" href="${BASE}${pretty(path)}">
<link rel="alternate" hreflang="${lang === "zh" ? "en" : "zh-Hant"}" href="${BASE}${pretty(altPath)}">
<meta property="og:type" content="article">
<meta property="og:title" content="${esc(title)}">
<meta property="og:description" content="${esc(description)}">
<meta property="og:url" content="${BASE}${pretty(path)}">
<meta property="og:image" content="${BASE}assets/og.png">
<meta name="twitter:card" content="summary_large_image">
<link rel="stylesheet" href="${up}assets/style.css">
${[].concat(jsonLd || []).map((j) => `<script type="application/ld+json">${jsonLdText(j)}</script>`).join("\n")}
</head>
<body>
<header class="topbar"><div class="wrap topbar-inner">
  <a class="brand" href="${home}"><span class="brand-mark" aria-hidden="true"></span><span>${t.home}</span></a>
  <nav class="nav"><a href="${up}${zh}models/">${t.modelsNav}</a><a href="${up}${zh}plans/">${t.plansIndex}</a><a href="${up}${zh}resets/">${t.resetsNav}</a></nav>
  <div class="topbar-actions">
    ${sponsorChip}
    <button class="icon-btn theme-toggle" id="themeToggle" type="button" data-mode="auto" aria-label="${t.theme}: ${t.themeAuto}" title="${t.theme}: ${t.themeAuto}" data-l-label="${t.theme}" data-l-auto="${t.themeAuto}" data-l-light="${t.themeLight}" data-l-dark="${t.themeDark}">${THEME_ICONS}</button>
    <a class="lang-toggle" href="${up}${pretty(altPath)}">${t.lang}</a>
  </div>
</div></header>
<main class="wrap article">
${body}
${installCard(t, tools)}
<p class="cta-row"><a class="btn" href="${tools}">${t.openTool} →</a></p>
</main>
<footer class="footer"><div class="wrap footer-inner">
  <p class="foot-row"><strong>AI Quota Watch</strong> · ${t.notAffiliated}</p>
  <nav class="footer-links"><a href="${REPO}/blob/main/PRIVACY.md" rel="noopener">${t.privacy}</a><a href="${REPO}/blob/main/collector/README.md" rel="noopener">${t.method}</a><a href="${REPO}" rel="noopener">${t.sourceCode}</a><a href="${REPO}/issues/new/choose" rel="noopener">${t.report}</a><a href="${REPO}/issues/new?template=feature_request.yml" rel="noopener">${t.feedback}</a>${SPONSOR ? `<a class="foot-sponsor" href="${esc(SPONSOR)}" target="_blank" rel="noopener">♥ ${t.sponsor}</a>` : ""}</nav>
  <nav class="footer-links"><a href="${up}${zh}models/">${t.modelsNav}</a><a href="${up}${zh}plans/">${t.plansIndex}</a><a href="${up}${zh}resets/codex">${t.resetsFoot}</a><a href="${up}${zh}resets/claude">${t.claudeTitle}</a></nav>
  <p class="foot-install"><a href="${tools}#install">${t.installLine} ↗</a></p>
  <div class="foot-controls"><label class="foot-theme"><span>${t.theme}</span><select id="themeSelect"><option value="auto">${t.themeAuto}</option><option value="light">${t.themeLight}</option><option value="dark">${t.themeDark}</option></select></label></div>
</div></footer>
<script src="${up}assets/theme-toggle.js"></script>
<script src="${up}assets/hit.js"></script>
${scripts.map((src) => `<script src="${up}${src}"></script>`).join("\n")}
</body>
</html>
`;
  pages.push({ path, lastmod: lastmod || plans.lastReviewed });
  const file = join(OUT, path);
  mkdirSync(join(file, ".."), { recursive: true });
  writeFileSync(file, html);
}

const badge = (lang, c) => `<span class="badge ${c === "official" ? "official" : "reported"}">${T[lang][c] || c}</span>`;
// A plan row's price can come from a weaker source than its usage numbers; say so next to the row badge.
const planBadge = (lang, pl) => badge(lang, pl.confidence) + (pl.fields?.price && pl.fields.price !== pl.confidence ? ` ${T[lang].priceIs} ${badge(lang, pl.fields.price)}` : "");

for (const lang of ["en", "zh"]) {
  const t = T[lang], prefix = lang === "zh" ? "zh/" : "", other = lang === "zh" ? "" : "zh/";
  const loc = (o) => (o ? o[lang] || o.en : "");

  // plans per product
  const planLinks = [];
  for (const p of plans.providers) {
    const path = `${prefix}plans/${p.id}.html`;
    planLinks.push(`<li><a href="${p.id}">${esc(t.plansTitle(p.name, monthYear(plans.lastReviewed, lang)))}</a><br><small>${esc(t.plansLine(p, loc))}</small></li>`);
    const base = p.plans.find((x) => x.multiple === 1);
    const top = p.plans.filter((x) => x.multiple).sort((a, b) => b.multiple - a.multiple)[0];
    const withText = { ...p, windowText: loc(p.window) };
    const faq = t.faq(withText, base, top);
    const rows = p.plans.map((pl) => `<tr><td><strong>${esc(pl.name)}</strong></td><td class="num">${pl.priceUsd == null ? t.varies : money(pl.priceUsd)}</td>
      <td class="num">${pl.multiple ? pl.multiple + "x" : t.notPublished}</td><td>${esc(loc(pl.summary))}<br><small>${planBadge(lang, pl)} <a href="${esc(pl.source)}" rel="noopener">${esc(host(pl.source))}</a> · ${t.checked} ${esc(pl.checked)}</small></td></tr>`).join("");
    const subTables = (p.subproducts || []).map((s) => `<h2>${esc(s.name)}</h2>${s.note ? `<p>${esc(loc(s.note))}</p>` : ""}<p><strong>${t.window}:</strong> ${esc(loc(s.window))}</p>
<div class="table-scroll"><table class="models"><thead><tr><th>${t.plan}</th><th class="num">${t.price}</th><th class="num">${t.usage}</th><th>${t.notes}</th></tr></thead><tbody>${s.plans.map((pl) => `<tr><td><strong>${esc(pl.name)}</strong></td><td class="num">${pl.priceUsd == null ? t.varies : money(pl.priceUsd)}</td><td class="num">${pl.multiple ? pl.multiple + "x" : t.notPublished}</td><td>${esc(loc(pl.summary))}<br><small>${planBadge(lang, pl)} <a href="${esc(pl.source)}" rel="noopener">${esc(host(pl.source))}</a> · ${t.checked} ${esc(pl.checked)}</small></td></tr>`).join("")}</tbody></table></div>`).join("");
    const ch = changes.changes.filter((c) => c.provider === p.id).sort((a, b) => b.date.localeCompare(a.date));
    const body = `
<p class="crumbs"><a href="./">${t.plansIndex}</a> › ${esc(p.name)}</p>
<h1>${esc(t.plansTitle(p.name, monthYear(plans.lastReviewed, lang)))}</h1>
<p class="lede">${esc(t.plansIntro(p))}</p>
<p><strong>${t.window}:</strong> ${esc(loc(p.window))}</p>
<div class="table-scroll"><table class="models"><thead><tr><th>${t.plan}</th><th class="num">${t.price}</th><th class="num">${t.usage}</th><th>${t.notes}</th></tr></thead><tbody>${rows}</tbody></table></div>
${subTables}
<h2>${t.changesTitle}</h2>
${ch.length ? `<ul class="plain">${ch.map((c) => `<li><time>${esc(c.date)}</time> ${esc(loc(c.text))} ${badge(lang, c.confidence)} <a href="${esc(c.source)}" rel="noopener">${esc(host(c.source))}</a></li>`).join("")}</ul>` : `<p>${t.noChanges}</p>`}
<h2>${t.faqTitle}</h2>
${faq.map(([q, a]) => `<h3>${esc(q)}</h3><p>${esc(a)}</p>`).join("")}
<p class="fine">${t.dataAsOf} ${esc(plans.lastReviewed)}.</p>`;
    page({ lang, path, alt: `${other}plans/${p.id}.html`, title: t.plansTitle(p.name, monthYear(plans.lastReviewed, lang)), description: t.plansIntro(p), body,
      jsonLd: [
        { "@context": "https://schema.org", "@type": "FAQPage", mainEntity: faq.map(([q, a]) => ({ "@type": "Question", name: q, acceptedAnswer: { "@type": "Answer", text: a } })) },
        { "@context": "https://schema.org", "@type": "BreadcrumbList", itemListElement: [
          { "@type": "ListItem", position: 1, name: t.home, item: BASE + (lang === "zh" ? "zh/" : "") },
          { "@type": "ListItem", position: 2, name: t.plansIndex, item: `${BASE}${prefix}plans/` },
          { "@type": "ListItem", position: 3, name: p.name, item: `${BASE}${prefix}plans/${p.id}` }] }
      ] });
  }
  page({ lang, path: `${prefix}plans/index.html`, alt: `${other}plans/index.html`, title: `${t.plansIndex} · AI Quota Watch`, description: t.plansIndexDesc,
    body: `<h1>${t.plansIndex}</h1><ul class="plain">${planLinks.join("")}</ul>` });

  // reset history, one page per provider; confirmed (vendor's own post) and reported (trackers only) shown apart.
  const now = new Date(resets.lastReviewed + "T23:59:59Z");
  const row = (r) => `<tr><td class="num">${esc(r.timeKnown === false ? r.at.slice(0, 10) : r.at.slice(0, 16).replace("T", " "))}</td><td><span class="kind ${r.kind}">${r.kind === "full" ? t.full : t.banked}</span></td><td>${esc(loc(r.text))}</td><td>${badge(lang, r.confidence)} <a href="${esc(r.source)}" rel="noopener">${esc(host(r.source))}</a></td></tr>`;
  const table = (list) => list.length ? `<div class="table-scroll"><table class="models"><thead><tr><th>${t.when}</th><th>${t.kind}</th><th>${t.what}</th><th>${t.source}</th></tr></thead><tbody>
${list.map(row).join("")}
</tbody></table></div>` : `<p>${t.noneYet}</p>`;
  const resetPages = [
    { slug: "codex", provider: "chatgpt", title: t.resetsTitle, intro: t.resetsIntro, pageTitle: t.resetsPageTitle },
    { slug: "claude", provider: "claude", title: t.claudeTitle, intro: t.claudeIntro, pageTitle: t.claudePageTitle },
  ];
  for (const rp of resetPages) {
    const rs = resets.resets.filter((r) => r.provider === rp.provider).sort((a, b) => b.at.localeCompare(a.at));
    const in30 = rs.filter((r) => now - new Date(r.at) <= 30 * 864e5).length;
    const recent = rs.filter((r) => now - new Date(r.at) <= 90 * 864e5).map((r) => +new Date(r.at)).sort((a, b) => a - b);
    const gap = recent.length > 1 ? ((recent.at(-1) - recent[0]) / 864e5 / (recent.length - 1)).toFixed(1) : "—";
    page({ lang, path: `${prefix}resets/${rp.slug}.html`, alt: `${other}resets/${rp.slug}.html`, title: rp.pageTitle(resets.lastReviewed.slice(0, 4)), description: rp.intro, lastmod: resets.lastReviewed,
      body: `<h1>${rp.title}</h1><p class="lede">${esc(rp.intro)}</p><p>${esc(t.stats(rs.length, in30, gap))}</p>
<h2>${t.confirmedH}</h2>${table(rs.filter((r) => r.confidence === "official"))}
<h2>${t.reportedH}</h2>${table(rs.filter((r) => r.confidence !== "official"))}
<p class="fine">${t.dataAsOf} ${esc(resets.lastReviewed)}.</p>` });
  }
  // /resets/ itself: an index, so the obvious address (and the 404 page's link to it) works.
  page({ lang, path: `${prefix}resets/index.html`, alt: `${other}resets/index.html`, title: `${t.resetsNav} · AI Quota Watch`, description: t.resetsIndexIntro, lastmod: resets.lastReviewed,
    body: `<h1>${t.resetsNav}</h1><p class="lede">${esc(t.resetsIndexIntro)}</p><ul class="plain"><li><a href="codex">${esc(t.resetsTitle)}</a></li><li><a href="claude">${esc(t.claudeTitle)}</a></li></ul>` });

}

// Localized home pages (/zh/, /ja/ …) and tools pages (/zh/tools/, /ja/tools/ …): the English page with its metadata, canonical,
// hreflang, static text and paths rewritten, so each language has its own shareable, indexable address
// (home.js and app.js read the language from it). /plans/ and /resets/ exist only in en and zh; the other languages link to the English ones.
const LANGS = runBrowserScript("i18n.js").I18N_LANGS;
const HOME_META = {
  zh: { title: "Codex 或 Claude 上次何時重置？ | Coderation", desc: "查看 Codex 與 Claude 上次補滿用量限額的時間、近期重置日曆與通常間隔，每一筆都附來源。免費，不需要註冊帳號，也可以下載 App 追蹤自己的額度。" },
  "zh-Hans": { title: "Codex 或 Claude 上次何时重置？ | Coderation", desc: "查看 Codex 与 Claude 上次补满用量限额的时间、近期重置日历与通常间隔，每一条都附来源。免费，不需要注册账号，也可以下载 App 追踪自己的额度。" },
  ja: { title: "CodexやClaudeの直近のリセットはいつ？ | Coderation", desc: "CodexとClaudeの利用上限が最後にリセットされた日、最近のリセットのカレンダー、通常の間隔を出典付きで確認できます。無料、アカウント登録は不要です。" },
  ko: { title: "Codex와 Claude의 최근 초기화는 언제? | Coderation", desc: "Codex와 Claude의 사용 한도가 마지막으로 초기화된 날, 최근 초기화 달력, 일반적인 간격을 출처와 함께 확인하세요. 무료이며 계정이 필요 없습니다." },
  es: { title: "¿Cuándo se reiniciaron Codex o Claude? | Coderation", desc: "Consulta cuándo se recargaron por última vez los límites de Codex y Claude, con un calendario de los reinicios recientes, el intervalo habitual y la fuente de cada uno. Gratis y sin cuenta." },
  fr: { title: "Dernière réinitialisation de Codex et Claude | Coderation", desc: "Voyez quand les limites de Codex et de Claude ont été rechargées pour la dernière fois, avec un calendrier des réinitialisations récentes, l’écart habituel et chaque source. Gratuit, sans compte." },
  de: { title: "Letzter Reset von Codex und Claude | Coderation", desc: "Sieh nach, wann Codex und Claude ihre Limits zuletzt aufgefüllt haben: mit Kalender der letzten Resets, üblichem Abstand und Quelle zu jedem Eintrag. Kostenlos und ohne Konto." }
};
const TOOLS_META = {
  zh: { title: "Coderation：免費開源的 AI 額度監控，支援 macOS、Windows、Linux", og: "Coderation：你每個月到底能用多少 AI？方案上限、重置與實測速度",
    desc: "Coderation 免費、開源，支援 macOS、Windows、Linux：Codex 與 Claude Code 額度、重置倒數，以及接下來該用哪個 agent。另有人工核對的 ChatGPT、Claude、Gemini、Grok 用量上限，每個數字都附來源。" },
  "zh-Hans": { title: "Coderation：免费开源的 AI 额度监控，支持 macOS、Windows、Linux", og: "Coderation：你每个月到底能用多少 AI？套餐上限、重置与实测速度",
    desc: "Coderation 免费、开源，支持 macOS、Windows、Linux：Codex 与 Claude Code 额度、重置倒计时，以及接下来该用哪个 agent。另有人工核对的 ChatGPT、Claude、Gemini、Grok 用量上限，每个数字都附来源。" },
  ja: { title: "Coderation：無料・オープンソースの AI 使用量モニター（macOS・Windows・Linux）", og: "Coderation：AI を毎月どれだけ使える？プランの上限・リセット・実測速度",
    desc: "Coderation は無料のオープンソースで、macOS・Windows・Linux に対応。Codex と Claude Code の使用量、リセットまでの時間、次に使うべき agent を表示します。ChatGPT・Claude・Gemini・Grok の上限も人手で確認し、すべての数字に出典を付けています。" },
  ko: { title: "Coderation: 무료 오픈소스 AI 사용량 모니터 (macOS, Windows, Linux)", og: "Coderation: AI를 매달 얼마나 쓸 수 있을까? 요금제 한도, 리셋, 실측 속도",
    desc: "Coderation은 무료 오픈소스이며 macOS, Windows, Linux를 지원합니다. Codex와 Claude Code 사용량, 리셋까지 남은 시간, 다음에 쓸 agent를 보여 줍니다. ChatGPT, Claude, Gemini, Grok 한도도 직접 확인했고 모든 숫자에 출처가 있습니다." },
  es: { title: "Coderation: monitor de cuota de IA gratuito y de código abierto para macOS, Windows y Linux", og: "Coderation: ¿Cuánta IA puedes usar al mes? Límites de planes, reinicios y velocidad medida",
    desc: "Coderation es gratuito, de código abierto y funciona en macOS, Windows y Linux: cuota de Codex y Claude Code, cuenta atrás del reinicio y qué agente usar a continuación. Además, límites de ChatGPT, Claude, Gemini y Grok revisados a mano, cada cifra con su fuente." },
  fr: { title: "Coderation : moniteur de quota IA gratuit et open source pour macOS, Windows et Linux", og: "Coderation : Combien d'IA pouvez-vous utiliser par mois ? Limites des forfaits, réinitialisations et vitesse mesurée",
    desc: "Coderation est gratuit, open source et fonctionne sous macOS, Windows et Linux : quota Codex et Claude Code, compte à rebours avant réinitialisation et quel agent utiliser ensuite. Plus les limites ChatGPT, Claude, Gemini et Grok vérifiées à la main, chaque chiffre avec sa source." },
  de: { title: "Coderation: kostenloser Open-Source-Monitor für KI-Kontingente auf macOS, Windows und Linux", og: "Coderation: Wie viel KI kannst du pro Monat nutzen? Tariflimits, Resets und gemessenes Tempo",
    desc: "Coderation ist kostenlos, Open Source und läuft auf macOS, Windows und Linux: Codex- und Claude-Code-Kontingent, Countdown bis zum Reset und welcher Agent als Nächstes dran ist. Dazu von Hand geprüfte Limits für ChatGPT, Claude, Gemini und Grok, jede Zahl mit Quelle." }
};
// The same strings home.js and app.js set at runtime (textContent for data-i18n, alt/title/aria-label attributes).
const translate = (h, DICT) => {
  h = h.replace(/<([a-z0-9]+)((?:\s[^>]*?)?)\sdata-i18n="([^"]+)"([^>]*)>([^<]*)<\/\1>/g, (m, tag, a1, key, a2, inner) =>
    DICT[key] == null ? m : `<${tag}${a1} data-i18n="${key}"${a2}>${esc(DICT[key])}</${tag}>`);
  h = h.replace(/<([a-z0-9]+)((?:\s[^>]*?)?)\sdata-i18n-(alt|title|aria-label)="([^"]+)"([^>]*)>/g, (m, tag, a1, attr, key, a2) => {
    if (DICT[key] == null) return m;
    const set = (a) => (new RegExp(`\\s${attr}="[^"]*"`).test(a) ? a.replace(new RegExp(`\\s${attr}="[^"]*"`), ` ${attr}="${esc(DICT[key])}"`) : null);
    const a1n = set(a1), a2n = a1n === null ? set(a2) : null;
    return a1n !== null ? `<${tag}${a1n} data-i18n-${attr}="${key}"${a2}>` : a2n !== null ? `<${tag}${a1} data-i18n-${attr}="${key}"${a2n}>` : m;
  });
  return h;
};
// dir: where the English source lives; up: how that page writes the way back to the site root.
const SOURCES = [
  { dir: "", up: "", meta: HOME_META, footerOnly: true },
  { dir: "tools/", up: "../", meta: TOOLS_META }
];
const MODELS_CORE = loadCore(root);
const HOME_CORE = runBrowserScript("home-core.js").AQW_HOME;
const dictOf = (L) => textOf(root, L.code);
const withCards = (h, L, src) => src.dir ? h : fillLatest(fillCards(h, homeCards({ dict: dictOf(L), lang: L.code, locale: L.locale, M: MODELS_CORE, models, plans, dates: DATES })), { C: HOME_CORE, dict: dictOf(L), lang: L.html, locale: L.locale, resets, notices, now: new Date() });
const hreflangBlock = (dir) => LANGS.map((l) => `<link rel="alternate" hreflang="${l.html}" href="${BASE}${l.path}${dir}">`).join("\n  ") + `\n  <link rel="alternate" hreflang="x-default" href="${BASE}${dir}">`;
const HREFLANG_RE = /<link rel="alternate" hreflang="en"[^>]*>(?:\s*<link rel="alternate" hreflang="[^"]+" href="[^"]*">)*/;
for (const src of SOURCES) for (const L of LANGS.filter((l) => l.code !== "en")) {
  const meta = src.meta[L.code];
  // One level deeper than the English source: "" → "../", "../" → "../../".
  const up = "../" + src.up;
  const og = meta.og || meta.title;
  if (!meta) throw new Error("meta missing for " + L.code + "/" + src.dir);
  const DICT = dictOf(L);
  const swap = (h, re, to) => { if (!re.test(h)) throw new Error(`${L.code}/${src.dir}: pattern not found ${re}`); return h.replace(re, to); };
  const url = BASE + L.path + src.dir;
  let h = withCards(readFileSync(join(root, src.dir, "index.html"), "utf8"), L, src);
  h = swap(h, /<html lang="en">/, `<html lang="${L.html}">`);
  h = swap(h, /<title>[^<]*<\/title>/, `<title>${esc(meta.title)}</title>`);
  h = swap(h, /<meta name="description" content="[^"]*">/, `<meta name="description" content="${esc(meta.desc)}">`);
  h = swap(h, /<meta property="og:title" content="[^"]*">/, `<meta property="og:title" content="${esc(og)}">`);
  h = swap(h, /<meta property="og:description" content="[^"]*">/, `<meta property="og:description" content="${esc(meta.desc)}">`);
  h = swap(h, /<meta name="twitter:title" content="[^"]*">/, `<meta name="twitter:title" content="${esc(og)}">`);
  h = swap(h, /<meta name="twitter:description" content="[^"]*">/, `<meta name="twitter:description" content="${esc(meta.desc)}">`);
  h = swap(h, /<meta property="og:url" content="[^"]*">/, `<meta property="og:url" content="${url}">`);
  h = swap(h, /<link rel="canonical" href="[^"]*">/, `<link rel="canonical" href="${url}">`);
  h = swap(h, HREFLANG_RE, hreflangBlock(src.dir));
  // Static text, so the page reads in its language before JavaScript runs. Elements holding child markup are left for the runtime.
  h = translate(h, DICT);
  // The phone-only "copy link" button copies the English page's install anchor; here it should copy this page's.
  if (src.dir) h = swap(h, /(data-copy-text=")[^"]*#install(")/, `$1${url}#install$2`);
  // Language pickers show this language as selected.
  h = h.replace(/(<option value="[^"]+" lang="[^"]+") selected>/g, "$1>").replace(new RegExp(`(<option value="${L.code}" lang="[^"]+")>`, "g"), "$1 selected>");
  h = h.replace(new RegExp(`(href|src)="${src.up}assets/`, "g"), `$1="${up}assets/`);
  // Load this language's dictionary up front (zh lives in i18n.js itself).
  if (L.code !== "zh") h = swap(h, new RegExp(`(<script src="${up}assets/i18n\\.js"></script>)`), `$1\n  <script src="${up}assets/i18n-${L.code}.js"></script>`);
  // The plan and reset pages exist only in en and zh: the others point at the English ones. /models/ exists in every language.
  if (L.code !== "zh") h = h.replace(new RegExp(`href="${src.up}(plans|resets)/`, "g"), `href="${up}$1/`);
  h = stampDates(h, DATES, src);
  const dir = (L.path + src.dir).replace(/\/$/, "");
  mkdirSync(join(OUT, dir), { recursive: true });
  writeFileSync(join(OUT, dir, "index.html"), h);
  pages.push({ path: `${dir}/index.html`, lastmod: plans.lastReviewed });
}

// The /models/ pages in every language, with the home page's header, menu and footer.
const HOME = readFileSync(join(root, "index.html"), "utf8");
const between = (h, a, b) => { const i = h.indexOf(a), j = h.indexOf(b, i); if (i < 0 || j < 0) throw new Error(`home page: ${a} not found`); return h.slice(i, j + b.length); };
const HOME_CSP = between(HOME, '<meta http-equiv="Content-Security-Policy"', '">');
const HOME_TOP = between(HOME, '<a class="skip"', "</nav>"), HOME_FOOT = between(HOME, '<footer class="wrap foot">', "</footer>");
function cardPage(L, { path, dir, nav, title, description, body, jsonLd, lastmod, scripts = [] }) {
  const DICT = dictOf(L), up = "../".repeat(path.split("/").length - 1), url = BASE + L.path + dir;
  const away = (p) => up + (/^(plans|resets)\//.test(p) && L.code !== "zh" ? "" : L.path) + (p === "./" ? "" : p);
  const chrome = (h) => translate(h, DICT).replace(/ data-i18n(-[a-z-]+)?="[^"]*"/g, "").replace(/ aria-current="page"/g, "")
    .replace(/href="(?!https?:|#)([^"]*)"/g, (m, p) => `href="${away(p)}"${p === nav ? ' aria-current="page"' : ""}`);
  const foot = chrome(HOME_FOOT)
    .replace(/<option value="([^"]+)" lang="([^"]+)"(?: selected)?>/g, (m, code, html) => `<option value="${code}" lang="${html}" data-href="${up}${LANGS.find((l) => l.code === code).path}${dir}"${code === L.code ? " selected" : ""}>`)
    .replace('<select id="themeSelect">', `<select id="themeSelect" ${["label", "auto", "light", "dark"].map((k) => `data-l-${k}="${esc(DICT["theme." + k])}"`).join(" ")}>`)
    .replace(/<option value="(auto|light|dark)">[^<]*/g, (m, k) => `<option value="${k}">${esc(DICT["theme." + k])}`);
  const html = `<!doctype html>
<html lang="${L.html}">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
  ${HOME_CSP}
  <meta name="referrer" content="strict-origin-when-cross-origin">
  <meta name="color-scheme" content="light dark">
  <title>${esc(title)}</title>
  <meta name="description" content="${esc(description)}">
  <meta property="og:type" content="article">
  <meta property="og:site_name" content="Coderation">
  <meta property="og:title" content="${esc(title)}">
  <meta property="og:description" content="${esc(description)}">
  <meta property="og:url" content="${url}">
  <meta property="og:image" content="${BASE}assets/og.png">
  <meta name="twitter:card" content="summary_large_image">
  <link rel="canonical" href="${url}">
  ${hreflangBlock(dir)}
  ${jsonLd.map((j) => `<script type="application/ld+json">${jsonLdText(j)}</script>`).join("\n  ")}
  <script src="${up}assets/theme.js"></script>
  <link rel="stylesheet" href="${up}assets/home.css">
</head>
<body>
  ${chrome(HOME_TOP)}
  <main id="main" class="wrap">
${body}
  </main>
  ${foot}
  <script src="${up}assets/theme-toggle.js"></script>
  <script src="${up}assets/lang-select.js"></script>
  <script src="${up}assets/hit.js"></script>
  ${scripts.map((f) => `<script src="${up}${f}"></script>`).join("\n")}
</body>
</html>
`;
  mkdirSync(join(OUT, path, ".."), { recursive: true });
  writeFileSync(join(OUT, path), stampDates(html, DATES, { footerOnly: true }));
  pages.push({ path, lastmod });
}
for (const L of LANGS) for (const def of modelsPages({ lang: L.code, root, models, community, base: BASE })) cardPage(L, def);

// English sources: stamp the real dates into the static HTML (idempotent; app.js still updates the tools page at runtime).
for (const src of SOURCES) {
  mkdirSync(join(OUT, src.dir), { recursive: true });
  writeFileSync(join(OUT, src.dir, "index.html"), stampDates(withCards(readFileSync(join(root, src.dir, "index.html"), "utf8"), LANGS[0], src), DATES, src));
}
pages.push({ path: "tools/index.html", lastmod: plans.lastReviewed });

const urls = [{ path: "", lastmod: plans.lastReviewed }, ...pages].map((p) => `  <url><loc>${BASE}${pretty(p.path)}</loc><lastmod>${p.lastmod}</lastmod></url>`).join("\n");
writeFileSync(join(OUT, "sitemap.xml"), `<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n${urls}\n</urlset>\n`);
writeFileSync(join(OUT, "robots.txt"), `User-agent: *\nAllow: /\nSitemap: ${BASE}sitemap.xml\n`);
console.log(`wrote ${pages.length} pages + sitemap.xml + robots.txt to ${OUT} (base ${BASE})`);
