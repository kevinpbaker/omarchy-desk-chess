// Chess rules and a small alpha-beta engine, shared by the board (Service.qml)
// and the search thread (EngineWorker.mjs). No Qt dependencies, so it can be
// tested with plain `node`.
//
// Squares are 0..63 with 0 = a8 and 63 = h1 (row 0 is rank 8). Pieces are
// FEN letters: uppercase white, lowercase black, "" empty.

const FILES = "abcdefgh"

export function initialState() {
  const back = "rnbqkbnr"
  const board = new Array(64).fill("")
  for (let f = 0; f < 8; f++) {
    board[f] = back[f]
    board[8 + f] = "p"
    board[48 + f] = "P"
    board[56 + f] = back[f].toUpperCase()
  }
  return { board, turn: "w", castling: "KQkq", ep: -1, halfmove: 0, fullmove: 1 }
}

export function colorOf(piece) {
  if (!piece) return ""
  return piece === piece.toUpperCase() ? "w" : "b"
}

export function squareName(sq) {
  return FILES[sq % 8] + String(8 - Math.floor(sq / 8))
}

export function squareIndex(name) {
  const f = FILES.indexOf(name[0])
  const r = Number(name[1])
  if (f < 0 || !(r >= 1 && r <= 8)) return -1
  return (8 - r) * 8 + f
}

const KNIGHT = [[-2, -1], [-2, 1], [-1, -2], [-1, 2], [1, -2], [1, 2], [2, -1], [2, 1]]
const KING = [[-1, -1], [-1, 0], [-1, 1], [0, -1], [0, 1], [1, -1], [1, 0], [1, 1]]
const ROOK_DIRS = [[-1, 0], [1, 0], [0, -1], [0, 1]]
const BISHOP_DIRS = [[-1, -1], [-1, 1], [1, -1], [1, 1]]

function on(r, f) { return r >= 0 && r < 8 && f >= 0 && f < 8 }

// Whether `sq` is attacked by any piece of colour `by`.
export function isAttacked(board, sq, by) {
  const r = Math.floor(sq / 8), f = sq % 8
  const white = by === "w"
  // Pawns: a white pawn attacks upward (towards row 0).
  const pr = white ? r + 1 : r - 1
  const pawn = white ? "P" : "p"
  if (on(pr, f - 1) && board[pr * 8 + f - 1] === pawn) return true
  if (on(pr, f + 1) && board[pr * 8 + f + 1] === pawn) return true
  const knight = white ? "N" : "n"
  for (const [dr, df] of KNIGHT) {
    if (on(r + dr, f + df) && board[(r + dr) * 8 + f + df] === knight) return true
  }
  const king = white ? "K" : "k"
  for (const [dr, df] of KING) {
    if (on(r + dr, f + df) && board[(r + dr) * 8 + f + df] === king) return true
  }
  const rook = white ? "R" : "r", bishop = white ? "B" : "b", queen = white ? "Q" : "q"
  for (const [dr, df] of ROOK_DIRS) {
    let rr = r + dr, ff = f + df
    while (on(rr, ff)) {
      const p = board[rr * 8 + ff]
      if (p) { if (p === rook || p === queen) return true; break }
      rr += dr; ff += df
    }
  }
  for (const [dr, df] of BISHOP_DIRS) {
    let rr = r + dr, ff = f + df
    while (on(rr, ff)) {
      const p = board[rr * 8 + ff]
      if (p) { if (p === bishop || p === queen) return true; break }
      rr += dr; ff += df
    }
  }
  return false
}

function kingSquare(board, color) {
  const k = color === "w" ? "K" : "k"
  return board.indexOf(k)
}

export function inCheck(state, color) {
  const c = color || state.turn
  const k = kingSquare(state.board, c)
  return k >= 0 && isAttacked(state.board, k, c === "w" ? "b" : "w")
}

function pseudoMoves(state) {
  const { board, turn } = state
  const moves = []
  const enemy = turn === "w" ? "b" : "w"
  const add = (from, to, flag) => {
    const piece = board[from]
    const lower = piece.toLowerCase()
    const toRow = Math.floor(to / 8)
    if (lower === "p" && (toRow === 0 || toRow === 7)) {
      for (const promo of ["q", "r", "b", "n"]) moves.push({ from, to, promo, flag: flag || "" })
    } else {
      moves.push({ from, to, promo: "", flag: flag || "" })
    }
  }
  for (let sq = 0; sq < 64; sq++) {
    const piece = board[sq]
    if (!piece || colorOf(piece) !== turn) continue
    const r = Math.floor(sq / 8), f = sq % 8
    const lower = piece.toLowerCase()
    if (lower === "p") {
      const dir = turn === "w" ? -1 : 1
      const startRow = turn === "w" ? 6 : 1
      const one = (r + dir) * 8 + f
      if (on(r + dir, f) && !board[one]) {
        add(sq, one)
        const two = (r + 2 * dir) * 8 + f
        if (r === startRow && !board[two]) add(sq, two, "double")
      }
      for (const df of [-1, 1]) {
        if (!on(r + dir, f + df)) continue
        const t = (r + dir) * 8 + f + df
        if (board[t] && colorOf(board[t]) === enemy) add(sq, t)
        else if (t === state.ep) add(sq, t, "ep")
      }
    } else if (lower === "n" || lower === "k") {
      for (const [dr, df] of (lower === "n" ? KNIGHT : KING)) {
        if (!on(r + dr, f + df)) continue
        const t = (r + dr) * 8 + f + df
        if (!board[t] || colorOf(board[t]) === enemy) add(sq, t)
      }
      if (lower === "k") {
        const home = turn === "w" ? 60 : 4
        if (sq === home && !isAttacked(board, sq, enemy)) {
          const ks = turn === "w" ? "K" : "k", qs = turn === "w" ? "Q" : "q"
          if (state.castling.indexOf(ks) >= 0 && !board[sq + 1] && !board[sq + 2]
            && !isAttacked(board, sq + 1, enemy) && !isAttacked(board, sq + 2, enemy)) {
            add(sq, sq + 2, "castle")
          }
          if (state.castling.indexOf(qs) >= 0 && !board[sq - 1] && !board[sq - 2] && !board[sq - 3]
            && !isAttacked(board, sq - 1, enemy) && !isAttacked(board, sq - 2, enemy)) {
            add(sq, sq - 2, "castle")
          }
        }
      }
    } else {
      const dirs = lower === "r" ? ROOK_DIRS : lower === "b" ? BISHOP_DIRS : ROOK_DIRS.concat(BISHOP_DIRS)
      for (const [dr, df] of dirs) {
        let rr = r + dr, ff = f + df
        while (on(rr, ff)) {
          const t = rr * 8 + ff
          if (board[t]) {
            if (colorOf(board[t]) === enemy) add(sq, t)
            break
          }
          add(sq, t)
          rr += dr; ff += df
        }
      }
    }
  }
  return moves
}

export function makeMove(state, move) {
  const board = state.board.slice()
  const piece = board[move.from]
  const captured = board[move.to]
  const white = state.turn === "w"
  board[move.to] = move.promo ? (white ? move.promo.toUpperCase() : move.promo) : piece
  board[move.from] = ""
  if (move.flag === "ep") board[move.to + (white ? 8 : -8)] = ""
  if (move.flag === "castle") {
    if (move.to > move.from) { board[move.from + 1] = board[move.from + 3]; board[move.from + 3] = "" }
    else { board[move.from - 1] = board[move.from - 4]; board[move.from - 4] = "" }
  }
  let castling = state.castling
  const strip = (chars) => { for (const c of chars) castling = castling.replace(c, "") }
  if (piece === "K") strip("KQ")
  if (piece === "k") strip("kq")
  for (const sq of [move.from, move.to]) {
    if (sq === 63) strip("K")
    if (sq === 56) strip("Q")
    if (sq === 7) strip("k")
    if (sq === 0) strip("q")
  }
  const pawnMove = piece.toLowerCase() === "p"
  return {
    board,
    turn: white ? "b" : "w",
    castling,
    ep: move.flag === "double" ? (move.from + move.to) / 2 : -1,
    halfmove: pawnMove || captured || move.flag === "ep" ? 0 : state.halfmove + 1,
    fullmove: state.fullmove + (white ? 0 : 1)
  }
}

export function legalMoves(state) {
  const out = []
  for (const m of pseudoMoves(state)) {
    const next = makeMove(state, m)
    if (!inCheck(next, state.turn)) out.push(m)
  }
  return out
}

export function moveToUci(move) {
  return squareName(move.from) + squareName(move.to) + (move.promo || "")
}

export function isUci(text) {
  return typeof text === "string" && /^[a-h][1-8][a-h][1-8][qrbn]?$/.test(text)
}

export function findMove(state, uci) {
  if (!isUci(uci)) return null
  const moves = legalMoves(state)
  for (const m of moves) if (moveToUci(m) === uci) return m
  return null
}

// Replays a list of UCI moves from the start, stopping at the first one that
// is not legal. Returns the final state and the moves that applied, plus
// every position on the way (states[k] is the position after k moves), the
// moves in standard notation and a repetition key per position.
export function replay(list, limit) {
  let state = initialState()
  const applied = []
  const states = [state]
  const sans = []
  const keys = [positionKey(state)]
  const max = Math.min(Array.isArray(list) ? list.length : 0, limit || 1000)
  for (let i = 0; i < max; i++) {
    const m = findMove(state, list[i])
    if (!m) break
    sans.push(san(state, m))
    state = makeMove(state, m)
    applied.push(list[i])
    states.push(state)
    keys.push(positionKey(state))
  }
  return { state, moves: applied, states, sans, keys }
}

// Two positions repeat when the same side is to move with the same pieces,
// castling rights and en passant chance.
export function positionKey(state) {
  let ep = "-"
  if (state.ep >= 0 && legalMoves(state).some(m => m.flag === "ep")) ep = String(state.ep)
  return state.board.map(p => p || ".").join("") + state.turn + (state.castling || "-") + ep
}

// Standard algebraic notation for a legal move in a position.
export function san(state, move) {
  const piece = state.board[move.from]
  const lower = piece.toLowerCase()
  let text
  if (move.flag === "castle") {
    text = move.to > move.from ? "O-O" : "O-O-O"
  } else {
    const capture = !!state.board[move.to] || move.flag === "ep"
    if (lower === "p") {
      text = (capture ? FILES[move.from % 8] + "x" : "") + squareName(move.to)
        + (move.promo ? "=" + move.promo.toUpperCase() : "")
    } else {
      const rivals = legalMoves(state).filter(m => m.to === move.to && m.from !== move.from
        && state.board[m.from] === piece)
      let from = ""
      if (rivals.length) {
        const sameFile = rivals.some(m => m.from % 8 === move.from % 8)
        const sameRank = rivals.some(m => Math.floor(m.from / 8) === Math.floor(move.from / 8))
        from = !sameFile ? FILES[move.from % 8] : !sameRank ? squareName(move.from)[1] : squareName(move.from)
      }
      text = lower.toUpperCase() + from + (capture ? "x" : "") + squareName(move.to)
    }
  }
  const next = makeMove(state, move)
  if (inCheck(next)) text += legalMoves(next).length ? "+" : "#"
  return text
}

// The legal move a piece of standard notation names, or null.
export function parseSan(state, text) {
  if (typeof text !== "string" || text.length > 12) return null
  const clean = text.replace(/[+#!?]/g, "").replace(/0/g, "O")
  for (const m of legalMoves(state)) {
    if (san(state, m).replace(/[+#]/g, "") === clean) return m
  }
  return null
}

const PIECE_POINTS = { p: 1, n: 3, b: 3, r: 5, q: 9, k: 0 }

// Pieces each side has taken, and the material balance in pawns (positive
// when white is ahead).
export function material(state) {
  const start = { p: 8, n: 2, b: 2, r: 2, q: 1 }
  const have = { w: { p: 0, n: 0, b: 0, r: 0, q: 0 }, b: { p: 0, n: 0, b: 0, r: 0, q: 0 } }
  let balance = 0
  for (const p of state.board) {
    if (!p) continue
    const l = p.toLowerCase()
    const c = colorOf(p)
    if (l !== "k") have[c][l]++
    balance += (c === "w" ? 1 : -1) * PIECE_POINTS[l]
  }
  // takenBy.w lists black pieces white has captured, and the other way round.
  const takenBy = { w: [], b: [] }
  for (const l of ["q", "r", "b", "n", "p"]) {
    for (let i = have.b[l]; i < start[l]; i++) takenBy.w.push(l)
    for (let i = have.w[l]; i < start[l]; i++) takenBy.b.push(l.toUpperCase())
  }
  return { takenBy, balance }
}

function insufficientMaterial(board) {
  const minors = []
  for (let i = 0; i < 64; i++) {
    const p = board[i]
    if (!p || p === "K" || p === "k") continue
    const l = p.toLowerCase()
    if (l === "p" || l === "r" || l === "q") return false
    minors.push(i)
  }
  return minors.length <= 1
}

// "playing", "checkmate", "stalemate", "fifty", "material", "repetition".
// `keys` is the game's positionKey list, for threefold repetition.
export function outcome(state, keys) {
  if (legalMoves(state).length === 0) return inCheck(state) ? "checkmate" : "stalemate"
  if (state.halfmove >= 100) return "fifty"
  if (insufficientMaterial(state.board)) return "material"
  if (Array.isArray(keys) && keys.length) {
    const last = keys[keys.length - 1]
    let seen = 0
    for (const k of keys) if (k === last) seen++
    if (seen >= 3) return "repetition"
  }
  return "playing"
}

// --- Engine ----------------------------------------------------------------

const VALUE = { p: 100, n: 320, b: 330, r: 500, q: 900, k: 0 }

// Piece-square tables from white's point of view, index 0 = a8.
const PST = {
  p: [0, 0, 0, 0, 0, 0, 0, 0, 50, 50, 50, 50, 50, 50, 50, 50, 10, 10, 20, 30, 30, 20, 10, 10,
    5, 5, 10, 25, 25, 10, 5, 5, 0, 0, 0, 20, 20, 0, 0, 0, 5, -5, -10, 0, 0, -10, -5, 5,
    5, 10, 10, -20, -20, 10, 10, 5, 0, 0, 0, 0, 0, 0, 0, 0],
  n: [-50, -40, -30, -30, -30, -30, -40, -50, -40, -20, 0, 0, 0, 0, -20, -40, -30, 0, 10, 15, 15, 10, 0, -30,
    -30, 5, 15, 20, 20, 15, 5, -30, -30, 0, 15, 20, 20, 15, 0, -30, -30, 5, 10, 15, 15, 10, 5, -30,
    -40, -20, 0, 5, 5, 0, -20, -40, -50, -40, -30, -30, -30, -30, -40, -50],
  b: [-20, -10, -10, -10, -10, -10, -10, -20, -10, 0, 0, 0, 0, 0, 0, -10, -10, 0, 5, 10, 10, 5, 0, -10,
    -10, 5, 5, 10, 10, 5, 5, -10, -10, 0, 10, 10, 10, 10, 0, -10, -10, 10, 10, 10, 10, 10, 10, -10,
    -10, 5, 0, 0, 0, 0, 5, -10, -20, -10, -10, -10, -10, -10, -10, -20],
  r: [0, 0, 0, 0, 0, 0, 0, 0, 5, 10, 10, 10, 10, 10, 10, 5, -5, 0, 0, 0, 0, 0, 0, -5,
    -5, 0, 0, 0, 0, 0, 0, -5, -5, 0, 0, 0, 0, 0, 0, -5, -5, 0, 0, 0, 0, 0, 0, -5,
    -5, 0, 0, 0, 0, 0, 0, -5, 0, 0, 0, 5, 5, 0, 0, 0],
  q: [-20, -10, -10, -5, -5, -10, -10, -20, -10, 0, 0, 0, 0, 0, 0, -10, -10, 0, 5, 5, 5, 5, 0, -10,
    -5, 0, 5, 5, 5, 5, 0, -5, 0, 0, 5, 5, 5, 5, 0, -5, -10, 5, 5, 5, 5, 5, 0, -10,
    -10, 0, 5, 0, 0, 0, 0, -10, -20, -10, -10, -5, -5, -10, -10, -20],
  k: [-30, -40, -40, -50, -50, -40, -40, -30, -30, -40, -40, -50, -50, -40, -40, -30, -30, -40, -40, -50, -50, -40, -40, -30,
    -30, -40, -40, -50, -50, -40, -40, -30, -20, -30, -30, -40, -40, -30, -30, -20, -10, -20, -20, -20, -20, -20, -20, -10,
    20, 20, 0, 0, 0, 0, 20, 20, 20, 30, 10, 0, 0, 10, 30, 20]
}

// Score from the side to move's point of view.
function evaluate(state) {
  let score = 0
  const b = state.board
  for (let i = 0; i < 64; i++) {
    const p = b[i]
    if (!p) continue
    const l = p.toLowerCase()
    if (p === l) score -= VALUE[l] + PST[l][(7 - Math.floor(i / 8)) * 8 + (i % 8)]
    else score += VALUE[l] + PST[l][i]
  }
  return state.turn === "w" ? score : -score
}

function orderScore(state, m) {
  const victim = state.board[m.to]
  let s = 0
  if (victim) s += 10 * VALUE[victim.toLowerCase()] - VALUE[state.board[m.from].toLowerCase()]
  if (m.promo) s += VALUE[m.promo]
  return s
}

function ordered(state, moves) {
  return moves.map(m => ({ m, s: orderScore(state, m) }))
    .sort((a, b) => b.s - a.s).map(x => x.m)
}

const MATE = 100000

// Rating ladder: 200 to 2500 in steps of 100.
export const MIN_ELO = 200
export const MAX_ELO = 2500
export const ELO_STEP = 100
// From this rating up, Stockfish (when installed) plays instead, limited
// with UCI_Elo. Its floor is 1320, so it takes over at 1400.
export const STOCKFISH_FROM = 1400
// The built-in engine's honest ceiling.
export const BUILTIN_CEILING = 1500

export function clampElo(value) {
  const n = Math.round(Number(value) / ELO_STEP) * ELO_STEP
  if (!(n >= MIN_ELO)) return MIN_ELO
  return Math.min(MAX_ELO, n)
}

// How the built-in engine plays at a rating: search depth, how often it
// throws away the search for a random move, how much noise (centipawns) it
// adds to every root score, and its thinking time budget.
export function builtinProfile(elo) {
  const e = Math.min(clampElo(elo), BUILTIN_CEILING)
  const t = (e - MIN_ELO) / (BUILTIN_CEILING - MIN_ELO) // 0..1
  return {
    depth: e < 500 ? 1 : e < 900 ? 2 : e < 1300 ? 3 : 4,
    quiet: e < 700 ? 0 : e < 1100 ? 2 : 4,
    blunder: Math.max(0, 0.45 * (1 - t / 0.8)),
    noise: Math.round(Math.max(0, 350 * Math.pow(1 - t, 2))),
    timeMs: e < 900 ? 600 : 2500
  }
}

// How Stockfish plays at a rating. From STOCKFISH_FROM up its own limiter,
// UCI_Elo, holds it to the rating (calibrated by Stockfish against rated
// play; its floor is 1320). Below that nothing calibrated exists, so it is
// weakened the way club bots are: a low Skill Level, a shallow search, and
// a chance of a deliberate random move.
export function stockfishProfile(elo) {
  const e = clampElo(elo)
  if (e >= STOCKFISH_FROM) return { limit: true, elo: e, skill: 20, depth: 0, movetimeMs: 1000, blunder: 0 }
  return {
    limit: false,
    elo: e,
    skill: Math.max(0, Math.min(6, Math.round((e - MIN_ELO) / 200))),
    depth: e < 500 ? 1 : e < 900 ? 2 : e < 1200 ? 4 : 6,
    movetimeMs: 0,
    blunder: Math.max(0, Math.round(35 * (1 - (e - MIN_ELO) / 1000)) / 100)
  }
}

// The UCI commands that set Stockfish up for a rating and ask for a move.
// `maxMs`, when given, caps its thinking time (a clock is running).
export function stockfishCommands(moves, elo, maxMs) {
  const p = stockfishProfile(elo)
  const list = Array.isArray(moves) ? moves.filter(isUci) : []
  const lines = ["uci"]
  if (p.limit) {
    lines.push("setoption name UCI_LimitStrength value true", "setoption name UCI_Elo value " + p.elo)
  } else {
    lines.push("setoption name UCI_LimitStrength value false", "setoption name Skill Level value " + p.skill)
  }
  lines.push("ucinewgame", "position startpos" + (list.length ? " moves " + list.join(" ") : ""))
  const cap = maxMs > 0 ? Math.max(50, Math.round(maxMs)) : 0
  if (p.limit) lines.push("go movetime " + (cap ? Math.min(p.movetimeMs, cap) : p.movetimeMs))
  else lines.push("go depth " + p.depth + (cap ? " movetime " + cap : ""))
  return lines.join("\n") + "\n"
}

// A random legal move, for the deliberate blunders of low ratings.
export function randomMove(state, random) {
  const moves = legalMoves(state)
  if (!moves.length) return ""
  return moveToUci(moves[Math.floor((random || Math.random)() * moves.length)])
}

class Timeout {}

function quiesce(ctx, state, alpha, beta, depth) {
  if (++ctx.nodes % 512 === 0 && Date.now() > ctx.deadline) throw new Timeout()
  const stand = evaluate(state)
  if (stand >= beta || depth <= 0) return stand
  if (stand > alpha) alpha = stand
  const captures = legalMoves(state).filter(m => state.board[m.to] || m.flag === "ep" || m.promo === "q")
  for (const m of ordered(state, captures)) {
    const score = -quiesce(ctx, makeMove(state, m), -beta, -alpha, depth - 1)
    if (score >= beta) return score
    if (score > alpha) alpha = score
  }
  return alpha
}

function negamax(ctx, state, depth, alpha, beta, ply) {
  if (++ctx.nodes % 512 === 0 && Date.now() > ctx.deadline) throw new Timeout()
  const moves = legalMoves(state)
  if (moves.length === 0) return inCheck(state) ? -MATE + ply : 0
  if (state.halfmove >= 100) return 0
  if (depth <= 0) return ctx.quiet > 0 ? quiesce(ctx, state, alpha, beta, ctx.quiet) : evaluate(state)
  let best = -Infinity
  for (const m of ordered(state, moves)) {
    const score = -negamax(ctx, makeMove(state, m), depth - 1, -beta, -alpha, ply + 1)
    if (score > best) best = score
    if (score > alpha) alpha = score
    if (alpha >= beta) break
  }
  return best
}

// Scores every root move to `depth`, exactly (no pruning across root moves)
// so the noise below picks among honestly scored moves.
function scoreRoot(ctx, state, moves, depth) {
  const out = []
  for (const m of moves) {
    out.push({ m, s: -negamax(ctx, makeMove(state, m), depth - 1, -Infinity, Infinity, 1) })
  }
  return out
}

// Full-strength search with no noise: the best move found and its score in
// centipawns for the side to move (mates count as +-MATE).
export function analyse(state, timeMs, maxDepth) {
  const moves = legalMoves(state)
  if (!moves.length) return { move: "", score: inCheck(state) ? -MATE : 0 }
  const ctx = { nodes: 0, deadline: Date.now() + (timeMs || 800), quiet: 4 }
  let scored = moves.map(m => ({ m, s: 0 }))
  let rootOrder = ordered(state, moves)
  for (let d = 1; d <= (maxDepth || 4); d++) {
    try {
      scored = scoreRoot(ctx, state, rootOrder, d)
      rootOrder = scored.slice().sort((a, b) => b.s - a.s).map(x => x.m)
    } catch (e) {
      if (e instanceof Timeout) break
      throw e
    }
  }
  let best = scored[0]
  for (const x of scored) if (x.s > best.s) best = x
  return { move: moveToUci(best.m), score: best.s }
}

export { MATE }

// Picks a move for the side to move at a rating. Returns a UCI string or "".
// `random` is injectable for tests.
// Every legal move's score for the side to move, from a search to `depth`
// within `timeMs` (the deepest finished pass): { uci: centipawns }.
export function scoreMoves(state, depth, timeMs) {
  const moves = legalMoves(state)
  const ctx = { nodes: 0, deadline: Date.now() + timeMs, quiet: 4 }
  let scored = moves.map(m => ({ m, s: 0 }))
  let rootOrder = ordered(state, moves)
  for (let d = 1; d <= depth; d++) {
    try {
      scored = scoreRoot(ctx, state, rootOrder, d)
      rootOrder = scored.slice().sort((a, b) => b.s - a.s).map(x => x.m)
    } catch (e) {
      if (e instanceof Timeout) break
      throw e
    }
  }
  const out = {}
  for (const x of scored) out[moveToUci(x.m)] = Math.abs(x.s) > MATE / 2 ? Math.sign(x.s) * 30000 : x.s
  return out
}

export function bestMove(state, elo, random, maxMs) {
  const rand = random || Math.random
  const moves = legalMoves(state)
  if (moves.length === 0) return ""
  const p = builtinProfile(elo)
  if (rand() < p.blunder) return moveToUci(moves[Math.floor(rand() * moves.length)])

  const timeMs = maxMs > 0 ? Math.min(p.timeMs, maxMs) : p.timeMs
  const ctx = { nodes: 0, deadline: Date.now() + timeMs, quiet: p.quiet }
  let scored = moves.map(m => ({ m, s: 0 }))
  let rootOrder = ordered(state, moves)
  // Iterative deepening: keep the deepest search that finished in time.
  for (let d = 1; d <= p.depth; d++) {
    try {
      scored = scoreRoot(ctx, state, rootOrder, d)
      rootOrder = scored.slice().sort((a, b) => b.s - a.s).map(x => x.m)
    } catch (e) {
      if (e instanceof Timeout) break
      throw e
    }
  }
  let best = null, bestScore = -Infinity
  for (const x of scored) {
    // Mates are never blurred by noise.
    const s = Math.abs(x.s) > MATE / 2 ? x.s : x.s + Math.floor(rand() * (p.noise + 1))
    if (s > bestScore) { bestScore = s; best = x.m }
  }
  return moveToUci(best)
}
