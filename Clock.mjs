// Chess clocks. Pure functions over a small object, so node can test them
// and QML sees a new value on every change:
//   { control, base, inc, w, b, turn, paused, since }
// w and b are milliseconds left as of `since` for the side whose clock runs
// (`turn`; "" until white's first move starts black's clock).

import { colorOf } from "./Chess.mjs"

export const CONTROLS = ["none", "1+0", "2+1", "3+0", "3+2", "5+0", "5+3", "10+0", "10+5", "15+10", "30+0"]

export function parseControl(id) {
  const m = /^(\d{1,2})\+(\d{1,2})$/.exec(String(id))
  if (!m || CONTROLS.indexOf(id) < 0) return null
  return { base: Number(m[1]) * 60000, inc: Number(m[2]) * 1000 }
}

export function create(id) {
  const c = parseControl(id)
  if (!c) return null
  return { control: id, base: c.base, inc: c.inc, w: c.base, b: c.base, turn: "", paused: true, since: 0 }
}

export function remaining(c, side, now) {
  if (!c) return 0
  const left = c[side] - (c.turn === side && !c.paused ? now - c.since : 0)
  return Math.max(0, left)
}

// After `mover` moves: charge their time, add the increment, start the other
// clock. White's first move starts the clocks and costs nothing.
export function moved(c, mover, now) {
  if (!c) return c
  const next = Object.assign({}, c)
  const other = mover === "w" ? "b" : "w"
  if (c.turn === mover) next[mover] = remaining(c, mover, now) + c.inc
  next.turn = other
  next.since = now
  return next
}

export function pause(c, now) {
  if (!c || c.paused) return c
  const next = Object.assign({}, c)
  if (c.turn) next[c.turn] = remaining(c, c.turn, now)
  next.paused = true
  return next
}

export function resume(c, now) {
  if (!c || !c.paused) return c
  return Object.assign({}, c, { paused: false, since: now })
}

// After a take-back: the times stay, the clock of `side` is the one to run.
export function setTurn(c, side, now) {
  if (!c || !c.turn) return c
  const p = pause(c, now)
  return Object.assign({}, p, { turn: side, paused: c.paused, since: now })
}

// The side whose time has run out, or "".
export function flagged(c, now) {
  if (!c || !c.turn || c.paused) return ""
  return remaining(c, c.turn, now) <= 0 ? c.turn : ""
}

// A flag only wins when the other side could still mate: a bare king, or a
// lone knight or bishop against a bare king, draws.
export function timeoutResult(board, flaggedSide) {
  const winner = flaggedSide === "w" ? "b" : "w"
  const mine = [], theirs = []
  for (const p of board) {
    if (!p || p.toLowerCase() === "k") continue
    ;(colorOf(p) === winner ? mine : theirs).push(p.toLowerCase())
  }
  if (mine.length === 0) return "timeoutDraw"
  if (mine.length === 1 && (mine[0] === "n" || mine[0] === "b") && theirs.length === 0) return "timeoutDraw"
  return "timeout"
}

// How long the bot may think with this much time left: about a fortieth of
// it plus most of the increment, never under 100 ms.
export function botBudget(left, inc) {
  return Math.max(100, Math.round(left / 40 + inc * 0.8))
}

// "4:59", "0:42", and tenths under ten seconds: "9.4".
export function format(ms) {
  const t = Math.max(0, ms)
  if (t < 10000) return (Math.floor(t / 100) / 10).toFixed(1)
  const s = Math.ceil(t / 1000)
  return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0")
}

// A saved clock, read as untrusted input. It comes back paused.
export function clean(data) {
  if (!data || typeof data !== "object") return null
  const c = create(data.control)
  if (!c) return null
  const ms = v => { const n = Number(v); return isFinite(n) ? Math.max(0, Math.min(c.base + 3600000, Math.round(n))) : c.base }
  c.w = ms(data.w)
  c.b = ms(data.b)
  c.turn = data.turn === "w" || data.turn === "b" ? data.turn : ""
  return c
}
