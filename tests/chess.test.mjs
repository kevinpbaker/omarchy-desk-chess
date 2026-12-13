// Run: node tests/chess.test.mjs
import assert from "node:assert/strict"
import * as C from "../Chess.mjs"
import * as I from "../Interaction.mjs"
import * as Hu from "../Human.mjs"
import * as L from "../Learning.mjs"
import { openingName } from "../Openings.mjs"
import * as H from "../History.mjs"
import * as K from "../Clock.mjs"


function perft(s, d) {
  if (d === 0) return 1
  let n = 0
  for (const m of C.legalMoves(s)) n += perft(C.makeMove(s, m), d - 1)
  return n
}

assert.equal(perft(C.initialState(), 3), 8902, "perft 3 from the start")

const mate = C.replay(["e2e4", "e7e5", "f1c4", "b8c6", "d1h5", "g8f6", "h5f7"])
assert.equal(mate.moves.length, 7)
assert.equal(C.outcome(mate.state), "checkmate")

// Untrusted saved games: replay stops at the first bad entry.
assert.deepEqual(C.replay(["e2e4", "zz", "e7e5"]).moves, ["e2e4"])
assert.deepEqual(C.replay(["e2e5"]).moves, [])
assert.deepEqual(C.replay("e2e4").moves, [])

const ep = C.replay(["e2e4", "a7a6", "e4e5", "d7d5"]).state
assert.ok(C.findMove(ep, "e5d6"), "en passant")

const k = C.replay(["e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "g8f6"]).state
const castled = C.makeMove(k, C.findMove(k, "e1g1"))
assert.equal(castled.board[C.squareIndex("f1")], "R")
assert.equal(castled.board[C.squareIndex("g1")], "K")

const promo = C.replay(["a2a4", "b7b5", "a4b5", "a7a6", "b5a6", "c8b7", "a6b7", "b8c6"]).state
assert.ok(C.findMove(promo, "b7a8q") && C.findMove(promo, "b7a8n"), "promotion choices")

assert.equal(C.clampElo(150), 200)
assert.equal(C.clampElo(2549), 2500)
assert.equal(C.clampElo("x"), 200)
assert.equal(C.clampElo(1449), 1400)

// Every rating from 1000 up finds a mate in one (fool's mate for black).
const m1 = C.replay(["f2f3", "e7e5", "g2g4"]).state
for (let e = 1000; e <= 2500; e += 100) assert.equal(C.bestMove(m1, e, () => 0.99), "d8h4", "mate at " + e)

// Thinking stays bounded.
const mid = C.replay(["e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "g8f6"]).state
const t = Date.now()
const mv = C.bestMove(mid, 1500)
assert.ok(C.findMove(mid, mv))
assert.ok(Date.now() - t < 4000, "1500 thinks under 4s, took " + (Date.now() - t))

// Stockfish setup per rating.
assert.equal(C.stockfishProfile(1400).limit, true)
assert.equal(C.stockfishProfile(2500).elo, 2500)
assert.equal(C.stockfishProfile(200).skill, 0)
assert.equal(C.stockfishProfile(200).depth, 1)
assert.ok(C.stockfishProfile(200).blunder > 0.3)
assert.equal(C.stockfishProfile(1300).blunder, 0)
const cmd = C.stockfishCommands(["e2e4", "e7e5; quit", "g1f3"], 1800)
assert.ok(cmd.includes("UCI_Elo value 1800") && cmd.includes("go movetime 1000"))
assert.ok(!cmd.includes("quit"), "only UCI moves reach stockfish")
assert.ok(C.stockfishCommands([], 600).includes("go depth 2"))
assert.ok(C.findMove(C.initialState(), C.randomMove(C.initialState())))

// Notation.
const g = C.replay(["e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "g8f6", "e1g1", "f6e4", "d2d4"])
assert.deepEqual(g.sans, ["e4", "e5", "Nf3", "Nc6", "Bb5", "Nf6", "O-O", "Nxe4", "d4"])
assert.equal(g.states.length, 10)
assert.equal(C.replay(["e2e4", "e7e5", "f1c4", "b8c6", "d1h5", "g8f6", "h5f7"]).sans[6], "Qxf7#")
// Disambiguation: both knights can reach d2.
const kn = C.replay(["b1c3", "a7a6", "g1f3", "a6a5", "c3e4", "a5a4", "d2d3", "b7b6"]).state
assert.equal(C.san(kn, C.findMove(kn, "e4d2")), "Ned2")
assert.equal(C.san(kn, C.findMove(kn, "f3d2")), "Nfd2")
assert.equal(C.moveToUci(C.parseSan(kn, "Nfd2")), "f3d2")
assert.equal(C.parseSan(kn, "Qxh7"), null)

// Threefold repetition.
const rep = C.replay(["g1f3", "g8f6", "f3g1", "f6g8", "g1f3", "g8f6", "f3g1", "f6g8"])
assert.equal(C.outcome(rep.state, rep.keys), "repetition")
assert.equal(C.outcome(rep.state, rep.keys.slice(0, -4)), "playing")
assert.equal(C.outcome(C.replay(["g1f3", "g8f6", "f3g1", "f6g8"]).state, C.replay(["g1f3", "g8f6", "f3g1", "f6g8"]).keys), "playing")

// Material.
const mat = C.material(C.replay(["e2e4", "d7d5", "e4d5", "d8d5"]).state)
assert.deepEqual(mat.takenBy.w, ["p"])
assert.deepEqual(mat.takenBy.b, ["P"])
assert.equal(mat.balance, 0)

// Openings.
assert.equal(openingName(["e2e4", "c7c5"]), "Sicilian Defence")
assert.equal(openingName(["e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "a7a6", "b5a4"]), "Ruy Lopez: Morphy Defence")
assert.equal(openingName(["h2h3"]), "")

// Clicking, dragging and premoves.
const start = C.initialState()
const ctx = (over) => Object.assign({ board: start.board, playerColor: "w", legal: C.legalMoves(start),
  selected: -1, playersTurn: true, botThinking: false }, over)
const sq = C.squareIndex
assert.equal(I.click(ctx({}), sq("e2")).selected, sq("e2"))
assert.equal(I.click(ctx({ selected: sq("e2") }), sq("e4")).move, "e2e4")
assert.equal(I.click(ctx({ selected: sq("e2") }), sq("e2")).selected, -1, "click again deselects")
assert.equal(I.click(ctx({ selected: sq("e2") }), sq("d2")).selected, sq("d2"), "switch piece")
assert.equal(I.click(ctx({}), sq("e7")).selected, -1, "cannot pick the bot's piece")
assert.equal(I.drop(ctx({}), sq("g1"), sq("f3")).move, "g1f3")
assert.equal(I.drop(ctx({}), sq("g1"), sq("g3")).selected, sq("g1"), "illegal drop snaps back")
assert.equal(I.drop(ctx({}), sq("g1"), -1).selected, sq("g1"), "drop off the board")
assert.ok(I.canDrag(ctx({}), sq("b1")) && !I.canDrag(ctx({}), sq("b8")))
const thinking = ctx({ playersTurn: false, botThinking: true })
assert.deepEqual(I.drop(thinking, sq("e2"), sq("e4")).premove, { from: sq("e2"), to: sq("e4") })
assert.deepEqual(I.click(Object.assign({}, thinking, { selected: sq("d2") }), sq("d4")).premove, { from: sq("d2"), to: sq("d4") })
assert.equal(I.click(ctx({ playersTurn: false }), sq("e2")).selected, -1, "nothing while game over")
const promoState = C.replay(["a2a4", "b7b5", "a4b5", "a7a6", "b5a6", "c8b7", "a6b7", "b8c6"]).state
const pctx = ctx({ board: promoState.board, legal: C.legalMoves(promoState), selected: sq("b7") })
assert.deepEqual(I.click(pctx, sq("a8")).promotion, { from: sq("b7"), to: sq("a8") })
assert.equal(I.premoveFor(C.legalMoves(promoState), { from: sq("b7"), to: sq("a8") }), "b7a8q")
assert.equal(I.premoveFor(C.legalMoves(start), { from: sq("e2"), to: sq("e5") }), "")

// A queue of premoves: each one starts from where the last left the pieces.
const queued = I.premoveBoard(start.board, [{ from: sq("e2"), to: sq("e4") }, { from: sq("e4"), to: sq("e5") }])
assert.equal(queued[sq("e5")], "P", "second premove moves the same pawn on")
assert.equal(queued[sq("e2")], "", "the pawn left e2")
assert.equal(start.board[sq("e2")], "P", "the real board is untouched")
const chained = Object.assign({}, thinking, { board: queued, selected: sq("e5") })
assert.deepEqual(I.click(chained, sq("e6")).premove, { from: sq("e5"), to: sq("e6") })
assert.equal(I.click(Object.assign({}, thinking, { board: queued }), sq("e5")).selected, sq("e5"), "pick up a premoved piece")
assert.ok(I.click(thinking, sq("e5")).clear, "a click on an empty square drops the queue")
assert.ok(!I.click(Object.assign({}, thinking, { selected: sq("e2") }), sq("e2")).clear, "deselecting keeps the queue")
const castledQueue = I.premoveBoard(C.replay(["e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "g8f6"]).state.board, [{ from: sq("e1"), to: sq("g1") }])
assert.equal(castledQueue[sq("g1")], "K"); assert.equal(castledQueue[sq("f1")], "R"); assert.equal(castledQueue[sq("h1")], "")

// Trying moves.
let ex = I.exploreStart(["e2e4"])
ex = I.exploreAdd(ex, "e7e5"); ex = I.exploreAdd(ex, "g1f3")
assert.deepEqual(I.exploreMoves(ex), ["e2e4", "e7e5", "g1f3"])
ex = I.exploreStep(ex, -1)
assert.deepEqual(I.exploreMoves(ex), ["e2e4", "e7e5"], "step back")
assert.equal(I.exploreStep(I.exploreStep(ex, -5), 9).at, 2, "steps stay in the line")
assert.equal(I.exploreAdd(ex, "g1f3").line.length, 2, "the same move steps forward")
ex = I.exploreAdd(ex, "f1c4")
assert.deepEqual(ex.line, ["e7e5", "f1c4"], "a different move replaces the rest")

// Review and rating.
const marks = L.review(["e2e4", "e7e5", "d1h5", "b8c6"], [20, 30, 25, -400, -380], ["e2e4", "e7e5", "g1f3", "", ""], "w")
assert.equal(marks.length, 1)
assert.equal(marks[0].kind, "blunder")
assert.equal(marks[0].best, "g1f3")
assert.equal(L.review(["e2e4"], [20, 25], ["e2e4"], "w").length, 0)
// Still winning by a lot: not a blunder.
assert.ok(L.review(["e2e4", "e7e5", "d1h5"], [0, 0, 755, 445], ["e2e4", "e7e5", "g1f3"], "w")
  .every(m => m.kind === "inaccuracy"))
// Black's view: an equal game thrown away.
assert.equal(L.review(["e2e4", "e7e5"], [20, 30, 600], ["e2e4", "d7d5"], "b")[0].kind, "blunder")
assert.equal(L.summary(marks).blunder, 1)
assert.ok(L.updateRating(800, 0, 800, 1) > 800)
assert.ok(L.updateRating(800, 0, 800, 0) < 800)
assert.equal(L.updateRating(800, 50, 800, 0.5), 800)
assert.equal(L.suggestedBot(1234), 1200)

// Evaluation bar, accuracy, display.
assert.equal(Math.round(L.winPercent(0)), 50)
assert.ok(L.winPercent(300) > 70 && L.winPercent(-300) < 30)
assert.ok(L.winPercent(100000) <= 100)
assert.equal(L.accuracy([20, 20, 20, 20, 20], "w"), 100)
// White blunders on its second move (ply 2: +0.2 to -6).
assert.ok(L.accuracy([20, 20, 20, -600, -600], "w") < 70, "a blunder costs accuracy")
assert.equal(L.accuracy([20, 20, 20, -600, -600], "b"), 100)
assert.equal(L.accuracy([], "w"), 0)
assert.equal(L.formatEval(140), "+1.4")
assert.equal(L.formatEval(-30), "-0.3")
assert.equal(L.formatEval(0), "0.0")
assert.equal(L.formatEval(99997, 3), "M3")
assert.equal(L.formatEval(-99998), "-M")

// Full-strength analysis finds the mate in one.
assert.equal(C.analyse(C.replay(["f2f3", "e7e5", "g2g4"]).state, 1000).move, "d8h4")

// Daily puzzle parsing: a real-shaped payload, and hostile ones.
const daily = { game: { pgn: "e4 e5 Bc4 Nc6 Qh5 Nf6" }, puzzle: { id: "abc12", rating: 1500, initialPly: 5, solution: ["h5f7"] } }
const pz = L.parseDailyPuzzle(daily)
assert.equal(pz.start.length, 6)
assert.equal(pz.color, "w")
assert.equal(L.parseDailyPuzzle({ game: { pgn: "<img src=x>" }, puzzle: daily.puzzle }), null)
assert.equal(L.parseDailyPuzzle({ game: daily.game, puzzle: Object.assign({}, daily.puzzle, { solution: ["h5f7; rm"] }) }), null)
assert.equal(L.parseDailyPuzzle({ game: daily.game, puzzle: Object.assign({}, daily.puzzle, { id: "../x" }) }), null)
assert.equal(L.parseDailyPuzzle(null), null)

// History.
const mateMoves = ["e2e4", "e7e5", "f1c4", "b8c6", "d1h5", "g8f6", "h5f7"]
const entry = H.makeEntry({ id: "abc-1", date: "2026-12-13T10:00:00.000Z", moves: mateMoves, playerColor: "w",
  elo: 800, result: "checkmate", finalTurn: "b", rated: true, ratingChange: 24 })
assert.equal(entry.outcome, "win")
assert.equal(H.outcomeFor("checkmate", "w", "w"), "loss")
assert.equal(H.outcomeFor("resigned", "w", "b"), "loss")
assert.equal(H.outcomeFor("repetition", "w", "w"), "draw")
let list = H.addEntry([], entry)
list = H.addEntry(list, Object.assign({}, entry, { id: "abc-2" }))
assert.equal(list[0].id, "abc-2", "newest first")
assert.equal(H.removeEntry(list, "abc-2").length, 1)
let big = []
for (let i = 0; i < H.MAX_GAMES + 5; i++) big = H.addEntry(big, Object.assign({}, entry, { id: "g-" + i }))
assert.equal(big.length, H.MAX_GAMES)
// Round trip, with a review attached.
const rv = { marks: [{ ply: 2, kind: "mistake", best: "g1f3", side: "you", loss: 0.12 }],
  evals: [0, 0, 0, 0, 0, 0, 0, 100000], best: ["e2e4", "e7e5", "g1f3", "b8c6", "d1h5", "g8f6", "h5f7", ""],
  accuracy: { you: 88.5, bot: 60 }, source: "stockfish" }
list = H.withReview(list, "abc-1", rv)
const back = H.parseHistory(H.serialize(list))
assert.equal(back.length, 2)
assert.equal(back[1].review.marks[0].best, "g1f3")
assert.equal(back[1].review.counts.mistake, 1)
// Hostile file contents.
assert.deepEqual(H.parseHistory("not json"), [])
assert.deepEqual(H.parseHistory(JSON.stringify({ games: [{ id: "../x", date: entry.date, moves: [], playerColor: "w", result: "checkmate", outcome: "win" }] })), [])
assert.deepEqual(H.parseHistory(JSON.stringify({ games: [Object.assign({}, entry, { moves: ["e2e4; rm -rf"] })] })), [])
assert.equal(H.parseHistory(JSON.stringify({ games: [Object.assign({}, entry, { elo: 99999, ratingChange: 1e9 })] }))[0].elo, 2500)
assert.equal(H.parseHistory(JSON.stringify({ games: [Object.assign({}, entry, { review: { evals: [1], best: [] } })] }))[0].review, null)
// PGN.
const text = H.pgn(entry)
assert.ok(text.includes('[White "You"]') && text.includes('[Black "Bot 800"]') && text.includes('[Result "1-0"]'))
assert.ok(text.includes("1. e4 e5 2. Bc4 Nc6 3. Qh5 Nf6 4. Qxf7# 1-0"))
assert.ok(!H.pgn(entry, { you: 'Me"]\n[X' }).includes('Me"]'), "header values are cleaned")

// Clocks.
assert.equal(K.create("none"), null)
assert.equal(K.create("7+7"), null)
let ck = K.create("3+2")
assert.equal(ck.w, 180000)
assert.equal(K.remaining(ck, "w", 5000), 180000, "nothing runs before the first move")
ck = K.moved(ck, "w", 1000)                       // white's first move is free
assert.equal(ck.w, 180000)
ck = K.resume(ck, 1000)
assert.equal(K.remaining(ck, "b", 4000), 177000)
ck = K.moved(ck, "b", 4000)                       // black used 3 s, gets 2 s back
assert.equal(ck.b, 179000)
assert.equal(K.remaining(ck, "w", 14000), 170000)
ck = K.pause(ck, 14000)
assert.equal(K.remaining(ck, "w", 999999), 170000, "a paused clock stands still")
ck = K.resume(ck, 20000)
assert.equal(K.remaining(ck, "w", 21000), 169000)
assert.equal(K.flagged(ck, 21000), "")
assert.equal(K.flagged(ck, 20000 + 170000), "w")
ck = K.setTurn(ck, "b", 30000)
assert.equal(ck.turn, "b")
assert.equal(ck.w, 160000)
assert.equal(K.format(299000), "4:59")
assert.equal(K.format(42000), "0:42")
assert.equal(K.format(9449), "9.4")
assert.equal(K.format(-5), "0.0")
assert.ok(K.botBudget(180000, 2000) >= 100 && K.botBudget(180000, 2000) < 10000)
assert.equal(K.botBudget(0, 0), 100)
const restored = K.clean({ control: "5+0", w: 1e12, b: "x", turn: "b", paused: false })
assert.equal(restored.w, 300000 + 3600000)
assert.equal(restored.b, 300000)
assert.equal(restored.paused, true)
assert.equal(K.clean({ control: "1+99" }), null)
// Flag results: the side that ran out loses unless the other cannot mate.
const bare = Array(64).fill("")
bare[60] = "K"; bare[4] = "k"
assert.equal(K.timeoutResult(bare, "w"), "timeoutDraw")
const lone = bare.slice(); lone[10] = "n"
assert.equal(K.timeoutResult(lone, "w"), "timeoutDraw", "a lone knight cannot mate")
const kr = bare.slice(); kr[10] = "r"
assert.equal(K.timeoutResult(kr, "w"), "timeout")
assert.equal(H.outcomeFor("timeout", "w", "w"), "loss")
assert.equal(H.outcomeFor("timeout", "w", "b"), "win")
assert.equal(H.outcomeFor("timeoutDraw", "w", "b"), "draw")
// Engines respect a time cap.
assert.ok(C.stockfishCommands(["e2e4"], 2000, 300).includes("go movetime 300"))
assert.ok(C.stockfishCommands([], 600, 300).includes("go depth 2 movetime 300"))
assert.ok(C.stockfishCommands([], 2000).includes("go movetime 1000"))
{
  const t0 = Date.now()
  C.bestMove(C.initialState(), 1500, () => 0.99, 150)
  assert.ok(Date.now() - t0 < 1000, "the built-in engine stops early under a clock")
}

// Arrows and circles.
let ann = I.annotate([], 52, 36)
assert.deepEqual(ann, [{ from: 52, to: 36 }])
ann = I.annotate(ann, 12, 12)
assert.equal(ann.length, 2)
assert.deepEqual(I.annotate(ann, 52, 36), [{ from: 12, to: 12 }], "drawing it again removes it")
assert.deepEqual(I.annotate(ann, -1, 4), ann)
assert.deepEqual(I.arrowPath(52, 36), [[4, 6], [4, 4]])
assert.deepEqual(I.arrowPath(62, 45), [[6, 7], [6, 5], [5, 5]], "knight arrows bend, long leg first")
assert.deepEqual(I.arrowPath(62, 52), [[6, 7], [4, 7], [4, 6]])


// Human-like low bots.
{
  // Stockfish lines are read into scores for the side to move.
  const acc = Hu.newInfo()
  Hu.readInfo("info depth 5 seldepth 7 multipv 1 score cp 35 nodes 900 pv e2e4 e7e5", acc)
  Hu.readInfo("info depth 6 seldepth 8 multipv 1 score cp 28 nodes 1900 pv e2e4 e7e5", acc)
  Hu.readInfo("info depth 6 seldepth 8 multipv 2 score mate -3 nodes 1900 pv f2f3 e7e5", acc)
  Hu.readInfo("info string NNUE evaluation", acc)
  assert.equal(acc.scores.e2e4, 28, "the deepest score is kept")
  assert.ok(acc.scores.f2f3 < -29000, "being mated scores very low")

  // Reproducible random numbers.
  const seeded = seed => () => (seed = (seed * 16807) % 2147483647) / 2147483647
  const start = C.initialState()
  const flat = {}
  for (const m of C.legalMoves(start)) flat[C.moveToUci(m)] = 0
  // From the start, with every move scored equal, natural moves dominate.
  const counts = {}
  const rnd = seeded(7)
  for (let i = 0; i < 2000; i++) { const u = Hu.choose(start, flat, 400, rnd); counts[u] = (counts[u] || 0) + 1 }
  const edge = (counts.a2a3 || 0) + (counts.a2a4 || 0) + (counts.h2h3 || 0) + (counts.h2h4 || 0)
  const centre = (counts.e2e4 || 0) + (counts.d2d4 || 0) + (counts.e2e3 || 0) + (counts.d2d3 || 0)
  assert.ok(centre > edge * 4, "centre pawns far more often than edge pawns " + centre + "/" + edge)

  // A hanging queen: stronger bots take it almost always, weak ones often.
  const hang = C.replay(["e2e4", "d7d5", "d1h5", "c8g4", "h5d5"]).state // black to move; Qxd5 available
  const takes = elo => {
    const r = seeded(11 + elo)
    const sc = {}
    for (const m of C.legalMoves(hang)) sc[C.moveToUci(m)] = C.moveToUci(m) === "d8d5" ? 800 : -100
    let n = 0
    for (let i = 0; i < 500; i++) if (Hu.choose(hang, sc, elo, r) === "d8d5") n++
    return n / 500
  }
  assert.ok(takes(1100) > 0.85, "a 1100 takes a free queen " + takes(1100))
  assert.ok(takes(200) > 0.4 && takes(200) < takes(1100), "a 200 often does, less reliably " + takes(200))
  assert.ok(Hu.profile(200).temp > Hu.profile(1100).temp && Hu.profile(200).blind > Hu.profile(1100).blind)
  assert.equal(Hu.choose(C.replay(["f2f3", "e7e5", "g2g4", "d8h4"]).state, {}, 500), "", "no move when mated")
}

console.log("ok")
