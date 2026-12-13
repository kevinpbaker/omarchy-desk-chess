// Live tests: drive the board in the running Omarchy shell through its IPC
// test hooks (see the end of Service.qml) and check what it reports.
//
//   node tests/live.test.mjs [--no-restart] [--shots DIR] [--only NAME]
//
// It takes over your board while it runs: your saved game, settings, game
// history and clipboard are backed up first and put back afterwards, then
// the shell restarts so it reads them again. Needs omarchy-shell, wl-paste
// and wl-copy; --shots also needs grim and hyprctl.

import { execFileSync, spawnSync } from "node:child_process"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"
import * as C from "../Chess.mjs"

const args = process.argv.slice(2)
const restart = !args.includes("--no-restart")
const shotsDir = args.includes("--shots") ? args[args.indexOf("--shots") + 1] : ""
const only = args.includes("--only") ? args[args.indexOf("--only") + 1] : ""

const home = os.homedir()
const stateFile = path.join(process.env.XDG_STATE_HOME || path.join(home, ".local/state"), "omarchy/io.github.kevinpbaker.chess.json")
const historyDir = path.join(process.env.XDG_DATA_HOME || path.join(home, ".local/share"), "io.github.kevinpbaker.chess")
const historyFile = path.join(historyDir, "history.json")

const sleep = ms => new Promise(r => setTimeout(r, ms))
// The shell can be briefly too busy to answer (it reports "not responding");
// a call is tried again a few times before it counts as a failure.
function ipc(...a) {
  for (let attempt = 0; ; attempt++) {
    try {
      return execFileSync("omarchy-shell", ["io.github.kevinpbaker.chess", ...a.map(String)], { encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] }).trim()
    } catch (e) {
      if (attempt >= 4 || !/not responding/.test(String(e.stderr || e.message))) throw e
      execFileSync("sleep", ["0.5"])
    }
  }
}
const snap = () => JSON.parse(ipc("snapshot"))

async function until(pred, ms, what) {
  const end = Date.now() + ms
  let last
  while (Date.now() < end) {
    try { last = snap(); if (pred(last)) return last } catch (e) { last = String(e) }
    await sleep(150)
  }
  throw new Error("timed out waiting for " + what + "\nlast snapshot: " + JSON.stringify(last))
}

function check(cond, what, s) {
  if (!cond) throw new Error(what + (s ? "\nsnapshot: " + JSON.stringify(s) : ""))
}

function shot(name) {
  if (!shotsDir) return
  fs.mkdirSync(shotsDir, { recursive: true })
  const mons = JSON.parse(execFileSync("hyprctl", ["monitors", "-j"], { encoding: "utf8" }))
  const m = mons.find(x => x.focused) || mons[0]
  spawnSync("grim", ["-o", m.name, path.join(shotsDir, name + ".png")])
}

// --- Back up, and always restore ---------------------------------------------
const backup = {
  state: fs.existsSync(stateFile) ? fs.readFileSync(stateFile) : null,
  history: fs.existsSync(historyFile) ? fs.readFileSync(historyFile) : null,
  historyDir: fs.existsSync(historyDir),
  clipboard: spawnSync("wl-paste", ["--no-newline"], { encoding: "utf8" }).stdout || ""
}
let restored = false
function restore() {
  if (restored) return
  restored = true
  putBack()
  spawnSync("omarchy", ["restart", "shell"], { stdio: "ignore" })
  // The old shell may have saved once more before it stopped; check, and
  // if so put the files back and restart again.
  const same = (f, data) => data ? fs.existsSync(f) && fs.readFileSync(f).equals(data) : !fs.existsSync(f)
  if (!same(stateFile, backup.state) || !same(historyFile, backup.history)) {
    putBack()
    spawnSync("omarchy", ["restart", "shell"], { stdio: "ignore" })
  }
}
function putBack() {
  if (backup.state) fs.writeFileSync(stateFile, backup.state); else fs.rmSync(stateFile, { force: true })
  if (backup.history) fs.writeFileSync(historyFile, backup.history)
  else {
    fs.rmSync(historyFile, { force: true })
    if (!backup.historyDir) fs.rmSync(historyDir, { recursive: true, force: true })
  }
  // wl-copy leaves a process behind to serve the clipboard; it must not
  // hold our pipes, or spawnSync waits for it forever.
  if (backup.clipboard) spawnSync("wl-copy", [], { input: backup.clipboard, stdio: ["pipe", "ignore", "ignore"] })
}
process.on("exit", restore)
process.on("SIGINT", () => process.exit(130))
process.on("SIGTERM", () => process.exit(143))

// --- Tests ---------------------------------------------------------------------
const MATE = "e2e4 a7a6 a2a3 a6a5 f1c4 a5a4 d1h5 b7b6 h5f7" // five white moves, Qxf7#

const tests = [
  ["bot replies to a move", async () => {
    ipc("timeControl", "none")
    ipc("setElo", 1200)
    ipc("newGameAs", "w")
    check(ipc("move", "e2e4") === "played", "e2e4 was not played")
    const s = await until(s => s.moves.length === 2 && s.playersTurn, 20000, "the bot's reply")
    check(s.sans[0] === "e4", "SAN of the first move", s)
  }],
  ["queued premoves play one per bot reply", async () => {
    check(ipc("move", "b1c3") === "played", "b1c3 was not played")
    check(ipc("move", "g1f3") === "premove", "g1f3 was not queued as a premove")
    // The second starts where the first leaves the knight.
    check(ipc("move", "f3g5") === "premove", "f3g5 was not queued after it")
    check(snap().premoves.join() === "g1f3,f3g5", "both are queued", snap())
    shot("premoves")
    const s = await until(s => s.moves.length >= 7, 30000, "both premoves")
    check(s.moves[4] === "g1f3" && s.moves[6] === "f3g5", "the premoves went in, in order", s)
    check(s.premoves.length === 0, "the queue is empty", s)
  }],
  ["trying moves plays either side and leaves the game alone", async () => {
    let s = await until(s => s.playersTurn, 20000, "the player's turn")
    const real = s.moves.slice()
    ipc("tryMoves")
    check(snap().exploring, "trying moves started", snap())
    const ours = C.legalMoves(C.replay(real).state).map(C.moveToUci)[0]
    check(ipc("move", ours) === "tried", ours + " was not tried", snap())
    const theirs = C.legalMoves(C.replay(real.concat([ours])).state).map(C.moveToUci)[0]
    check(ipc("move", theirs) === "tried", "the bot's side " + theirs + " was not tried", snap())
    s = snap()
    check(s.exploreMoves.join() === real.concat([ours, theirs]).join(), "the line", s)
    check(s.moves.join() === real.join() && !s.thinking, "the game did not move", s)
    shot("explore")
    ipc("step", -1)
    check(snap().exploreMoves.length === real.length + 1, "stepping back in the line", snap())
    ipc("leaveTry")
    s = snap()
    check(!s.exploring && s.moves.join() === real.join() && s.playersTurn, "back to the game as it was", s)
  }],
  ["hint marks the best move and makes the game casual", async () => {
    await until(s => s.playersTurn, 20000, "the player's turn")
    ipc("hint")
    const s = await until(s => s.hint !== "", 20000, "a hint")
    check(s.casual, "a hint makes the game casual", s)
  }],
  ["arrows and circles toggle and clear on a move", async () => {
    ipc("arrow", "e2", "e4"); ipc("arrow", "d4", "d4")
    let s = snap()
    check(s.annotations.join() === "e2e4,d4d4", "an arrow and a circle", s)
    shot("arrows")
    ipc("arrow", "e2", "e4")
    s = snap()
    check(s.annotations.join() === "d4d4", "drawing it again removes it", s)
    ipc("undo")
    s = await until(s => s.playersTurn, 20000, "undo")
    check(s.annotations.length === 0, "annotations clear when the position changes", s)
  }],
  ["a draw offer in a level game is declined", async () => {
    await until(s => s.playersTurn, 20000, "the player's turn")
    ipc("offerDraw")
    const s = await until(s => !s.drawPending && s.notice !== "", 30000, "the bot's answer")
    check(s.result === "playing", "the bot declined", s)
  }],
  ["a move while the board is hidden notifies", async () => {
    await until(s => s.playersTurn, 20000, "the player's turn")
    const before = snap()
    ipc("close")
    const legal = ["h2h3", "a2a3", "h2h4", "a2a4"].find(m => ipc("move", m) === "played")
    check(!!legal, "a quiet pawn move was played", snap())
    const s = await until(s => s.moves.length === before.moves.length + 2, 20000, "the bot's reply")
    check(s.notifyCount === before.notifyCount + 1, "one notification", s)
    ipc("open")
  }],
  ["resigning ends and records the game (unrated after a hint)", async () => {
    const before = snap()
    ipc("resign")
    const s = await until(s => s.result === "resigned", 5000, "resignation")
    check(s.pastGames === before.pastGames + 1, "recorded in past games", s)
    check(s.pastLatest.outcome === "loss" && !s.pastLatest.rated, "a loss, not rated", s)
    check(s.ratedGames === before.ratedGames, "rating untouched", s)
  }],
  ["a checkmate win is rated and recorded", async () => {
    const before = snap()
    ipc("loadGame", MATE)
    const s = await until(s => s.result === "checkmate", 5000, "checkmate")
    check(s.status && s.lastRatingChange > 0, "rating went up", s)
    check(s.ratedGames === before.ratedGames + 1, "one more rated game", s)
    check(s.pastLatest.outcome === "win" && s.pastLatest.rated, "a rated win", s)
    ipc("undo"); ipc("resign")
    const after = snap()
    check(after.result === "checkmate" && after.moves.length === s.moves.length, "no take-back or resign after the game", after)
  }],
  ["review scores the game and saves it with the history", async () => {
    ipc("review")
    const s = await until(s => s.reviewed, 60000, "the review")
    check(s.accuracy && s.accuracy.you > 0, "accuracy", s)
    check(s.pastLatest.reviewed, "the review is saved with the game", s)
    ipc("view", 2); ipc("best")
    let b = snap()
    check(b.showBest && C.isUci(b.bestShown), "the best move in the position shown", b)
    shot("best")
    ipc("best")
    check(snap().bestShown === "", "hidden again", snap())
    shot("review")
  }],
  ["PGN goes to the clipboard", async () => {
    ipc("copyPgn")
    await sleep(300)
    const text = spawnSync("wl-paste", ["--no-newline"], { encoding: "utf8" }).stdout
    check(text.includes("5. Qxf7# 1-0"), "PGN on the clipboard:\n" + text)
  }],
  ["past games open read-only and come back", async () => {
    ipc("history")
    check(snap().historyOpen, "the history list opened")
    shot("history")
    ipc("openLatest")
    let s = snap()
    check(s.mode === "past" && !s.historyOpen, "a past game is open", s)
    ipc("back")
    s = snap()
    check(s.mode === "game" && s.result === "checkmate", "back to the finished game", s)
  }],
  ["the help overlay opens, and closes with the board", async () => {
    ipc("help")
    check(snap().helpOpen, "help opened", snap())
    shot("help")
    ipc("close"); ipc("open")
    check(!snap().helpOpen, "closing the board closes help", snap())
  }],
  ["the side panel folds and unfolds", async () => {
    const before = snap().panelOpen
    ipc("panel")
    check(snap().panelOpen === !before, "folded")
    ipc("panel")
    check(snap().panelOpen === before, "unfolded")
  }],
  ["clocks run, pause while hidden, and flag", async () => {
    ipc("newGameAs", "w")
    ipc("timeControl", "1+0")
    let s = snap()
    check(s.clock && s.clock.control === "1+0" && s.clock.turn === "", "a 1+0 clock, not started", s)
    ipc("move", "e2e4")
    s = await until(s => s.moves.length === 2 && s.clock.turn === "w", 20000, "the bot's reply")
    check(s.clock.b < 60000, "the bot's clock ran", s)
    await sleep(1200)
    s = snap()
    check(s.clock.w < 59500, "your clock runs", s)
    shot("clock")
    ipc("close")
    const paused = snap()
    check(paused.clock.paused, "the clock pauses while hidden", paused)
    await sleep(800)
    check(Math.abs(snap().clock.w - paused.clock.w) < 50, "and stands still", snap())
    ipc("open")
    check(!snap().clock.paused, "it runs again when shown")
    const before = snap()
    ipc("setClock", "w", 600)
    s = await until(s => s.result !== "playing", 5000, "your flag to fall")
    check(s.result === "timeout" && s.pastLatest.outcome === "loss", "you lose on time", s)
    check(s.pastGames === before.pastGames + 1, "recorded", s)
    ipc("timeControl", "none")
  }],
]

// --- Run -------------------------------------------------------------------------
const started = new Date()
if (restart) {
  spawnSync("omarchy", ["restart", "shell"], { stdio: "ignore" })
}
await until(() => true, 30000, "the shell")
ipc("open")
await sleep(500)

let failed = 0
for (const [name, fn] of tests) {
  if (only && !name.includes(only)) continue
  try {
    await fn()
    console.log("ok   " + name)
  } catch (e) {
    failed++
    console.log("FAIL " + name + "\n     " + String(e.message).split("\n").join("\n     "))
  }
}

// QML errors from the plugin while the tests ran.
const since = "@" + Math.floor(started.getTime() / 1000)
const log = spawnSync("journalctl", ["--user", "--since", since, "--no-pager", "-o", "cat"], { encoding: "utf8" }).stdout || ""
const errors = log.split("\n").filter(l => l.includes("io.github.kevinpbaker.chess/") && !/outside of the config folder/.test(l))
if (errors.length) {
  failed++
  console.log("FAIL QML log is clean\n     " + errors.slice(0, 10).join("\n     "))
} else {
  console.log("ok   QML log is clean")
}

restore()
console.log(failed ? failed + " failed" : "all passed")
process.exit(failed ? 1 : 0)
