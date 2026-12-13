// Post-game review, rating estimates and the daily puzzle's validation,
// kept free of Qt so node can test them.

import { replay, parseSan, isUci, findMove, initialState, makeMove, moveToUci } from "./Chess.mjs"

// Scores are centipawns for white. A move is judged by how much it lowers
// the mover's chance of winning (as lichess does), so dropping from +7 to +4
// in a won game is not a blunder but throwing away an equal game is.
function winChance(cp) {
  const c = Math.max(-1000, Math.min(1000, cp))
  return 1 / (1 + Math.pow(10, -c / 400))
}

// loss: drop in win chance, 0..1.
export function classify(loss) {
  if (loss >= 0.2) return "blunder"
  if (loss >= 0.1) return "mistake"
  if (loss >= 0.05) return "inaccuracy"
  return ""
}

// evals[k]: score for white of the position after k moves. best[k]: the
// best move in that position. Returns one entry per move the player made
// that lost ground: { ply, kind, loss, best }.
export function review(moves, evals, best, playerColor) {
  const out = []
  for (let ply = 0; ply < moves.length; ply++) {
    const mover = ply % 2 === 0 ? "w" : "b"
    if (mover !== playerColor) continue
    if (typeof evals[ply] !== "number" || typeof evals[ply + 1] !== "number") continue
    const sign = playerColor === "w" ? 1 : -1
    const loss = winChance(sign * evals[ply]) - winChance(sign * evals[ply + 1])
    const kind = classify(loss)
    if (kind && best[ply] && best[ply] !== moves[ply]) out.push({ ply, kind, loss: Math.round(loss * 100) / 100, best: best[ply] })
  }
  return out
}

// Win percentage (0..100) for white from a centipawn score, lichess's curve.
// Also sizes the evaluation bar.
export function winPercent(cp) {
  const c = Math.max(-1000, Math.min(1000, cp))
  return 50 + 50 * (2 / (1 + Math.exp(-0.00368208 * c)) - 1)
}

// Accuracy (0..100) for one side over a game, from the drop in its win
// percentage on each of its moves (lichess's per-move formula, averaged).
export function accuracy(evals, color) {
  const sign = color === "w" ? 1 : -1
  let total = 0, count = 0
  for (let ply = color === "w" ? 0 : 1; ply + 1 < evals.length; ply += 2) {
    if (typeof evals[ply] !== "number" || typeof evals[ply + 1] !== "number") continue
    const before = winPercent(sign * evals[ply])
    const after = winPercent(sign * evals[ply + 1])
    const a = 103.1668 * Math.exp(-0.04354 * Math.max(0, before - after)) - 3.1669
    total += Math.max(0, Math.min(100, a))
    count++
  }
  return count ? Math.round(total / count * 10) / 10 : 0
}

// A score for display: "+1.4", "-0.3", "M3" (mate in 3, for the side whose
// sign it carries). `mateIn` gives the moves to mate when the score is one.
export function formatEval(cp, mateIn) {
  if (Math.abs(cp) >= 50000) return (cp > 0 ? "M" : "-M") + (mateIn > 0 ? mateIn : "")
  const pawns = cp / 100
  return (pawns > 0 ? "+" : pawns < 0 ? "" : "") + pawns.toFixed(1)
}

export function summary(marks) {
  const counts = { blunder: 0, mistake: 0, inaccuracy: 0 }
  for (const m of marks) counts[m.kind]++
  return counts
}

// Elo update after a game against a bot. score: 1 win, 0.5 draw, 0 loss.
// New players move faster so the estimate settles in a few games.
export function updateRating(rating, games, botElo, score) {
  const expected = 1 / (1 + Math.pow(10, (botElo - rating) / 400))
  const k = games < 10 ? 60 : games < 30 ? 32 : 20
  return Math.max(100, Math.min(3000, Math.round(rating + k * (score - expected))))
}

// The bot rating to try next: the nearest step at or just above you.
export function suggestedBot(rating) {
  return Math.max(200, Math.min(2500, Math.round(rating / 100) * 100))
}

// --- Daily puzzle -----------------------------------------------------------

function sanTokens(pgn) {
  return pgn
    .replace(/\[[^\]]*\]/g, " ")
    .replace(/\{[^}]*\}/g, " ")
    .replace(/\([^)]*\)/g, " ")
    .split(/\s+/)
    .filter(t => t && !/^\d+\.+$/.test(t) && !/^(1-0|0-1|1\/2-1\/2|\*)$/.test(t))
    .map(t => t.replace(/^\d+\.+/, ""))
    .filter(t => t)
}

// Checks lichess's daily puzzle JSON and turns it into the moves that lead
// to the puzzle and the solution. Returns null for anything unexpected.
export function parseDailyPuzzle(data) {
  if (!data || typeof data !== "object") return null
  const game = data.game, puzzle = data.puzzle
  if (!game || !puzzle || typeof game.pgn !== "string" || game.pgn.length > 20000) return null
  if (typeof puzzle.id !== "string" || !/^[A-Za-z0-9]{1,12}$/.test(puzzle.id)) return null
  if (!Array.isArray(puzzle.solution) || !puzzle.solution.length || puzzle.solution.length > 30) return null
  if (!puzzle.solution.every(isUci)) return null
  const rating = Number(puzzle.rating)
  const tokens = sanTokens(game.pgn)
  if (tokens.length > 600) return null

  let state = initialState()
  const moves = []
  for (const t of tokens) {
    const m = parseSan(state, t)
    if (!m) return null
    moves.push(moveToUci(m))
    state = makeMove(state, m)
  }
  // The PGN normally ends where the solver moves; fall back to initialPly.
  let start = moves
  if (!findMove(replay(start).state, puzzle.solution[0])) {
    const cut = Number(puzzle.initialPly) + 1
    if (!(cut > 0 && cut <= moves.length)) return null
    start = moves.slice(0, cut)
    if (!findMove(replay(start).state, puzzle.solution[0])) return null
  }
  // The whole solution must be legal from there.
  const check = replay(start.concat(puzzle.solution))
  if (check.moves.length !== start.length + puzzle.solution.length) return null
  return {
    id: puzzle.id,
    rating: isFinite(rating) ? Math.max(0, Math.min(4000, Math.round(rating))) : 0,
    start,
    solution: puzzle.solution.slice(),
    color: replay(start).state.turn
  }
}
