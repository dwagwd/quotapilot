// The site's languages and their text, read from the same browser scripts the pages use.
import { readFileSync } from "node:fs";
import { join } from "node:path";

export const runScripts = (root, ...files) => {
  const w = {};
  for (const f of files) new Function("window", readFileSync(join(root, "assets", f), "utf8"))(w);
  return w;
};
export const languages = (root) => runScripts(root, "i18n.js").I18N_LANGS;
export const languageOf = (root, code) => languages(root).find((l) => l.code === code);
export function dictOf(root, code) {
  const { I18N } = runScripts(root, "i18n.js");
  const own = code === "en" || code === "zh" ? I18N[code] : (runScripts(root, `i18n-${code}.js`).I18N || {})[code];
  return { ...I18N.en, ...(code === "zh-Hans" ? I18N.zh : {}), ...own };
}
// models-core.js with every language's text; en and zh live in the file itself.
export const loadCore = (root) => runScripts(root, "models-core.js", ...languages(root).filter((l) => l.code !== "en" && l.code !== "zh").map((l) => `models-${l.code}.js`)).AQW_MODELS;
