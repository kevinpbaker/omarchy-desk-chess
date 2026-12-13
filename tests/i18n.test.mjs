// Checks every translation catalog in i18n/ against en.json: the same keys,
// the same %N placeholders in every form, plural entries with exactly the
// categories Omarchy's plural rules use for that language, and no markup.
//
//   node tests/i18n.test.mjs [code ...]

import fs from "node:fs"
import path from "node:path"
import { createRequire } from "node:module"

const dir = path.join(path.dirname(new URL(import.meta.url).pathname), "..", "i18n")
const omarchy = process.env.OMARCHY_PATH || "/usr/share/omarchy"
const require = createRequire(import.meta.url)
const Plural = require(path.join(omarchy, "shell/Commons/Plural.js"))
const locales = JSON.parse(fs.readFileSync(path.join(omarchy, "default/i18n/locales.json"), "utf8"))
const codes = (Array.isArray(locales) ? locales.map(l => l.code || l) : Object.keys(locales)).filter(c => c !== "en")

const en = JSON.parse(fs.readFileSync(path.join(dir, "en.json"), "utf8"))
const placeholders = s => (s.match(/%\d/g) || []).sort().join(",")
const wanted = process.argv.slice(2)

let problems = 0
const report = (code, msg) => { problems++; console.log(code + ": " + msg) }

for (const code of wanted.length ? wanted : codes) {
  const file = path.join(dir, code + ".json")
  if (!fs.existsSync(file)) { report(code, "missing catalog"); continue }
  let cat
  try { cat = JSON.parse(fs.readFileSync(file, "utf8")) } catch (e) { report(code, "not JSON: " + e.message); continue }
  const need = Plural.categories(code)
  for (const key of Object.keys(cat)) if (!(key in en)) report(code, "unknown key " + key)
  for (const [key, source] of Object.entries(en)) {
    const value = cat[key]
    if (value === undefined) { report(code, "missing " + key); continue }
    if (typeof source === "string") {
      if (typeof value !== "string" || !value.trim()) { report(code, key + " must be a non-empty string"); continue }
      if (placeholders(value) !== placeholders(source)) report(code, key + " placeholders " + placeholders(value) + " != " + placeholders(source))
      if (/[<>]/.test(value) && !/[<>]/.test(source)) report(code, key + " contains markup characters")
      continue
    }
    if (!value || typeof value !== "object" || Array.isArray(value)) { report(code, key + " must be a plural object"); continue }
    const got = Object.keys(value).sort().join(",")
    if (got !== need.slice().sort().join(",")) report(code, key + " categories " + got + " != " + need.join(","))
    const ph = placeholders(source.other)
    for (const [cat2, form] of Object.entries(value)) {
      if (typeof form !== "string" || !form.trim()) report(code, key + "." + cat2 + " empty")
      else if (placeholders(form) !== ph) report(code, key + "." + cat2 + " placeholders " + placeholders(form) + " != " + ph)
    }
  }
}

console.log(problems ? problems + " problems" : "ok")
process.exit(problems ? 1 : 0)
