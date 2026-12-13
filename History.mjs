// Finished games: building entries, reading the history file back safely,
// and PGN export. No Qt, so node can test it.

import { isUci, clampElo, replay } from "./Chess.mjs"

export const MAX_GAMES = 500
const RESULTS = ["checkmate", "stalemate", "fifty", "material", "repetition", "resigned", "agreed", "timeout", "timeoutDraw"]
const KINDS = ["blunder", "mistake", "inaccuracy"]

export function newId(now, random) {
  return (now || Date.now()).toString(36) + "-" + Math.floor((random || Math.random)() * 1e6).toString(36)
}

// win, loss or draw for the player. `finalTurn` is who was to move at the end.
export function outcomeFor(result, finalTurn, playerColor) {
  // Checkmated or out of time: the side to move lost.
  if (result === "checkmate" || result === "timeout") return finalTurn === playerColor ? "loss" : "win"
  if (result === "resigned") return "loss"
  return "draw"
}

export function makeEntry(g) {
  return {
    id: g.id,
    date: g.date,
    moves: g.moves.slice(),
    playerColor: g.playerColor,
    elo: g.elo,
    result: g.result,
    outcome: outcomeFor(g.result, g.finalTurn, g.playerColor),
    rated: !!g.rated,
    ratingChange: g.ratingChange || 0,
    review: null
  }
}

// Newest first, capped.
export function addEntry(list, entry) {
  return [entry].concat((list || []).filter(e => e.id !== entry.id)).slice(0, MAX_GAMES)
}

export function removeEntry(list, id) {
  return (list || []).filter(e => e.id !== id)
}

export function withReview(list, id, review) {
  return (list || []).map(e => e.id === id ? Object.assign({}, e, { review: cleanReview(review, e.moves.length) }) : e)
}

function num(v, lo, hi) {
  const n = Number(v)
  return isFinite(n) ? Math.max(lo, Math.min(hi, n)) : null
}

function cleanReview(r, moveCount) {
  if (!r || typeof r !== "object" || !Array.isArray(r.evals) || !Array.isArray(r.best)) return null
  if (r.evals.length !== moveCount + 1 || r.best.length !== moveCount + 1) return null
  const evals = r.evals.map(v => num(v, -100000, 100000))
  if (evals.some(v => v === null)) return null
  const best = r.best.map(b => isUci(b) ? b : "")
  const marks = (Array.isArray(r.marks) ? r.marks : []).slice(0, 1000).filter(m => m
    && Number.isInteger(m.ply) && m.ply >= 0 && m.ply < moveCount
    && KINDS.includes(m.kind) && isUci(m.best) && (m.side === "you" || m.side === "bot"))
    .map(m => ({ ply: m.ply, kind: m.kind, best: m.best, side: m.side, loss: num(m.loss, 0, 1) || 0 }))
  const counts = { blunder: 0, mistake: 0, inaccuracy: 0 }
  const botCounts = { blunder: 0, mistake: 0, inaccuracy: 0 }
  for (const m of marks) (m.side === "you" ? counts : botCounts)[m.kind]++
  const acc = r.accuracy || {}
  return {
    marks, counts, botCounts, evals, best,
    accuracy: { you: num(acc.you, 0, 100) || 0, bot: num(acc.bot, 0, 100) || 0 },
    source: r.source === "stockfish" ? "stockfish" : "builtin"
  }
}

// Reads the history file's contents as untrusted input: anything malformed
// is dropped, numbers are clamped, moves must be UCI (they replay only while
// legal when a game is opened).
export function parseHistory(text) {
  let data
  try { data = JSON.parse(text) } catch (e) { return [] }
  const games = data && Array.isArray(data.games) ? data.games : []
  const out = []
  for (const g of games.slice(0, MAX_GAMES)) {
    if (!g || typeof g !== "object") continue
    if (typeof g.id !== "string" || !/^[0-9a-z-]{1,40}$/.test(g.id)) continue
    if (typeof g.date !== "string" || g.date.length > 40 || isNaN(Date.parse(g.date))) continue
    if (!Array.isArray(g.moves) || g.moves.length > 1000 || !g.moves.every(isUci)) continue
    if (g.playerColor !== "w" && g.playerColor !== "b") continue
    if (!RESULTS.includes(g.result)) continue
    if (!["win", "loss", "draw"].includes(g.outcome)) continue
    out.push({
      id: g.id,
      date: g.date,
      moves: g.moves.slice(),
      playerColor: g.playerColor,
      elo: clampElo(g.elo),
      result: g.result,
      outcome: g.outcome,
      rated: g.rated === true,
      ratingChange: Math.round(num(g.ratingChange, -500, 500) || 0),
      review: cleanReview(g.review, g.moves.length)
    })
  }
  return out
}

export function serialize(list) {
  return JSON.stringify({ version: 1, games: list || [] }) + "\n"
}

function tag(name, value) {
  return "[" + name + " \"" + String(value).replace(/["\\\n\r]/g, "") + "\"]"
}

// A PGN of a game: headers, then numbered moves in standard notation.
export function pgn(entry, labels) {
  const l = labels || {}
  const game = replay(entry.moves, 1000)
  const d = new Date(entry.date)
  const pad = n => String(n).padStart(2, "0")
  const date = isNaN(d) ? "????.??.??" : d.getFullYear() + "." + pad(d.getMonth() + 1) + "." + pad(d.getDate())
  const you = l.you || "You"
  const bot = (l.bot || "Bot %1").replace("%1", entry.elo)
  const white = entry.playerColor === "w" ? you : bot
  const black = entry.playerColor === "w" ? bot : you
  let result = "*"
  if (entry.outcome === "draw") result = "1/2-1/2"
  else if (entry.outcome === "win") result = entry.playerColor === "w" ? "1-0" : "0-1"
  else if (entry.outcome === "loss") result = entry.playerColor === "w" ? "0-1" : "1-0"
  const head = [
    tag("Event", l.event || "Omarchy Chess"), tag("Site", "Omarchy"), tag("Date", date),
    tag("White", white), tag("Black", black), tag("Result", result)
  ]
  const words = []
  game.sans.forEach((s, i) => {
    if (i % 2 === 0) words.push((i / 2 + 1) + ".")
    words.push(s)
  })
  words.push(result)
  const lines = []
  let line = ""
  for (const w of words) {
    if (line && line.length + 1 + w.length > 79) { lines.push(line); line = w }
    else line = line ? line + " " + w : w
  }
  if (line) lines.push(line)
  return head.join("\n") + "\n\n" + lines.join("\n") + "\n"
}
