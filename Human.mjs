// How the bots below 1400 choose a move, to play like people at that level
// rather than like an engine with random moves thrown in.
//
// An engine scores every legal move (Stockfish with MultiPV, or the built-in
// search). The bot then picks among them at random, weighted by
//   - how much worse than the best move each one is, softened by a rating
//     dependent tolerance (a 200 shrugs off losing a piece, a 1100 rarely);
//   - how natural it looks to a human: captures (more so the greedier the
//     rating), checks, developing, central pawns, castling, moving a piece
//     that is attacked; edge pawns, early rook and king moves, and
//     undeveloping are unlikely, as are underpromotions.
// Now and then it is "blind": it does not see what the opponent threatens
// and judges moves only by what they take, which is how beginners hang
// pieces and walk into traps.

import { legalMoves, makeMove, moveToUci, isAttacked, inCheck } from "./Chess.mjs"

export const HUMAN_BELOW = 1400
const VAL = { p: 1, n: 3, b: 3, r: 5, q: 9, k: 0 }

export function profile(elo) {
  const e = Math.max(200, Math.min(HUMAN_BELOW - 1, Number(elo) || 200))
  const t = (e - 200) / (HUMAN_BELOW - 200) // 0 at 200, nearly 1 at 1399
  return {
    // Steep at the bottom, flat near the top: 200 600cp, 600 ~295, 900
    // ~145, 1300 ~55 (the last calibrated against Stockfish's 1400).
    temp: Math.round(50 + 550 * (1 - t) * (1 - t)), // centipawns of loss it tolerates
    blind: 0.02 + 0.5 * Math.pow(1 - t, 1.5),        // chance of not seeing threats
    greed: 2.0 - 1.2 * t,            // appetite for captures
    depth: e < 600 ? 6 : e < 1000 ? 8 : 10
  }
}

// Stockfish at full strength, scoring every move (MultiPV) to a shallow depth.
export function stockfishCommands(moves, elo) {
  const p = profile(elo)
  const list = (moves || []).join(" ")
  return [
    "uci",
    "setoption name UCI_LimitStrength value false",
    "setoption name Skill Level value 20",
    "setoption name MultiPV value 128",
    "ucinewgame",
    "position startpos" + (list ? " moves " + list : ""),
    "go depth " + p.depth + " movetime 1500"
  ].join("\n") + "\n"
}

// Collects Stockfish "info ... multipv k score cp|mate n ... pv <move>"
// lines into { uci: score for the side to move }, keeping the deepest.
export function readInfo(line, acc) {
  if (line.indexOf("info ") !== 0 || line.indexOf(" multipv ") < 0 || line.indexOf(" pv ") < 0) return acc
  const t = line.split(" ")
  const at = name => t.indexOf(name)
  const depth = Number(t[at("depth") + 1])
  const kind = t[at("score") + 1], value = Number(t[at("score") + 2])
  const uci = t[at("pv") + 1]
  if (!uci || !(depth >= 0) || !isFinite(value)) return acc
  const cp = kind === "mate" ? (value > 0 ? 30000 - value * 10 : -30000 - value * 10) : value
  const seen = acc.depths[uci]
  if (seen === undefined || depth >= seen) { acc.scores[uci] = cp; acc.depths[uci] = depth }
  return acc
}
export function newInfo() { return { scores: {}, depths: {} } }

function squareOf(name) {
  return "abcdefgh".indexOf(name[0]) + (8 - Number(name[1])) * 8
}

function captured(state, m) {
  if (m.flag === "ep") return "p"
  const v = state.board[m.to]
  return v ? v.toLowerCase() : ""
}

// What a move takes (and promotes to), in pawns: all a blind bot sees.
function gain(state, m) {
  const v = captured(state, m)
  return (v ? VAL[v] : 0) + (m.promo ? VAL[m.promo] - 1 : 0)
}

// last: the bot's own previous move (UCI), if any.
export function naturalness(state, m, p, blind, last) {
  const piece = state.board[m.from]
  const l = piece.toLowerCase()
  const me = state.turn, them = me === "w" ? "b" : "w"
  const back = me === "w" ? 7 : 0
  const fromRow = Math.floor(m.from / 8), toRow = Math.floor(m.to / 8), file = m.from % 8
  const opening = state.fullmove <= 10
  const victim = captured(state, m)
  let w = 1
  if (victim) w *= 1 + p.greed * (VAL[victim] >= VAL[l] ? 1 : 0.5)
  if (m.promo) w *= m.promo === "q" ? 3 : 0.05
  if (inCheck(makeMove(state, m), them)) w *= 1.6
  if (m.flag === "castle") w *= 1.8
  else if (l === "k") w *= opening ? 0.25 : 0.7
  if (opening) {
    if ((l === "n" || l === "b") && fromRow === back) w *= 1.7
    if ((l === "n" || l === "b") && toRow === back) w *= 0.3
    if (l === "p" && (file === 3 || file === 4)) w *= 1.6
    if (l === "p" && (file === 0 || file === 7)) w *= 0.2
    if (l === "p" && (file === 1 || file === 6)) w *= 0.6
    if (l === "r") w *= 0.4
    if (l === "q") w *= p.greed > 1.8 ? 1.4 : 0.8 // beginners love an early queen
  } else if (l === "p" && (file === 0 || file === 7) && !victim) {
    w *= 0.6
  }
  // People rarely take their last move straight back, and in the opening
  // rarely move the same piece twice in a row.
  if (last && last.length >= 4) {
    const lastFrom = squareOf(last.substr(0, 2)), lastTo = squareOf(last.substr(2, 2))
    if (m.from === lastTo && m.to === lastFrom) w *= 0.15
    else if (opening && m.from === lastTo && !victim) w *= 0.5
  }
  // Seeing that a piece is attacked and moving it.
  if (!blind && l !== "p" && l !== "k" && isAttacked(state.board, m.from, them)) w *= 1.8
  return w
}

// scores: { uci: centipawns for the side to move } (may be partial or empty).
// moves: the game so far, to see the bot's own last move (optional).
export function choose(state, scores, elo, random, moves) {
  const rand = random || Math.random
  const last = moves && moves.length >= 2 ? moves[moves.length - 2] : ""
  const legal = legalMoves(state)
  if (!legal.length) return ""
  const p = profile(elo)
  const blind = rand() < p.blind
  let best = -Infinity
  for (const m of legal) {
    const s = scores[moveToUci(m)]
    if (typeof s === "number" && s > best) best = s
  }
  const sighted = !blind && best > -Infinity
  // A mate in one is usually spotted, more reliably the stronger the bot.
  if (sighted && best >= 29990 && rand() < 0.45 + 0.55 * (p.depth >= 8 ? 1 : 0.4)) {
    for (const m of legal) if (scores[moveToUci(m)] === best) return moveToUci(m)
  }
  const weights = legal.map(m => {
    const s = scores[moveToUci(m)]
    // Moves the engine did not score count as clearly worse than the best.
    // Blind, it only sees what a move takes, and not sharply: a loose
    // preference for captures, not a hunt for the biggest one.
    if (!sighted) return Math.exp(gain(state, m) * 100 / 300) * naturalness(state, m, p, blind, last)
    const loss = best - (typeof s === "number" ? s : best - p.temp * 2)
    return Math.exp(-Math.min(loss, p.temp * 12) / p.temp) * naturalness(state, m, p, blind, last)
  })
  let total = 0
  for (const w of weights) total += w
  let r = rand() * total
  for (let i = 0; i < legal.length; i++) {
    r -= weights[i]
    if (r <= 0) return moveToUci(legal[i])
  }
  return moveToUci(legal[legal.length - 1])
}
