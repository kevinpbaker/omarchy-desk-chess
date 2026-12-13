// Runs the built-in engine off the shell's GUI thread so the bar never
// freezes while it thinks. Jobs:
//   move     - the bot's move at a rating
//   best     - full-strength best move and score (hints, draw offers)
//   analyse  - score and best move of every position in a game (review)
import * as Chess from "./Chess.mjs"
import * as Human from "./Human.mjs"

function whiteScore(state, score) { return state.turn === "w" ? score : -score }

WorkerScript.onMessage = function(msg) {
  const game = Chess.replay(msg.moves, 1000)
  if (msg.type === "best") {
    const r = Chess.analyse(game.state, msg.timeMs || 900, 4)
    WorkerScript.sendMessage({ id: msg.id, type: "best", move: r.move, score: r.score })
  } else if (msg.type === "analyse") {
    const evals = [], best = []
    for (let k = 0; k < game.states.length; k++) {
      const r = Chess.analyse(game.states[k], msg.timeMs || 250, 3)
      evals.push(whiteScore(game.states[k], r.score))
      best.push(r.move)
    }
    WorkerScript.sendMessage({ id: msg.id, type: "analyse", evals: evals, best: best })
  } else {
    // Below 1200 the bot picks like a person would from scored moves.
    const move = msg.elo < Human.HUMAN_BELOW
      ? Human.choose(game.state, Chess.scoreMoves(game.state, 3, msg.maxMs > 0 ? Math.min(600, msg.maxMs) : 600), msg.elo, Math.random, msg.moves)
      : Chess.bestMove(game.state, msg.elo, undefined, msg.maxMs || 0)
    WorkerScript.sendMessage({ id: msg.id, type: "move", move: move })
  }
}
