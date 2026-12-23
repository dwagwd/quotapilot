// The /models/ pages: the ranking with its calculators, "local LLM speed by Mac chip" and "LLM API price comparison", in every site
// language, as cards. Static HTML built from data/models.json and data/community.json with the same code the browser uses
// (assets/models-core.js); assets/models-page.js adds filters, sorting and the calculators on top. Without JavaScript the tables still read.
import { cheapest, condition, priced, shortDate } from "./home-cards.mjs";
import { dictOf, languageOf, loadCore } from "./site-text.mjs";
import { priceDates } from "./stamp-dates.mjs";

export { loadCore };

// Returns page definitions for build-pages.mjs's cardPage(): { path, dir, nav, title, description, body, jsonLd, scripts, lastmod }.
// dir is the address without the language part.
export function modelsPages({ lang, root, models, community, base }) {
  const M = loadCore(root), t = M.T(lang), esc = M.esc;
  const L = languageOf(root, lang), dict = dictOf(root, lang), prefix = L.path;
  const rows = [...M.cloudRows(models, community), ...M.localRows(community)];
  const ordered = M.defaultOrder(rows);
  const cloud = rows.filter((r) => r.kind === "cloud"), local = rows.filter((r) => r.kind === "local");
  const generated = community && community.generated ? String(community.generated).slice(0, 10) : null;
  const dates = priceDates(models);
  const dateCard = (label, value, note) => {
    const d = shortDate(value, L.locale);
    return `<section class="k dt"><h2>${esc(label)}</h2><p class="n">${esc(d.text)}</p><p>${esc(d.year)}</p><p class="sm">${esc(note)}</p></section>`;
  };
  const dateCards = dateCard(t.lastChecked, dates.pricesChecked, dict["home.checkedD"]) + "\n" + dateCard(t.lastChanged, dates.pricesChanged, dict["home.changedD"]);
  const datesLine = `<p class="fine">${esc(t.lastChecked)} <strong>${esc(dates.pricesChecked)}</strong> · ${esc(t.lastChanged)} <strong>${esc(dates.pricesChanged)}</strong></p>`;
  const source = (s) => `<a class="txt" href="${esc(s.url)}" rel="noopener">${esc(t.official)}</a>`;
  const crumbs = (name, path) => ({ "@context": "https://schema.org", "@type": "BreadcrumbList", itemListElement: [
    { "@type": "ListItem", position: 1, name: "Coderation", item: base + prefix },
    ...(path ? [{ "@type": "ListItem", position: 2, name: t.linkRanking, item: `${base}${prefix}models/` }, { "@type": "ListItem", position: 3, name, item: `${base}${prefix}${path}` }]
      : [{ "@type": "ListItem", position: 2, name, item: `${base}${prefix}models/` }]) ] });
  const linkCard = (href, title, text) => `<section class="k x2"><h2><a class="cover" href="${href}">${esc(title)}</a></h2><p>${esc(text)}</p></section>`;
  const LINKS = { rank: ["./", t.linkRanking, t.desc], chips: ["local-llm-speed-by-mac-chip", t.linkChips, t.chipsDesc], prices: ["llm-api-price-comparison", t.linkPrices, t.pricesDesc] };
  const links = (...names) => `<div class="w low">${names.map((n) => linkCard(...LINKS[n])).join("")}</div>`;
  const conditions = (list) => list.filter((r) => condition(M, r, lang)).map((r) => `<p class="sm">${esc(r.name)}: ${esc(condition(M, r, lang))}</p>`).join("");
  const pages = [];

  // ---- the ranking ----
  const select = (id, label, options) => `<label class="field"><span>${esc(label)}</span><select id="${id}">${options.map(([v, text]) => `<option value="${esc(v)}">${esc(text)}</option>`).join("")}</select></label>`;
  const num = (id, label, attrs = "") => `<label class="field"><span>${esc(label)}</span><input id="${id}" type="number" inputmode="decimal" step="any" min="0" autocomplete="off"${attrs}></label>`;
  const currencyOptions = M.COMMON_CURRENCIES.map((c) => `<option value="${c}">`).join("");
  const tools = `<section id="modelsTools" hidden aria-label="${esc(t.fType)}">
  <div class="field-grid">
    ${select("fType", t.fType, [["all", t.fAll], ["cloud", t.fCloud], ["local", t.fLocal]])}
    ${select("fProvider", t.fProvider, [["all", t.fAll], ...Object.entries(M.PROVIDERS)])}
    ${num("fBudget", t.fBudget)}
    ${select("fChip", t.fChip, [["all", t.fAny]])}
    ${select("fMem", t.fMem, [["all", t.fAny]])}
  </div>
  <p class="fine"><button class="btn q" type="button" id="fReset">${esc(t.fReset)}</button> <span id="rowCount" aria-live="polite"></span></p>
</section>`;
  const calc = `<section class="k x4" id="calc" hidden aria-labelledby="calcTitle">
  <h2 id="calcTitle">${esc(t.calcTitle)}</h2>
  <p>${esc(t.calcIntro)}</p>
  <div class="cols"><div>
  <div class="field-grid">
    ${num("inTok", t.inTok)}${num("outTok", t.outTok)}${num("cachedPct", t.cachedShare, ' max="100"')}
  </div>
  <details class="paste"><summary>${esc(t.paste)}</summary>
    <textarea id="pasteBox" rows="5" spellcheck="false" autocomplete="off" aria-label="${esc(t.paste)}"></textarea>
    <p><button class="btn q" type="button" id="pasteBtn">${esc(t.pasteUse)}</button> <span class="fine" id="pasteMsg" aria-live="polite"></span></p>
  </details>
  <h3>${esc(t.numbers)}</h3>
  <div class="field-grid">
    <label class="field"><span>${esc(t.currency)}</span><input id="cur" type="text" list="currencyList" maxlength="3" autocomplete="off" autocapitalize="characters" value="USD"></label>
    <datalist id="currencyList">${currencyOptions}</datalist>
    ${num("rate", t.rate)}${num("kwh", t.kwh)}${num("watts", t.watts)}${num("hoursDay", t.hours, ' max="24"')}
  </div>
  <p class="fine">${esc(t.rateHelp)}</p><p class="fine">${esc(t.wattsHelp)}</p>
  </div><div>
  <h3>${esc(t.resTitle)}</h3>
  <div class="table-scroll" tabindex="0"><table class="models calc-table"><thead><tr><th scope="col">${esc(t.resModel)}</th><th scope="col" class="num">${esc(t.resCost)}</th><th scope="col" class="num">${esc(t.resSpeed)}</th><th scope="col" class="num">${esc(t.resTime)}</th></tr></thead><tbody id="resBody"></tbody></table></div>
  <p class="fine" id="resNote"></p>
  </div></div>
</section>`;
  const elec = `<section class="k x2" id="elec" hidden aria-labelledby="elecTitle">
  <h2 id="elecTitle">${esc(t.elecTitle)}</h2>
  <p>${esc(t.elecIntro)}</p>
  <div class="field-grid">
    ${num("elSpeed", t.elecSpeed)}
    ${select("elCompare", t.elecCompare, cloud.filter((r) => r.output != null).map((r) => [r.id, r.name]))}
  </div>
  <dl class="result-list" id="elOut" aria-live="polite"></dl>
  <p class="fine">${esc(t.elecFootnote)}</p>
</section>`;
  const cloudPrices = priced(M, models), best = cloudPrices.length ? cheapest(cloudPrices) : [];
  const hide = M.emptyColumns(rows), view = { hide, top: cloudPrices.length ? cloudPrices.at(-1).blended : 0 };
  const mainBody = `<h1>${esc(t.h1)}</h1>
<div class="w">
${best.length ? `<section class="k x2 gr"><h2>${esc(dict["home.cheap"])}</h2><p class="n">${M.usd(best[0].blended)}</p><p class="who">${best.map((r) => esc(r.name)).join("<br>")}</p><p class="sm">${esc(dict["home.cheapD"])}</p>${conditions(best)}</section>` : ""}
${dateCards}
<section class="k x4"><h2>${esc(t.tableH)}</h2>
<noscript><p>${esc(t.noscript)}</p></noscript>
${tools}
<div class="table-scroll" tabindex="0"><table class="models rank-table" id="rankTable"><thead>${M.headerHtml(lang, hide)}</thead><tbody id="rankBody">${ordered.map((r) => M.rowHtml(r, lang, view)).join("")}</tbody></table></div>
${datesLine}
</section>
${calc}
${elec}
<section class="k x2 grow"><h2>${esc(t.methodH)}</h2><p>${esc(t.blendNote)}</p><p>${esc(t.speedNote)}</p><p>${esc(t.smartNote)}</p>
<ul class="src">${Object.values(models.sources || {}).map((s) => `<li><a class="txt" href="${esc(s.url)}" rel="noopener">${esc(s.name)}</a> <span>${esc(M.fill(t.checkedOn, { d: s.checked }))}</span></li>`).join("")}</ul>${generated ? `<p>${esc(t.dataAsOf)} ${esc(generated)}</p>` : ""}</section>
</div>
${links("prices", "chips")}`;
  const own = lang === "en" || lang === "zh" ? [] : [`assets/models-${lang}.js`];
  pages.push({ path: `${prefix}models/index.html`, dir: "models/", nav: "models/", title: t.title, description: t.desc, body: mainBody, lastmod: models.lastReviewed,
    jsonLd: [crumbs(t.linkRanking)], scripts: ["assets/models-core.js", ...own, "assets/models-page.js"] });

  // ---- local LLM speed by Mac chip ----
  const apple = (r) => /^Apple M/.test(r.chip);
  const chipTable = (list, speedHeader) => {
    const sorted = list.slice().sort((a, b) => a.chip.localeCompare(b.chip) || a.memGB - b.memGB || a.name.localeCompare(b.name) || (b.speed?.value ?? 0) - (a.speed?.value ?? 0));
    return `<div class="table-scroll" tabindex="0"><table class="models"><thead><tr><th scope="col">${esc(t.chipsChip)}</th><th scope="col" class="num">${esc(t.chipsMemory)}</th><th scope="col">${esc(t.cModel)}</th><th scope="col">${esc(t.chipsEngine)}</th><th scope="col" class="num">${esc(speedHeader)}</th><th scope="col" class="num">${esc(t.chipsPrompt)}</th><th scope="col" class="num">${esc(t.chipsPeople)}</th></tr></thead><tbody>${sorted.map((r) =>
      `<tr><td>${esc(r.chip)}</td><td class="num">${esc(Number(r.memGB))} GB</td><td><strong>${esc(r.name)}</strong></td><td>${esc(M.ENGINES[r.engine] || r.engine)}</td><td class="num">${esc(r.prelim ? "≈" + Math.round(Number(r.speed.value)) : Number(r.speed.value))}</td><td class="num">${r.promptTps != null ? esc(Math.round(Number(r.promptTps))) : esc(t.none)}</td><td class="num">${esc(Number(r.people))}</td></tr>`).join("")}</tbody></table></div>`;
  };
  const published = local.filter((r) => apple(r) && !r.prelim), prelim = local.filter((r) => apple(r) && r.prelim);
  const empty = `<section class="k x4"><h2>${esc(t.chipsEmptyTitle)}</h2><p>${esc(t.chipsEmpty)}</p>
<h3>${esc(t.chipsHow)}</h3><ol><li>${esc(t.chipsHow1)}</li><li>${esc(t.chipsHow2)}</li><li>${esc(t.chipsHow3)}</li></ol>
<div class="table-scroll" tabindex="0"><pre><code>${esc(t.chipsCmd)}</code></pre></div></section>`;
  const chipsBody = `<h1>${esc(t.chipsH1)}</h1><p class="lede">${esc(t.chipsIntro)}</p>
<div class="w low">
${published.length ? `<section class="k x4"><h2>${esc(t.chipsGen)}</h2>${chipTable(published, t.chipsGen)}</section>` : ""}
${prelim.length ? `<section class="k x4"><h2>${esc(t.chipsPrelimTitle)}</h2><p>${esc(t.chipsPrelimNote)}</p>${chipTable(prelim, t.chipsGen)}</section>` : ""}
${!published.length && !prelim.length ? empty : ""}
<section class="k x4"><h2>${esc(t.methodH)}</h2><p>${esc(t.speedNote)}</p>${generated ? `<p>${esc(M.fill(t.chipsAsOf, { d: generated }))}</p>` : ""}</section>
</div>
${links("rank", "prices")}`;
  pages.push({ path: `${prefix}models/local-llm-speed-by-mac-chip.html`, dir: "models/local-llm-speed-by-mac-chip", nav: "models/", title: t.chipsTitle, description: t.chipsDesc, body: chipsBody,
    lastmod: generated || models.lastReviewed, jsonLd: [crumbs(t.chipsH1, "models/local-llm-speed-by-mac-chip")] });

  // ---- API price comparison ----
  const byPrice = M.defaultOrder(cloud);
  const lowCard = (title, field) => {
    const low = Math.min(...byPrice.filter((r) => r[field] != null).map((r) => r[field]));
    return `<section class="k"><h2>${esc(title)}</h2><p class="n">${M.usd(low)}</p><p>${byPrice.filter((r) => r[field] === low).map((r) => esc(r.name)).join("<br>")}</p>${conditions(byPrice.filter((r) => r[field] === low))}</section>`;
  };
  const table = (heads, body) => `<div class="table-scroll" tabindex="0"><table class="models"><thead><tr>${heads.map((h, i) => `<th scope="col"${i ? ' class="num"' : ""}>${esc(h)}</th>`).join("")}</tr></thead><tbody>${body}</tbody></table></div>`;
  const cell = (v) => `<td class="num">${v == null ? esc(t.none) : M.usd(v)}</td>`;
  const makers = Object.keys(M.PROVIDERS).filter((p) => byPrice.some((r) => r.provider === p));
  const makerCard = (p) => {
    const list = byPrice.filter((r) => r.provider === p);
    const from = [...new Set(list.map((r) => r.priceSrc))].map((k) => (models.sources || {})[k]).filter(Boolean);
    return `<section class="k x2"><h2><i class="dot p-${esc(p)}"></i>${esc(M.PROVIDERS[p])}</h2>
${table([t.cModel, t.cInput, t.cOutput, t.cBlended], list.map((r) => `<tr><th scope="row"><strong>${esc(r.name)}</strong>${r.priceNote ? `<div class="note">${esc(M.noteText(r.priceNote, lang))}</div>` : ""}</th>${cell(r.input)}${cell(r.output)}${cell(r.blended)}</tr>`).join(""))}
${from.map((s) => `<p class="from">${esc(M.fill(t.checkedOn, { d: s.checked }))} ${source(s)}</p>`).join("")}</section>`;
  };
  const first = byPrice.find((r) => r.blended != null), tied = first ? byPrice.filter((r) => r.blended === first.blended) : [];
  const names = new Intl.ListFormat(L.locale, { type: "conjunction" }).format(tied.map((r) => r.name + (condition(M, r, lang) ? ` (${condition(M, r, lang)})` : "")));
  const faq = first ? [[t.pricesFaqQ1, M.fill(t.pricesFaqA1, { name: names, price: M.usd(first.blended) })], [t.pricesFaqQ2, t.pricesFaqA2], [t.pricesFaqQ3, t.pricesFaqA3]] : [];
  const pricesBody = `<h1>${esc(t.pricesH1)}</h1><p class="lede">${esc(t.pricesSub)}</p>
<div class="w small">
${byPrice.length ? lowCard(t.lowIn, "input") + "\n" + lowCard(t.lowOut, "output") : ""}
${dateCards}
</div>
<div class="w low">
${makers.map(makerCard).join("\n")}
<section class="k x4"><h2>${esc(t.cacheH)}</h2>
${table([t.cModel, t.cCache, t.pricesWritePrice, t.cContext], byPrice.map((r) => `<tr><th scope="row">${M.nameHtml({ ...r, priceNote: null }, lang)}</th>${cell(r.cacheRead)}${cell(r.cacheWrite)}<td class="num">${esc(r.context || t.none)}</td></tr>`).join(""))}</section>
<section class="k x4"><div class="cols three">${faq.map(([q, a]) => `<div><h2>${esc(q)}</h2><p>${esc(a)}</p></div>`).join("")}</div>
${datesLine}</section>
</div>
${links("rank", "chips")}`;
  pages.push({ path: `${prefix}models/llm-api-price-comparison.html`, dir: "models/llm-api-price-comparison", nav: "models/llm-api-price-comparison", title: t.pricesTitle, description: t.pricesDesc, body: pricesBody, lastmod: models.lastReviewed,
    jsonLd: [crumbs(t.linkPrices, "models/llm-api-price-comparison"), ...(faq.length ? [{ "@context": "https://schema.org", "@type": "FAQPage", mainEntity: faq.map(([q, a]) => ({ "@type": "Question", name: q, acceptedAnswer: { "@type": "Answer", text: a } })) }] : [])] });
  return pages;
}
