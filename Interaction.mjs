// What a click or a drag on the board means, kept out of QML so it can be
// tested with node. Every function takes a snapshot of the game and returns
// what should change; the service applies it.
//
// ctx: { board, playerColor, legal (legal moves), selected (square or -1),
//        playersTurn (bool), botThinking (bool) }
// Returns { selected, move (UCI or ""), promotion ({from,to} or null),
//           premove ({from,to} or null) }

import { colorOf, moveToUci } from "./Chess.mjs"

function own(ctx, sq) {
  const p = sq >= 0 ? ctx.board[sq] : ""
  return !!p && colorOf(p) === ctx.playerColor
}

function result(selected) {
  return { selected, move: "", promotion: null, premove: null }
}

// Moving from one square to another now, if the rules allow it.
function attempt(ctx, from, to) {
  const candidates = ctx.legal.filter(m => m.from === from && m.to === to)
  if (!candidates.length) return null
  const r = result(-1)
  if (candidates.length > 1) {
    r.selected = from
    r.promotion = { from, to }
  } else {
    r.move = moveToUci(candidates[0])
  }
  return r
}

// Click a piece, then click where it goes. While the bot thinks, the same
// clicks queue a premove instead.
export function click(ctx, sq) {
  if (sq < 0) return result(-1)
  if (ctx.playersTurn) {
    if (ctx.selected >= 0) {
      const r = attempt(ctx, ctx.selected, sq)
      if (r) return r
    }
    return result(own(ctx, sq) && sq !== ctx.selected ? sq : -1)
  }
  if (ctx.botThinking) {
    if (ctx.selected >= 0 && sq !== ctx.selected && !own(ctx, sq)) {
      const r = result(-1)
      r.premove = { from: ctx.selected, to: sq }
      return r
    }
    return result(own(ctx, sq) && sq !== ctx.selected ? sq : -1)
  }
  return result(-1)
}

// Whether a press on this square can start dragging a piece.
export function canDrag(ctx, sq) {
  return (ctx.playersTurn || ctx.botThinking) && own(ctx, sq)
}

// A piece dragged from one square and dropped on another. An illegal drop
// puts the piece back, still selected.
export function drop(ctx, from, to) {
  if (from < 0 || to < 0 || from === to) return result(own(ctx, from) ? from : -1)
  if (ctx.playersTurn) return attempt(ctx, from, to) || result(from)
  if (ctx.botThinking) {
    const r = result(-1)
    r.premove = { from, to }
    return r
  }
  return result(-1)
}

// The move a queued premove makes in the new position, or "" when it no
// longer works. Promotions become a queen.
export function premoveFor(legal, premove) {
  if (!premove) return ""
  const candidates = legal.filter(m => m.from === premove.from && m.to === premove.to)
  if (!candidates.length) return ""
  const queen = candidates.find(m => m.promo === "q")
  return moveToUci(queen || candidates[0])
}

// Arrows and circles drawn with the right mouse button. The same square twice
// is a circle; drawing one that is already there removes it.
export function annotate(list, from, to) {
  const all = Array.isArray(list) ? list : []
  if (from < 0 || from > 63 || to < 0 || to > 63) return all
  const rest = all.filter(a => !(a.from === from && a.to === to))
  if (rest.length !== all.length) return rest
  return rest.concat([{ from, to }]).slice(-64)
}

// The squares an arrow passes through, as [file, row] pairs (row 0 is rank
// 8): straight, or bent like a knight's move, long leg first.
export function arrowPath(from, to) {
  const a = [from % 8, Math.floor(from / 8)]
  const b = [to % 8, Math.floor(to / 8)]
  const df = b[0] - a[0], dr = b[1] - a[1]
  if (Math.abs(df) * Math.abs(dr) === 2) {
    const corner = Math.abs(dr) === 2 ? [a[0], b[1]] : [b[0], a[1]]
    return [a, corner, b]
  }
  return [a, b]
}
