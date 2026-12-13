# Desk Chess

A small chess board that floats in the top right corner of the screen, for a
game against a bot. Bots from 200 to 2500, clocks, premoves,
arrows, game review with an evaluation bar, your estimated rating, past games,
PGN export and the lichess daily puzzle. It follows your Omarchy theme and
language.

![The board, mid-game](preview.png)

## Install

```sh
omarchy plugin add https://github.com/kevinpbaker/omarchy-desk-chess --enable
```

A knight button goes on the right of the bar. Needs Omarchy 4.6 or later.

## Requirements

Nothing beyond Omarchy for play against the built-in bot. Optional:

- `stockfish` (AUR): a stronger, better-calibrated bot and better reviews. The
  board's Install Stockfish button runs `omarchy-pkg-aur-add stockfish` in a
  floating terminal you can see; it asks for your password there. The plugin
  never runs sudo itself.
- `curl`: the daily puzzle (Omarchy ships it).
- `pw-play` (PipeWire): move sounds, which are off by default.
- `node`, `wl-clipboard`, `grim`: only for running the tests.

## Using it

- Bar button: left click shows or hides the board, right click pins it.
- The question-mark button in the board's header opens a short guide to the
  controls; a click anywhere on it closes it.
- Unpinned, the board stays on the workspace it was opened on. Pinned, it
  follows you to every workspace and is restored after a shell restart.
- Drag the header to move it. While you play it never takes the keyboard.
  After a game (or in a past game), click the board and the left and right
  arrow keys step through the moves, Home and End jump to the start and end;
  clicking another window gives the keyboard back.
- Bot rating: 200 to 2500 in steps of 100 (the - and + buttons, or scroll on
  the rating). Without Stockfish, the built-in engine plays every rating and
  tops out near 1500. With Stockfish it plays every rating: from 1400 up held
  to the rating by its calibrated `UCI_Elo` limiter. Below 1400 the bots try to play like
  people at that level (`Human.mjs`): the engine scores every move, and the
  bot picks among them with a tolerance for worse moves that grows as the
  rating drops, favouring moves that look natural (captures, checks,
  development, central pawns, castling, saving an attacked piece) over
  aimless ones, and sometimes not seeing what you threaten at all, which is
  how beginners hang pieces. These lower ratings are approximate.
- Install Stockfish button: opens a floating terminal running
  `omarchy-pkg-aur-add stockfish` (AUR, asks for your password there). The
  plugin picks Stockfish up as soon as it is installed.
- Click or drag pieces. While the bot thinks, the same moves queue premoves,
  up to 10, each starting where the last left the pieces; they play one per
  bot reply, and one that is no longer legal drops the rest. A right click,
  or a click on an empty square, clears them.
- Try moves (the branch button in the side panel): play out a line from the position on the
  board, moving either side, then step back and forth through it or go back
  to the game. The game itself is not changed and carries on (the bot still
  replies, the clock still runs). No engine looks at the line, so it does not
  make a game casual.
- Side panel: opening name, captured pieces and material lead, the move list
  (click a move, or use the arrows, to look back), review, rating and the
  daily puzzle.
- Footer: hint (makes the game casual), take back (casual too), offer a draw
  (the bot accepts only when it is clearly worse), resign, new game as the
  other colour, new game. Abandoning a game in progress and resigning ask for
  a second click. Once a game is over, hint, take back, draw and resign are
  greyed out.
- Draws: stalemate, threefold repetition, fifty-move rule, insufficient
  material, or agreed.
- Review: after a game, each of your moves is scored by how much it lowered
  your chance of winning (inaccuracy 5%, mistake 10%, blunder 20%), with the
  better move shown on the board. The bot's moves are marked too. Review adds
  an evaluation bar beside the board for the move you are looking at, a
  graph of the whole game (click or drag it to jump), and accuracy for both
  sides (lichess's formula). The bullseye button beside the step buttons
  draws an arrow for the engine's best move in whatever position is shown.
  Stockfish when installed, otherwise the built-in engine (rougher).
- Your rating: estimated from rated games (no hints or take-backs, at least
  five moves), with a suggested bot to play next.
- Daily puzzle: fetched from lichess.org only after you allow it once on the
  board (`https://lichess.org/api/puzzle/daily`, 10 s timeout, 256 KB cap,
  validated before use). Your game is kept and comes back when you leave.
- Past games: every finished game is kept (newest 500) in
  `~/.local/share/io.github.kevinpbaker.chess/history.json`. The history button in the
  side panel lists them; open one to step through it or review it (reviews
  are saved with the game), then go back to your game. Games can be deleted
  one at a time or all at once.
- Copy as PGN: puts the game on the board on the clipboard, to paste into
  lichess or chess.com analysis.
- Clocks: the timer button in the footer picks a time control (no clock,
  1+0 up to 30+0); click or scroll it. It applies at once to a game not yet
  started, otherwise to the next one. White's first move starts the clocks;
  they pause while the board is hidden or on another workspace. Running out
  of time loses, unless the other side has no way to mate (draw). With a
  clock the bot thinks faster as its time runs down.
- Arrows and circles: right-drag draws an arrow (bent for knight moves),
  right-click a square for a circle, again to remove; a left click or a
  move clears them. A right click with premoves queued clears them first.
- Move sounds (off by default) and a notification when the bot moves while
  the board is hidden.
- IPC: `omarchy-shell io.github.kevinpbaker.chess toggle|open|close|pin|panel|history|openLatest|copyPgn|newGame|hint|review|puzzle|timeControl <id>`.

## What it touches

- Network: only the lichess.org daily puzzle, and only after you allow it on
  the board. Nothing else leaves your machine.
- Files: your game and settings in
  `~/.local/state/omarchy/io.github.kevinpbaker.chess.json`, finished games in
  `~/.local/share/io.github.kevinpbaker.chess/history.json`. It never changes
  your Omarchy configuration.
- Commands: `stockfish` (the bot and reviews, when installed),
  `omarchy-notification-send` (when the bot moves while the board is hidden),
  `pw-play` (sounds, if turned on), `curl` (the puzzle, if allowed), and the
  Stockfish install described above.
- IPC: besides the commands above, `Service.qml` ends with test hooks
  (`snapshot`, `move`, `loadGame`, `setClock`, …) used by the live tests. Like
  every shell IPC handler they are reachable by programs running as you.

## Remove

```sh
omarchy plugin remove io.github.kevinpbaker.chess
# optional: your saved game, settings and game history
rm -f ~/.local/state/omarchy/io.github.kevinpbaker.chess.json
rm -rf ~/.local/share/io.github.kevinpbaker.chess
```

Stockfish, if you installed it, stays: `omarchy-pkg-remove stockfish` removes it.

## Theming

The card is a popup surface, so it follows the theme's `[popups]` colours,
border, corner radius and font. The board derives its colours from the
theme's foreground, background and accent. A theme's `shell.toml`, or your own
`~/.config/omarchy/shell.toml`, can override any of them:

```toml
[chess]
light-square = "#d4be98"
dark-square  = "accent"
white-piece  = "#f9f9f9"
black-piece  = "#3d3a37"
piece-outline = "#1f1f1f"
highlight    = "accent"
highlight-alpha = 0.4
check        = "urgent"
arrow        = "warning"
```

Without an `arrow` setting, arrows, circles, hints and premoves take whichever
of the theme's warning, urgent and accent colours stands out most from the
squares and pieces, or orange when none stands out enough.

## Credits

Piece artwork: the "cburnett" set by Colin M.L. Burnett, as shipped by lichess
(lichess-org/lila), licensed GPLv2+, BSD or CC BY-SA 3.0; used here under the
GPL. It is embedded, recoloured at load time, in `Pieces.mjs`. The move sounds
were synthesised for this plugin by `sounds/make-sounds.py`. Daily puzzles come from lichess.org's public
API. Translations beyond English were machine-assisted and have not yet been
reviewed by native speakers; corrections are welcome.

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).

## Tests

```sh
tests/run            # unit, translation and live tests
tests/run --unit     # unit and translation tests only (no shell needed)
```

- `tests/chess.test.mjs`: rules, engine, clocks, arrows, review, rating,
  history, PGN, puzzle parsing (node, no shell).
- `tests/i18n.test.mjs`: every catalog in `i18n/` has en.json's keys, the
  same `%N` placeholders, and the plural categories Omarchy's rules need.
- `tests/live.test.mjs`: drives the board in the running shell through the
  IPC test hooks at the end of `Service.qml` (`snapshot`, `move`,
  `loadGame`, `setClock`, …) and fails on any QML warning the plugin logs.
  It takes over the board while it runs and sends real notifications; your
  game, settings, history and clipboard are backed up and put back, then the
  shell restarts. Options: `--only NAME`, `--shots DIR` (screenshots),
  `--no-restart`.
