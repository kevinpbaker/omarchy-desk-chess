import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import "Chess.mjs" as Chess
import "Interaction.mjs" as Interaction
import "Human.mjs" as Human
import "Learning.mjs" as Learning
import "Openings.mjs" as Openings
import "History.mjs" as History
import "Clock.mjs" as Clock

// One game per shell. The bar widget exists once per monitor and is only a
// button; it reaches this through bar.shell.serviceFor("io.github.kevinpbaker.chess").
Item {
  id: root

  property var shell: null

  // --- Game ----------------------------------------------------------------
  property var moves: []
  // Every position, the moves in notation and repetition keys (Chess.replay).
  property var history: Chess.replay([], 1)
  readonly property var game: history.state
  property var legal: Chess.legalMoves(game)
  // playing, checkmate, stalemate, fifty, material, repetition, resigned, agreed
  property string result: "playing"
  property string playerColor: "w"
  property int elo: 1200
  property int selected: -1
  // A pawn move waiting for the user to pick its promotion piece.
  property var pendingPromotion: null
  // Moves queued while the bot thinks, in order: [{ from, to }]. The first
  // goes in when the bot replies, if it is still legal; otherwise they all go.
  property var premoves: []
  readonly property var premove: premoves.length ? premoves[0] : null
  readonly property int maxPremoves: 10
  // The pieces as they stand once every queued premove is made.
  readonly property var premoveBoard: premoves.length ? Interaction.premoveBoard(game.board, premoves) : game.board

  // Trying moves: a line played out from a position, moving either side.
  // The game itself is untouched and goes on (the bot still replies, the
  // clock still runs). No engine looks at the line. See Interaction.explore*.
  property var explore: null
  readonly property bool exploring: explore !== null
  readonly property var exploreHistory: explore ? Chess.replay(Interaction.exploreMoves(explore), 1000) : null
  readonly property var exploreLegal: exploreHistory ? Chess.legalMoves(exploreHistory.state) : []
  // Hints, take-backs or a mid-game rating change make a game casual: it
  // does not count towards your rating.
  property bool casual: false
  property bool counted: false
  // True while a saved game or a stashed one is put back on the board, so
  // a finished game is not scored or announced again.
  property bool restoring: false

  readonly property bool playersTurn: mode === "game" ? result === "playing" && game.turn === playerColor && !thinking
    : puzzleState === "solving" && game.turn === playerColor && !puzzleReplying
  readonly property bool check: Chess.inCheck(game)
  readonly property string opening: Openings.openingName(mode !== "puzzle" ? moves : [])
  readonly property bool gameOver: mode === "game" && result !== "playing"
  readonly property bool canReview: (gameOver || mode === "past") && !review && moves.length > 0

  // --- Looking back through the game --------------------------------------
  // -1 is the live position; otherwise the number of moves shown.
  property int viewPly: -1
  readonly property int shownPly: viewPly < 0 ? moves.length : viewPly
  readonly property var shownState: exploreHistory ? exploreHistory.state : history.states[shownPly] || game
  readonly property string shownLastMove: exploreHistory
    ? (exploreHistory.moves.length ? exploreHistory.moves[exploreHistory.moves.length - 1] : "")
    : shownPly > 0 ? (moves[shownPly - 1] || "") : ""
  readonly property bool shownCheck: Chess.inCheck(shownState)
  readonly property var shownMaterial: Chess.material(shownState)

  function viewMove(ply) {
    // While trying moves, 0 is the line's start and -1 its end.
    if (explore) {
      explore = Interaction.exploreStep(explore, (ply < 0 ? explore.line.length : 0) - explore.at)
      selected = -1
      pendingPromotion = null
      return
    }
    if (ply < 0 || ply >= moves.length) viewPly = -1
    else viewPly = ply
    selected = -1
    clearAnnotations()
  }
  function viewStep(delta) {
    if (explore) { explore = Interaction.exploreStep(explore, delta); selected = -1; pendingPromotion = null; return }
    var next = (viewPly < 0 ? moves.length : viewPly) + delta
    viewMove(Math.max(0, Math.min(moves.length, next)))
  }

  // --- Bot -----------------------------------------------------------------
  property int requestId: 0
  property bool thinking: false
  property string stockfishPath: ""
  // With Stockfish installed it plays every rating (see Chess.stockfishProfile).
  readonly property bool useStockfish: stockfishPath !== ""
  property bool installingStockfish: false
  readonly property bool weakened: stockfishPath === "" && elo > Chess.BUILTIN_CEILING

  // --- Clock ---------------------------------------------------------------
  // The time control for new games ("none" for untimed), and this game's
  // clock (null when untimed). It only runs while the board is on screen.
  property string timeControl: "none"
  property var clock: null
  property real now: Date.now()
  // Whether a started clock should run; syncClock makes it so.
  readonly property bool clockWanted: mode === "game" && result === "playing" && shown

  function syncClock() {
    if (!clock || !clock.turn) return
    var t = Date.now()
    now = t
    if (clockWanted && clock.paused) clock = Clock.resume(clock, t)
    else if (!clockWanted && !clock.paused) clock = Clock.pause(clock, t)
  }
  onClockWantedChanged: syncClock()

  function timeLeft(side) { return clock ? Clock.remaining(clock, side, now) : 0 }

  Timer {
    id: clockTick
    interval: 100
    repeat: true
    running: !!root.clock && root.clock.turn !== "" && !root.clock.paused
    onTriggered: {
      root.now = Date.now()
      var side = Clock.flagged(root.clock, root.now)
      if (side) root.timeOut(side)
    }
  }

  function timeOut(side) {
    if (mode !== "game" || result !== "playing") return
    cancelBot()
    clock = Clock.pause(clock, Date.now())
    result = Clock.timeoutResult(game.board, side)
    gameEnded()
    save()
  }

  // Applies at once to a game not yet started, otherwise to the next one.
  function setTimeControl(id) {
    if (Clock.CONTROLS.indexOf(id) < 0) return
    timeControl = id
    if (mode === "game" && moves.length === 0) {
      clock = Clock.create(id)
      say(strings.t("clock.set").arg(controlLabel(id)))
    } else {
      say(strings.t("clock.next").arg(controlLabel(id)))
    }
    save()
  }

  function cycleTimeControl(step) {
    var i = Clock.CONTROLS.indexOf(timeControl)
    var n = Clock.CONTROLS.length
    setTimeControl(Clock.CONTROLS[((i < 0 ? 0 : i) + step + n) % n])
  }

  function controlLabel(id) { return id === "none" ? strings.t("clock.untimed") : id }

  // --- Arrows and circles (right mouse button) -----------------------------
  property var annotations: []
  function annotate(from, to) { annotations = Interaction.annotate(annotations, from, to) }
  function clearAnnotations() { if (annotations.length) annotations = [] }

  // --- Window --------------------------------------------------------------
  property bool open: false
  // The how-to overlay on the board. Not saved; closes with the board.
  property bool helpOpen: false
  onShownChanged: if (!shown) helpOpen = false
  property bool pinned: false
  property int openWorkspaceId: -1
  property string screenName: ""
  property int offsetX: Style.space(12)
  property int offsetY: Style.space(12)
  // Size of one square; the board is always 8 of them each way.
  readonly property int minSquare: 24
  readonly property int maxSquare: 140
  property int squareSize: Style.space(38)
  readonly property bool shown: open && (pinned
    || (!!Hyprland.focusedWorkspace && Hyprland.focusedWorkspace.id === openWorkspaceId))

  // --- Feedback ------------------------------------------------------------
  property bool soundOn: false
  // During a review, an arrow for the engine's best move in the position
  // shown. Saved.
  property bool showBest: false
  readonly property string bestShown: review && showBest && !explore && mode !== "puzzle"
    ? String(review.best[shownPly] || "") : ""
  function toggleBest() {
    showBest = !showBest
    save()
  }
  // The side panel (moves, review, puzzle) can be folded away.
  property bool panelOpen: true
  readonly property int panelGap: Style.spacing.lg
  readonly property int panelWidth: Style.space(176)

  // Folding the panel keeps the board where it is: the card is placed by its
  // gap to the right edge, so that gap grows or shrinks by the panel.
  function togglePanel() {
    var delta = panelGap + panelWidth
    offsetX = Math.max(0, offsetX + (panelOpen ? delta : -delta))
    panelOpen = !panelOpen
    save()
  }
  // A short message in the status line, such as a declined draw.
  property string notice: ""
  Timer { id: noticeTimer; interval: 3500; onTriggered: root.notice = "" }
  function say(text) { notice = text; noticeTimer.restart() }

  // Bumped to make the board slide a piece (the bot's moves and clicks; a
  // dragged piece is already where it lands).
  property int animSerial: 0
  property string animMove: ""

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  // Short status for the board and the bar tooltip.
  readonly property string statusText: {
    if (notice) return notice
    if (explore) {
      return mode === "game" && result === "playing" && game.turn === playerColor && !thinking
        ? strings.t("status.exploringYourMove") : strings.t("status.exploring")
    }
    if (mode === "past") {
      return pastEntry ? strings.t("past.status").arg(pastLabel(pastEntry)) : ""
    }
    if (mode === "puzzle") {
      if (puzzleState === "loading") return strings.t("puzzle.loading")
      if (puzzleState === "failed") return strings.t("puzzle.failed")
      if (puzzleState === "solved") return strings.t("puzzle.solved")
      return game.turn === playerColor
        ? strings.t(playerColor === "w" ? "puzzle.findWhite" : "puzzle.findBlack")
        : strings.t("status.thinking")
    }
    if (result === "checkmate") return game.turn === playerColor ? strings.t("status.lost") : strings.t("status.won")
    if (result === "resigned") return strings.t("status.resigned")
    if (result === "timeout") return game.turn === playerColor ? strings.t("status.flagged") : strings.t("status.botFlagged")
    if (result === "timeoutDraw") return strings.t("status.flagDraw")
    if (result === "agreed") return strings.t("status.agreed")
    if (result === "stalemate") return strings.t("status.stalemate")
    if (result === "fifty") return strings.t("status.fifty")
    if (result === "material") return strings.t("status.material")
    if (result === "repetition") return strings.t("status.repetition")
    if (thinking || game.turn !== playerColor) return premoves.length > 1 ? strings.tn("status.premoves", premoves.length).arg(Commons.I18n.formatNumber(premoves.length))
      : premove ? strings.t("status.premove") : strings.t("status.thinking")
    return check ? strings.t("status.check") : strings.t("status.yourMove")
  }

  // --- Opening and closing -------------------------------------------------
  function focusedScreenName() {
    var m = Hyprland.focusedMonitor
    return m ? m.name : ""
  }

  function show() {
    openWorkspaceId = Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : -1
    screenName = focusedScreenName()
    open = true
    save()
  }

  function hide() {
    open = false
    selected = -1
    save()
  }

  // A board left on another workspace comes to this one instead of closing.
  function toggle() {
    if (shown && screenName === focusedScreenName()) hide()
    else show()
  }

  function togglePin() {
    pinned = !pinned
    if (!pinned) openWorkspaceId = Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : -1
    save()
  }

  // --- Playing -------------------------------------------------------------
  function setMoves(list) {
    var r = Chess.replay(list, 1000)
    var wasOver = result !== "playing"
    moves = r.moves
    history = r
    legal = Chess.legalMoves(r.state)
    result = mode === "game" ? Chess.outcome(r.state, r.keys) : "playing"
    // Trying moves carries on while the game moves underneath.
    if (!explore) {
      selected = -1
      pendingPromotion = null
    }
    hintMove = ""
    viewPly = -1
    annotations = []
    if (mode === "game" && !wasOver && result !== "playing") gameEnded()
    save()
    scheduleBot()
  }

  function newGame(color) {
    if (mode === "puzzle") leavePuzzle()
    if (mode === "past") leavePast()
    if (color === "w" || color === "b") playerColor = color
    cancelBot()
    cancelAnalysis()
    premoves = []
    explore = null
    casual = false
    counted = false
    currentEntryId = ""
    result = "playing"
    review = null
    clock = Clock.create(timeControl)
    setMoves([])
  }

  function undo() {
    // Not once the game is over: the result stands.
    if (mode !== "game" || !moves.length || result !== "playing") return
    cancelBot()
    premoves = []
    explore = null
    casual = true
    // A taken-back finished game is a new game as far as history goes.
    currentEntryId = ""
    var list = moves.slice()
    list.pop()
    // Back to a position where it is the player's move.
    while (list.length && Chess.replay(list, 1000).state.turn !== playerColor) list.pop()
    result = "playing"
    review = null
    clock = Clock.setTurn(clock, playerColor, Date.now())
    setMoves(list)
    syncClock()
  }

  function setElo(value) {
    var next = Chess.clampElo(value)
    if (next === elo) return
    // Changing the bot's rating mid-game makes the result meaningless.
    if (mode === "game" && moves.length > 1 && result === "playing") casual = true
    elo = next
    save()
  }

  function targetsFrom(sq) {
    var out = []
    for (var i = 0; i < legal.length; i++) if (legal[i].from === sq) out.push(legal[i].to)
    return out
  }

  function interactionContext() {
    if (explore) return {
      board: exploreHistory.state.board,
      playerColor: exploreHistory.state.turn,
      legal: exploreLegal,
      selected: selected,
      playersTurn: !pendingPromotion,
      botThinking: false
    }
    var waiting = mode === "game" && result === "playing" && game.turn !== playerColor
    return {
      board: waiting ? premoveBoard : game.board,
      playerColor: playerColor,
      legal: legal,
      selected: selected,
      playersTurn: playersTurn && !pendingPromotion,
      botThinking: mode === "game" && result === "playing" && game.turn !== playerColor
    }
  }

  function applyInteraction(r, animate) {
    if (r.promotion) { selected = r.selected; pendingPromotion = r.promotion; return }
    if (r.clear) premoves = []
    if (r.premove) {
      if (premoves.length < maxPremoves) premoves = premoves.concat([r.premove])
      selected = -1
      return
    }
    if (r.move) { playerMove(r.move, animate); return }
    selected = r.selected
  }

  // A click on the board: back to the live game when looking at an earlier
  // move, otherwise select, move or queue a premove.
  function clickSquare(sq) {
    if (!explore && viewPly >= 0) { viewPly = -1; return }
    if (pendingPromotion) return
    applyInteraction(Interaction.click(interactionContext(), sq), true)
  }

  function canDrag(sq) {
    return (explore || viewPly < 0) && !pendingPromotion && Interaction.canDrag(interactionContext(), sq)
  }

  function dropPiece(from, to) {
    applyInteraction(Interaction.drop(interactionContext(), from, to), false)
  }

  function choosePromotion(letter) {
    if (!pendingPromotion) return
    var uci = Chess.squareName(pendingPromotion.from) + Chess.squareName(pendingPromotion.to) + letter
    pendingPromotion = null
    if (explore) exploreMove(uci)
    else playerMove(uci, false)
  }

  function cancelPromotion() { pendingPromotion = null; selected = -1 }

  function cancelPremove() { premoves = [] }

  // --- Trying moves ---------------------------------------------------------
  // Starts from the position on the board: an earlier move when looking
  // back, otherwise the latest.
  function startExplore() {
    if (mode === "puzzle" || explore) return
    explore = Interaction.exploreStart(moves.slice(0, shownPly))
    selected = -1
    pendingPromotion = null
    clearAnnotations()
  }
  function leaveExplore() {
    if (!explore) return
    explore = null
    selected = -1
    pendingPromotion = null
    clearAnnotations()
  }
  function exploreMove(uci) {
    if (!explore || !Chess.findMove(exploreHistory.state, uci)) return
    var move = Chess.findMove(exploreHistory.state, uci)
    var capture = !!exploreHistory.state.board[move.to] || move.flag === "ep"
    explore = Interaction.exploreAdd(explore, uci)
    selected = -1
    clearAnnotations()
    playSound(capture)
  }
  // The tried moves in notation, numbered from where the line starts.
  readonly property string exploreText: {
    if (!exploreHistory || !explore.at) return ""
    var from = explore.base.length, parts = []
    for (var i = from; i < exploreHistory.sans.length; i++) {
      var n = Math.floor(i / 2) + 1
      if (i % 2 === 0) parts.push(n + ". " + exploreHistory.sans[i])
      else parts.push((i === from ? n + "… " : "") + exploreHistory.sans[i])
    }
    return parts.join(" ")
  }

  function playerMove(uci, animate) {
    if (explore) { exploreMove(uci); return }
    if (mode === "puzzle") { puzzleMove(uci, animate); return }
    play(uci, animate)
  }

  function play(uci, animate) {
    var move = Chess.findMove(game, uci)
    if (!move) return false
    var capture = !!game.board[move.to] || move.flag === "ep"
    if (clock && mode === "game") {
      var t = Date.now()
      now = t
      clock = Clock.moved(clock, game.turn, t)
      syncClock()
    }
    setMoves(moves.concat([uci]))
    if (animate) { animMove = uci; animSerial++ }
    playSound(capture)
    return true
  }

  function resign() {
    if (mode !== "game" || result !== "playing" || moves.length < 1) return
    cancelBot()
    premoves = []
    explore = null
    result = "resigned"
    gameEnded()
    save()
  }

  // The bot takes a draw only when it is clearly worse.
  function offerDraw() {
    if (mode !== "game" || !playersTurn || drawPending) return
    drawPending = true
    say(strings.t("draw.considering"))
    requestBest(moves, function(r) {
      root.drawPending = false
      if (root.mode !== "game" || root.result !== "playing") return
      // r.score is for the player, who is to move.
      if (r.score >= 150) {
        root.result = "agreed"
        root.gameEnded()
        root.save()
        root.say(strings.t("draw.accepted"))
      } else {
        root.say(strings.t("draw.declined"))
      }
    })
  }
  property bool drawPending: false

  // --- Hints ---------------------------------------------------------------
  property string hintMove: ""
  property bool hintPending: false

  function hint() {
    if (!playersTurn || hintPending) return
    if (mode === "puzzle") {
      hintMove = puzzle.solution[puzzleIndex]
      return
    }
    casual = true
    hintPending = true
    requestBest(moves, function(r) {
      root.hintPending = false
      if (root.playersTurn && Chess.findMove(root.game, r.move)) root.hintMove = r.move
    })
  }

  // --- Game end, rating ----------------------------------------------------
  // Your rating as estimated from rated games against the bots.
  property int myRating: 0
  property int ratedGames: 0
  property int lastRatingChange: 0

  function gameEnded() {
    premoves = []
    explore = null
    thinking = false
    if (clock && !clock.paused) clock = Clock.pause(clock, Date.now())
    if (restoring) return
    var score = result === "checkmate" || result === "timeout" ? (game.turn === playerColor ? 0 : 1)
      : result === "resigned" ? 0 : 0.5
    lastRatingChange = 0
    var rated = false
    var playerMoves = Math.floor((moves.length + (playerColor === "w" ? 1 : 0)) / 2)
    if (!casual && !counted && playerMoves >= 5) {
      var before = myRating > 0 ? myRating : elo
      myRating = Learning.updateRating(before, ratedGames, elo, score)
      ratedGames++
      lastRatingChange = myRating - before
      counted = true
      rated = true
    }
    recordGame(rated)
    if (!shown) notify(statusText, "")
    save()
  }

  readonly property int suggestedElo: myRating > 0 ? Learning.suggestedBot(myRating) : 0

  // --- Review --------------------------------------------------------------
  // { marks, counts, evals, best } once a finished game has been analysed.
  property var review: null
  property bool reviewing: false

  function startReview() {
    if (!canReview || reviewing) return
    var entryId = mode === "past" ? (pastEntry ? pastEntry.id : "") : currentEntryId
    reviewing = true
    var source = useStockfish ? "stockfish" : "builtin"
    requestAnalysis(moves, function(r) {
      root.reviewing = false
      var botColor = root.playerColor === "w" ? "b" : "w"
      var mine = Learning.review(root.moves, r.evals, r.best, root.playerColor)
      var theirs = Learning.review(root.moves, r.evals, r.best, botColor)
      for (var i = 0; i < mine.length; i++) mine[i].side = "you"
      for (var j = 0; j < theirs.length; j++) theirs[j].side = "bot"
      root.review = {
        marks: mine.concat(theirs),
        counts: Learning.summary(mine),
        botCounts: Learning.summary(theirs),
        evals: r.evals,
        best: r.best,
        accuracy: { you: Learning.accuracy(r.evals, root.playerColor), bot: Learning.accuracy(r.evals, botColor) },
        source: source
      }
      // Kept with the game in the history, so reopening it is instant.
      if (entryId) root.attachReview(entryId, root.review)
      if (mine.length) root.viewMove(mine[0].ply + 1)
    })
  }

  // The review mark for the move with this index (0 is white's first), if any.
  function markFor(moveIndex) {
    if (!review) return null
    for (var i = 0; i < review.marks.length; i++) if (review.marks[i].ply === moveIndex) return review.marks[i]
    return null
  }

  // White's score after `ply` moves, as reviewed (0 when unknown).
  function evalAt(ply) {
    if (!review || ply < 0 || ply >= review.evals.length) return 0
    return Number(review.evals[ply]) || 0
  }

  // The score as text: "+1.4", "M3". Stockfish reports mates in moves; the
  // built-in engine counts plies from the position.
  function evalText(ply) {
    var cp = evalAt(ply)
    var left = 100000 - Math.abs(cp)
    var mateIn = Math.abs(cp) >= 50000 ? (review && review.source === "stockfish" ? left : Math.ceil(left / 2)) : 0
    return Learning.formatEval(cp, mateIn)
  }

  function sanOf(uci, ply) {
    var s = history.states[ply]
    var m = s ? Chess.findMove(s, uci) : null
    return m ? Chess.san(s, m) : uci
  }

  // --- Past games ----------------------------------------------------------
  // Finished games, newest first, in their own file next to the state file.
  property var pastGames: []
  // The history entry of the game on the board, once it has finished.
  property string currentEntryId: ""
  // The past game being looked at (mode "past").
  property var pastEntry: null
  // The side panel lists past games instead of the current one.
  property bool historyOpen: false

  function recordGame(rated) {
    if (mode !== "game" || !moves.length) return
    var entry = History.makeEntry({
      id: History.newId(), date: new Date().toISOString(), moves: moves, playerColor: playerColor,
      elo: elo, result: result, finalTurn: game.turn, rated: rated,
      ratingChange: lastRatingChange
    })
    currentEntryId = entry.id
    pastGames = History.addEntry(pastGames, entry)
    saveHistory()
  }

  function attachReview(id, r) {
    pastGames = History.withReview(pastGames, id, r)
    if (pastEntry && pastEntry.id === id) pastEntry = findPast(id)
    saveHistory()
  }

  function findPast(id) {
    for (var i = 0; i < pastGames.length; i++) if (pastGames[i].id === id) return pastGames[i]
    return null
  }

  // "Won vs Bot 800", for lists and the status line.
  function pastLabel(e) {
    return strings.t("past.outcome." + e.outcome).arg(Commons.I18n.formatNumber(e.elo))
  }

  function pastDate(e) {
    var d = new Date(e.date)
    return isNaN(d) ? "" : d.toLocaleDateString(Qt.locale(Commons.I18n.formatLocale), Locale.ShortFormat)
  }

  function stashGame() {
    explore = null
    if (mode === "game") stash = { moves: moves.slice(), playerColor: playerColor, result: result, casual: casual, counted: counted, review: review, entryId: currentEntryId, clock: Clock.pause(clock, Date.now()) }
  }

  function restoreStash() {
    explore = null
    var back = stash || { moves: [], playerColor: "w", result: "playing", casual: false, counted: false, review: null, entryId: "", clock: Clock.create(timeControl) }
    stash = null
    mode = "game"
    playerColor = back.playerColor
    casual = back.casual
    counted = back.counted
    currentEntryId = back.entryId || ""
    result = "playing"
    clock = back.clock || null
    restoring = true
    setMoves(back.moves)
    restoring = false
    syncClock()
    // A finished game comes back as it ended, with its review.
    if (back.result !== "playing") result = back.result
    review = back.review || null
  }

  function openPast(id) {
    var e = findPast(id)
    if (!e) return
    if (mode === "puzzle") leavePuzzle()
    stashGame()
    cancelBot()
    cancelAnalysis()
    premoves = []
    explore = null
    mode = "past"
    clock = null
    pastEntry = e
    playerColor = e.playerColor
    restoring = true
    setMoves(e.moves)
    restoring = false
    review = e.review
  }

  function leavePast() {
    if (mode !== "past") return
    cancelAnalysis()
    pastEntry = null
    restoreStash()
  }

  function deletePast(id) {
    if (pastEntry && pastEntry.id === id) leavePast()
    if (currentEntryId === id) currentEntryId = ""
    pastGames = History.removeEntry(pastGames, id)
    saveHistory()
  }

  function clearHistory() {
    if (mode === "past") leavePast()
    currentEntryId = ""
    pastGames = []
    saveHistory()
  }

  // The game on the board as PGN, on the clipboard.
  function copyPgn() {
    if (!moves.length) return
    var entry = mode === "past" && pastEntry ? pastEntry : {
      date: new Date().toISOString(), moves: moves, playerColor: playerColor, elo: elo,
      outcome: gameOver ? History.outcomeFor(result, game.turn, playerColor) : ""
    }
    Quickshell.clipboardText = History.pgn(entry, {
      you: strings.t("pgn.you"), bot: strings.t("pgn.bot"), event: strings.t("pgn.event")
    })
    say(strings.t("pgn.copied"))
  }

  // Kept with user data rather than state, so backups are more likely to
  // include it. Not under share/omarchy: that is Omarchy's own install.
  readonly property string historyDir: {
    var dataHome = Quickshell.env("XDG_DATA_HOME")
    if (!dataHome) dataHome = Quickshell.env("HOME") + "/.local/share"
    return dataHome + "/io.github.kevinpbaker.chess"
  }
  readonly property string historyFile: historyDir + "/history.json"

  // The folder may not exist yet; history is written once it does.
  property bool historyDirReady: false
  property bool historyDirty: false
  Process {
    id: makeHistoryDir
    command: ["mkdir", "-p", "--", root.historyDir]
    onExited: function(code) {
      root.historyDirReady = code === 0
      if (root.historyDirReady && root.historyDirty) root.saveHistory()
    }
  }

  FileView {
    id: historyView
    path: root.historyFile
    blockLoading: true
    atomicWrites: true
    printErrors: false
  }

  function loadHistory() {
    var text = ""
    try { text = historyView.text() } catch (e) { text = "" }
    pastGames = text && text.length < 4 * 1024 * 1024 ? History.parseHistory(text) : []
  }

  function saveHistory() {
    if (!historyDirReady) {
      historyDirty = true
      if (!makeHistoryDir.running) makeHistoryDir.running = true
      return
    }
    historyDirty = false
    historyView.setText(History.serialize(pastGames))
  }

  // --- Daily puzzle --------------------------------------------------------
  // "game" or "puzzle".
  property string mode: "game"
  // loading, solving, solved, failed
  property string puzzleState: ""
  property var puzzle: null
  property int puzzleIndex: 0
  property bool puzzleReplying: false
  // The game the puzzle interrupted, restored when you leave it.
  property var stash: null
  // Fetching from lichess.org is opt-in; the board asks first.
  property bool lichessAllowed: false

  function startPuzzle() {
    if (!lichessAllowed) return
    if (mode === "past") leavePast()
    stashGame()
    cancelBot()
    cancelAnalysis()
    premoves = []
    explore = null
    review = null
    mode = "puzzle"
    clock = null
    puzzleState = "loading"
    puzzle = null
    fetchPuzzle.running = false
    fetchPuzzle.running = true
  }

  function allowLichess() {
    lichessAllowed = true
    save()
    startPuzzle()
  }

  function leavePuzzle() {
    if (mode !== "puzzle") return
    fetchPuzzle.running = false
    puzzleReply.stop()
    puzzleState = ""
    puzzle = null
    restoreStash()
  }

  function puzzleLoaded(text) {
    if (mode !== "puzzle") return
    var data = null
    try { if (text && text.length < 262144) data = JSON.parse(text) } catch (e) { data = null }
    var p = Learning.parseDailyPuzzle(data)
    if (!p) { puzzleState = "failed"; return }
    puzzle = p
    puzzleIndex = 0
    playerColor = p.color
    puzzleState = "solving"
    setMoves(p.start)
  }

  function puzzleMove(uci, animate) {
    if (puzzleState !== "solving" || !Chess.findMove(game, uci)) return
    var expected = puzzle.solution[puzzleIndex]
    var after = Chess.replay(moves.concat([uci]), 1000)
    var mates = Chess.outcome(after.state) === "checkmate"
    if (uci !== expected && !mates) {
      say(strings.t("puzzle.wrong"))
      selected = -1
      return
    }
    play(uci, animate)
    hintMove = ""
    puzzleIndex++
    if (mates || puzzleIndex >= puzzle.solution.length) { puzzleState = "solved"; return }
    puzzleReplying = true
    puzzleReply.restart()
  }

  Timer {
    id: puzzleReply
    interval: 450
    onTriggered: {
      root.puzzleReplying = false
      if (root.mode !== "puzzle" || root.puzzleState !== "solving") return
      root.play(root.puzzle.solution[root.puzzleIndex], true)
      root.puzzleIndex++
      if (root.puzzleIndex >= root.puzzle.solution.length) root.puzzleState = "solved"
    }
  }

  // Fixed HTTPS source, a timeout and a size cap; the reply is validated
  // before anything uses it.
  Process {
    id: fetchPuzzle
    command: ["curl", "-sf", "--proto", "=https", "--max-time", "10", "--max-filesize", "262144",
      "-H", "Accept: application/json", "https://lichess.org/api/puzzle/daily"]
    stdout: StdioCollector { onStreamFinished: root.puzzleLoaded(this.text) }
    onExited: function(code) { if (code !== 0 && root.puzzleState === "loading") root.puzzleState = "failed" }
  }

  // --- Bot -----------------------------------------------------------------
  function cancelBot() {
    requestId++
    thinking = false
    botDelay.stop()
    fishTimeout.stop()
    if (fish.running) fish.running = false
  }

  function scheduleBot() {
    if (mode === "game" && result === "playing" && game.turn !== playerColor) botDelay.restart()
  }

  // A short pause so the reply never lands in the same frame as your move.
  Timer {
    id: botDelay
    interval: 350
    onTriggered: root.askBot()
  }

  // With a clock running, how long the bot may think (0: no limit).
  function botBudget() {
    if (!clock) return 0
    var side = playerColor === "w" ? "b" : "w"
    return Clock.botBudget(Clock.remaining(clock, side, Date.now()), clock.inc)
  }

  function askBot() {
    if (mode !== "game" || result !== "playing" || game.turn === playerColor) return
    requestId++
    thinking = true
    if (useStockfish) {
      askStockfish(requestId)
    } else {
      worker.sendMessage({ type: "move", id: requestId, moves: moves, elo: elo, maxMs: botBudget() })
    }
  }

  function botReplied(id, uci) {
    if (id !== requestId || mode !== "game") return
    thinking = false
    var before = moves.length
    if (!play(uci, true)) {
      // Nothing usable came back: fall back to the built-in engine.
      if (result === "playing" && game.turn !== playerColor) {
        requestId++
        thinking = true
        worker.sendMessage({ type: "move", id: requestId, moves: moves, elo: Math.min(elo, Chess.BUILTIN_CEILING) })
      }
      return
    }
    if (!shown && result === "playing") {
      notify(strings.t("notify.botMoved").arg(history.sans[before] || uci), strings.t("status.yourMove"))
    }
    // The first queued premove goes straight in if it still works; the rest
    // wait for the next reply. One that no longer works drops them all.
    if (premoves.length) {
      var next = Interaction.premoveFor(legal, premoves[0])
      var rest = premoves.slice(1)
      premoves = []
      if (next && playersTurn) {
        Qt.callLater(function() {
          if (root.play(next, true) && root.result === "playing") root.premoves = rest
        })
      }
    }
  }

  WorkerScript {
    id: worker
    source: Qt.resolvedUrl("EngineWorker.mjs")
    onMessage: function(msg) {
      if (msg.type === "move") root.botReplied(msg.id, String(msg.move || ""))
      else root.finishJob(msg.id, msg)
    }
  }

  Process {
    id: findFish
    command: ["sh", "-c", "command -v stockfish"]
    running: true
    stdout: StdioCollector {
      onStreamFinished: {
        var path = this.text.trim()
        root.stockfishPath = path.charAt(0) === "/" && path.indexOf("\n") < 0 ? path : ""
        if (root.stockfishPath !== "") {
          root.installingStockfish = false
          // A bot move already waiting can use it straight away.
          if (root.thinking && !fish.running) { root.cancelBot(); root.scheduleBot() }
        }
      }
    }
  }

  // Installs Stockfish from the AUR in a floating terminal you can watch (it
  // asks for your sudo password there), then notices it once it lands. The
  // terminal launcher returns at once, so this polls until it shows up.
  function installStockfish() {
    if (stockfishPath !== "") return
    installingStockfish = true
    Quickshell.execDetached(["omarchy-launch-floating-terminal-with-presentation", "omarchy-pkg-aur-add stockfish"])
    installPoll.restart()
    installGiveUp.restart()
  }

  function checkStockfish() {
    if (!findFish.running) findFish.running = true
  }

  Timer {
    id: installPoll
    interval: 3000
    repeat: true
    running: root.installingStockfish
    onTriggered: root.checkStockfish()
  }

  // A failed or closed install leaves the button ready to try again.
  Timer {
    id: installGiveUp
    interval: 15 * 60 * 1000
    onTriggered: root.installingStockfish = false
  }

  property int fishRequest: -1
  property bool fishAnswered: false

  // Below 1200 Stockfish scores every move and the bot picks like a person
  // would (Human.mjs); above, it plays at its own limited strength.
  property bool fishHuman: false
  property var fishInfo: null
  function askStockfish(id) {
    fishRequest = id
    fishAnswered = false
    fishHuman = elo < Human.HUMAN_BELOW
    fishInfo = Human.newInfo()
    if (fish.running) fish.running = false
    fish.running = true
    fishTimeout.restart()
  }

  Process {
    id: fish
    command: [root.stockfishPath]
    stdinEnabled: true
    onStarted: fish.write(root.fishHuman ? Human.stockfishCommands(root.moves, root.elo)
      : Chess.stockfishCommands(root.moves, root.elo, root.botBudget()))
    stdout: SplitParser {
      onRead: function(line) {
        if (root.fishAnswered) return
        if (root.fishHuman && line.indexOf("info ") === 0) { Human.readInfo(line, root.fishInfo); return }
        if (line.indexOf("bestmove ") !== 0) return
        root.fishAnswered = true
        fishTimeout.stop()
        var uci = line.split(" ")[1] || ""
        fish.write("quit\n")
        if (root.fishHuman && Chess.isUci(uci)) uci = Human.choose(root.game, root.fishInfo.scores, root.elo, Math.random, root.moves) || uci
        root.botReplied(root.fishRequest, Chess.isUci(uci) ? uci : "")
      }
    }
    onExited: {
      if (!root.fishAnswered && root.fishRequest === root.requestId && root.thinking) {
        root.fishAnswered = true
        root.botReplied(root.fishRequest, "")
      }
    }
  }

  Timer {
    id: fishTimeout
    interval: 10000
    onTriggered: {
      if (root.fishAnswered) return
      root.fishAnswered = true
      fish.running = false
      root.botReplied(root.fishRequest, "")
    }
  }

  // --- Analysis (hints, draw offers, review) -------------------------------
  // Full strength, by Stockfish when installed, otherwise the built-in
  // engine in the worker. Scores: requestBest gives centipawns for the side
  // to move; requestAnalysis gives white's score for every position.
  property int jobSerial: 0
  property var jobs: ({})

  function addJob(done) {
    jobSerial++
    var next = {}
    for (var k in jobs) next[k] = jobs[k]
    next[jobSerial] = done
    jobs = next
    return jobSerial
  }

  function finishJob(id, payload) {
    var done = jobs[id]
    if (!done) return
    var next = {}
    for (var k in jobs) if (Number(k) !== id) next[k] = jobs[k]
    jobs = next
    done(payload)
  }

  function cancelAnalysis() {
    jobs = ({})
    reviewing = false
    hintPending = false
    drawPending = false
    if (analyst.running) analyst.running = false
  }

  function requestBest(list, done) {
    var id = addJob(function(r) { done({ move: String(r.move || ""), score: Number(r.score) || 0 }) })
    if (useStockfish) runAnalyst(id, "best", [list.slice()], 14)
    else worker.sendMessage({ type: "best", id: id, moves: list.slice(), timeMs: 900 })
  }

  function requestAnalysis(list, done) {
    var id = addJob(done)
    if (useStockfish) {
      var positions = []
      for (var k = 0; k <= list.length; k++) positions.push(list.slice(0, k))
      runAnalyst(id, "analyse", positions, 11)
    } else {
      worker.sendMessage({ type: "analyse", id: id, moves: list.slice(), timeMs: 300 })
    }
  }

  // One Stockfish process works through a queue of positions.
  property var analystJob: null

  function runAnalyst(id, kind, positions, depth) {
    if (analyst.running) analyst.running = false
    analystJob = { id: id, kind: kind, positions: positions, depth: depth, index: 0,
      score: 0, evals: [], best: [] }
    analyst.running = true
    analystTimeout.restart()
  }

  function analystNext() {
    var j = analystJob
    var list = j.positions[j.index]
    j.score = 0
    analyst.write("position startpos" + (list.length ? " moves " + list.join(" ") : "") + "\ngo depth " + j.depth + "\n")
  }

  function analystLine(line) {
    var j = analystJob
    if (!j) return
    if (line.indexOf("info ") === 0) {
      var cp = line.match(/ score cp (-?\d+)/)
      var mate = line.match(/ score mate (-?\d+)/)
      if (cp) j.score = Number(cp[1])
      else if (mate) j.score = Number(mate[1]) > 0 ? 100000 - Number(mate[1]) : -100000 - Number(mate[1])
      return
    }
    if (line.indexOf("bestmove ") !== 0) return
    analystTimeout.restart()
    var bm = line.split(" ")[1] || ""
    if (!Chess.isUci(bm)) bm = ""
    if (j.kind === "best") {
      analyst.write("quit\n")
      analystJob = null
      analystTimeout.stop()
      finishJob(j.id, { move: bm, score: j.score })
      return
    }
    // Scores are for the side to move; white moves in even positions.
    j.evals.push(j.index % 2 === 0 ? j.score : -j.score)
    j.best.push(bm)
    j.index++
    if (j.index < j.positions.length) { analystNext(); return }
    analyst.write("quit\n")
    analystJob = null
    analystTimeout.stop()
    finishJob(j.id, { evals: j.evals, best: j.best })
  }

  Process {
    id: analyst
    command: [root.stockfishPath]
    stdinEnabled: true
    onStarted: {
      analyst.write("uci\nsetoption name UCI_LimitStrength value false\nucinewgame\n")
      root.analystNext()
    }
    stdout: SplitParser { onRead: function(line) { root.analystLine(line) } }
  }

  // Stockfish going quiet hands the job to the built-in engine.
  Timer {
    id: analystTimeout
    interval: 15000
    onTriggered: {
      var j = root.analystJob
      root.analystJob = null
      analyst.running = false
      if (!j) return
      var list = j.positions[j.positions.length - 1]
      worker.sendMessage({ type: j.kind, id: j.id, moves: list, timeMs: j.kind === "best" ? 900 : 200 })
    }
  }

  // --- Test support --------------------------------------------------------
  // Counts notifications sent, for tests (they cannot read the daemon).
  property int notifyCount: 0

  function snapshot() {
    return {
      mode: mode, moves: moves, sans: history.sans, result: result, playerColor: playerColor,
      turn: game.turn, playersTurn: playersTurn, thinking: thinking, elo: elo,
      premove: premove ? Chess.squareName(premove.from) + Chess.squareName(premove.to) : "",
      premoves: premoves.map(function(p) { return Chess.squareName(p.from) + Chess.squareName(p.to) }),
      exploring: !!explore,
      exploreMoves: explore ? Interaction.exploreMoves(explore) : [],
      exploreText: exploreText,
      hint: hintMove, hintPending: hintPending, drawPending: drawPending, casual: casual, counted: counted,
      notice: notice, status: statusText, open: open, shown: shown, helpOpen: helpOpen, pinned: pinned, panelOpen: panelOpen,
      historyOpen: historyOpen, soundOn: soundOn, showBest: showBest, bestShown: bestShown, viewPly: viewPly, opening: opening,
      reviewing: reviewing, reviewed: !!review,
      accuracy: review ? review.accuracy : null,
      rating: myRating, ratedGames: ratedGames, lastRatingChange: lastRatingChange,
      pastGames: pastGames.length, pastLatest: pastGames.length ? { outcome: pastGames[0].outcome, result: pastGames[0].result, rated: pastGames[0].rated, moves: pastGames[0].moves.length, reviewed: !!pastGames[0].review } : null,
      timeControl: timeControl,
      clock: clock ? { control: clock.control, turn: clock.turn, paused: clock.paused, w: timeLeft("w"), b: timeLeft("b") } : null,
      annotations: annotations.map(function(a) { return Chess.squareName(a.from) + Chess.squareName(a.to) }),
      notifyCount: notifyCount, stockfish: useStockfish
    }
  }

  function testLoad(text) {
    var list = String(text).split(/[\s,]+/).filter(Chess.isUci)
    newGame("")
    setMoves(list)
  }

  function testSetClock(side, ms) {
    if (!clock || (side !== "w" && side !== "b")) return
    var c = Object.assign({}, clock)
    var t = Date.now()
    // The running side's time counts from `since`; start it afresh.
    if (c.turn && !c.paused && c.turn !== side) { c[c.turn] = Clock.remaining(clock, c.turn, t) }
    if (!c.paused) c.since = t
    c[side] = Math.max(0, ms)
    clock = c
  }

  function testMove(uci) {
    if (!Chess.isUci(uci)) return "bad move"
    if (viewPly >= 0) viewPly = -1
    selected = -1
    clickSquare(Chess.squareIndex(uci.substr(0, 2)))
    clickSquare(Chess.squareIndex(uci.substr(2, 2)))
    if (pendingPromotion) choosePromotion(uci.length > 4 ? uci.charAt(4) : "q")
    if (explore) {
      var tried = Interaction.exploreMoves(explore)
      return tried.length && tried[tried.length - 1] === uci ? "tried" : "ignored"
    }
    return premove ? "premove" : moves.length && moves[moves.length - 1] === uci ? "played" : "ignored"
  }

  // --- Sounds and notifications -------------------------------------------
  function localPath(name) {
    return decodeURIComponent(String(Qt.resolvedUrl(name)).replace(/^file:\/\//, ""))
  }

  function playSound(capture) {
    if (!soundOn) return
    Quickshell.execDetached(["pw-play", localPath(capture ? "sounds/capture.wav" : "sounds/move.wav")])
  }

  function toggleSound() {
    soundOn = !soundOn
    save()
    if (soundOn) playSound(false)
  }

  // Only while the board is hidden, so you know it is your move.
  function notify(headline, body) {
    var args = ["omarchy-notification-send", "-g", "󰡘", headline]
    if (body) args.push(body)
    args.push("--action", strings.t("notify.show"), "omarchy-shell", "io.github.kevinpbaker.chess", "open")
    Quickshell.execDetached(args)
    notifyCount++
  }

  // --- Saving --------------------------------------------------------------
  // The game survives shell restarts. The file is read as untrusted input:
  // moves replay only while legal, numbers are clamped.
  readonly property string stateFile: {
    var stateHome = Quickshell.env("XDG_STATE_HOME")
    if (!stateHome) stateHome = Quickshell.env("HOME") + "/.local/state"
    return stateHome + "/omarchy/io.github.kevinpbaker.chess.json"
  }
  property bool loaded: false

  FileView {
    id: file
    path: root.stateFile
    blockLoading: true
    atomicWrites: true
    printErrors: false
  }

  // Results the moves alone cannot show, kept in the save file.
  readonly property var keptResults: ["resigned", "agreed", "timeout", "timeoutDraw"]

  function save() {
    if (!loaded) return
    // A puzzle is not saved; the game it interrupted is.
    var g = mode !== "game" && stash ? stash : { moves: moves, playerColor: playerColor, result: result, casual: casual, counted: counted, entryId: currentEntryId, clock: clock }
    file.setText(JSON.stringify({
      version: 2,
      moves: g.moves,
      playerColor: g.playerColor,
      result: root.keptResults.indexOf(g.result) >= 0 ? g.result : "",
      clock: g.clock ? Clock.pause(g.clock, Date.now()) : null,
      timeControl: timeControl,
      casual: g.casual,
      counted: g.counted,
      entryId: g.entryId || "",
      elo: elo,
      pinned: pinned,
      open: open && pinned,
      screen: screenName,
      offsetX: offsetX,
      offsetY: offsetY,
      squareSize: squareSize,
      sound: soundOn,
      showBest: showBest,
      panel: panelOpen,
      lichess: lichessAllowed,
      rating: myRating,
      ratedGames: ratedGames
    }) + "\n")
  }

  function load() {
    var data = null
    try {
      var text = file.text()
      if (text && text.length < 65536) data = JSON.parse(text)
    } catch (e) { data = null }
    if (data && typeof data === "object") {
      if (data.playerColor === "w" || data.playerColor === "b") playerColor = data.playerColor
      elo = Chess.clampElo(data.elo === undefined ? 1200 : data.elo)
      pinned = data.pinned === true
      var num = function(v, d) { v = Number(v); return isFinite(v) ? Math.max(0, Math.min(8000, Math.round(v))) : d }
      offsetX = num(data.offsetX, offsetX)
      offsetY = num(data.offsetY, offsetY)
      squareSize = Math.max(minSquare, Math.min(maxSquare, num(data.squareSize, squareSize)))
      if (typeof data.screen === "string" && data.screen.length < 64) screenName = data.screen
      if (data.open === true && pinned) open = true
      soundOn = data.sound === true
      showBest = data.showBest === true
      panelOpen = data.panel !== false
      lichessAllowed = data.lichess === true
      myRating = Math.min(3000, num(data.rating, 0))
      ratedGames = Math.min(100000, num(data.ratedGames, 0))
      casual = data.casual === true
      counted = data.counted === true
      if (typeof data.entryId === "string" && /^[0-9a-z-]{1,40}$/.test(data.entryId)) currentEntryId = data.entryId
      var list = Array.isArray(data.moves) ? data.moves.slice(0, 1000).filter(Chess.isUci) : []
      loaded = true
      result = "playing"
      restoring = true
      setMoves(list)
      restoring = false
      if (keptResults.indexOf(data.result) >= 0) result = data.result
      if (Clock.CONTROLS.indexOf(data.timeControl) >= 0) timeControl = data.timeControl
      clock = Clock.clean(data.clock)
      syncClock()
      // A finished game's saved review comes back with it.
      var entry = currentEntryId ? findPast(currentEntryId) : null
      if (entry && result !== "playing" && entry.moves.join() === moves.join()) review = entry.review
    } else {
      loaded = true
    }
  }

  Component.onCompleted: { loadHistory(); load() }
  Component.onDestruction: { cancelBot(); cancelAnalysis() }

  ShellIpc {
    target: "io.github.kevinpbaker.chess"
    function toggle(): void { root.toggle() }
    function open(): void { root.show() }
    function close(): void { root.hide() }
    function pin(): void { root.togglePin() }
    function newGame(): void { root.newGame("") }
    function review(): void { root.startReview() }
    function panel(): void { root.togglePanel() }
    function copyPgn(): void { root.copyPgn() }
    function history(): void { root.historyOpen = !root.historyOpen; if (root.historyOpen) root.panelOpen = true }
    function openLatest(): void { if (root.pastGames.length) { root.openPast(root.pastGames[0].id); root.historyOpen = false } }
    function hint(): void { root.hint() }
    // Starts the daily puzzle only once it has been allowed on the board.
    function puzzle(): void { root.startPuzzle() }
    function timeControl(id: string): void { root.setTimeControl(id) }

    // --- Test hooks, used by tests/live.test.mjs ---------------------------
    // The state a test checks, as JSON.
    function snapshot(): string { return JSON.stringify(root.snapshot()) }
    // A move as the player would make it: two clicks (a third picks a queen
    // when promoting). While the bot thinks it queues a premove.
    function move(uci: string): string { return root.testMove(uci) }
    function newGameAs(color: string): void { root.newGame(color) }
    function setElo(value: int): void { root.setElo(value) }
    function undo(): void { root.undo() }
    function resign(): void { root.resign() }
    function offerDraw(): void { root.offerDraw() }
    function sound(): void { root.toggleSound() }
    function arrow(from: string, to: string): void { root.annotate(Chess.squareIndex(from), Chess.squareIndex(to)) }
    function view(ply: int): void { root.viewMove(ply) }
    // One click on a square, as the player would (selects a piece).
    function click(square: string): void { root.clickSquare(Chess.squareIndex(square)) }
    // A new game with these moves (space separated) already played.
    function loadGame(list: string): void { root.testLoad(list) }
    // Leaves a past game or puzzle for the game it interrupted.
    function back(): void { if (root.mode === "past") root.leavePast(); else root.leavePuzzle() }
    function setClock(side: string, ms: int): void { root.testSetClock(side, ms) }
    // Trying moves: start from the position shown, or go back to the game.
    function tryMoves(): void { root.startExplore() }
    function leaveTry(): void { root.leaveExplore() }
    function help(): void { root.helpOpen = !root.helpOpen }
    function best(): void { root.toggleBest() }
    function step(delta: int): void { root.viewStep(delta) }
  }

  // Loaded by URL rather than as an implicit type, so a plugin reload picks
  // up edits to Board.qml.
  Loader {
    id: boardLoader
    Component.onCompleted: setSource(Qt.resolvedUrl("Board.qml"), { service: root, strings: strings })
  }
}
