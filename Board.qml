import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Chess.mjs" as Chess
import "Pieces.mjs" as Pieces
import "Learning.mjs" as Learning
import "Interaction.mjs" as Interaction
import "Clock.mjs" as Clock

// The floating board: a card in the top right corner of the monitor it was
// opened on. The layer surface covers the whole screen (below the bar) but
// only the card takes input, so the card can be dragged inside a surface that
// never moves: moving the surface itself makes the drag jitter, because each
// pointer event is relative to a position the compositor has not applied yet.
// It takes no keyboard focus, so typing keeps going to the window you are
// working in. Unpinned it lives on the workspace
// it was opened on; pinned it stays with you on every workspace.
PanelWindow {
  id: window

  property var service: null
  property var strings: null
  readonly property var s: service

  readonly property int squareSize: s.squareSize
  readonly property int boardSize: squareSize * 8
  readonly property int pad: Style.spacing.popupPadding
  readonly property int gap: s.panelGap
  readonly property int panelWidth: s.panelWidth
  // The evaluation bar shows beside the board once a game is reviewed.
  readonly property int evalBarWidth: Style.space(24)
  readonly property bool showEvalBar: !!s.review && !s.exploring
  readonly property int contentWidth: (showEvalBar ? evalBarWidth + gap : 0) + boardSize + (s.panelOpen ? gap + panelWidth : 0)

  screen: {
    var screens = Quickshell.screens
    for (var i = 0; i < screens.length; i++) if (screens[i].name === s.screenName) return screens[i]
    return screens.length ? screens[0] : null
  }
  visible: s.shown
  color: "transparent"
  anchors { top: true; right: true; bottom: true; left: true }
  // Stays below the bar and takes none of the screen for itself.
  exclusiveZone: 0
  mask: Region { item: card }
  WlrLayershell.namespace: "io.github.kevinpbaker.chess"
  WlrLayershell.layer: WlrLayer.Top
  // While playing, the board never takes the keyboard, so typing stays with
  // your work. Once a game is over (or a past game is open) a click on the
  // board gives it the keyboard for the arrow keys; clicking any other
  // window takes it back.
  readonly property bool wantsKeys: s.gameOver || s.mode === "past" || s.exploring
  WlrLayershell.keyboardFocus: wantsKeys ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

  // Theme colours. Everything follows the current Omarchy theme live: the
  // card is a popup surface (popups.* in the theme's shell.toml), and the
  // board derives from foreground, background and accent. A theme, or the
  // user's ~/.config/omarchy/shell.toml, can set any of these in a [chess]
  // section (a hex colour or a role name such as accent), each with an
  // optional -alpha companion:
  //   light-square, dark-square, white-piece, black-piece, piece-outline,
  //   highlight, check, arrow
  readonly property color fg: Commons.Color.popups.text
  readonly property color bg: Commons.Color.popups.background
  readonly property color accent: Commons.Color.accent
  readonly property bool darkTheme: Util.luminance(bg) < Util.luminance(fg)
  readonly property color lightInk: darkTheme ? fg : bg
  readonly property color darkInk: darkTheme ? bg : fg
  // Two square tints from the theme; whichever is brighter is the light one.
  readonly property color squareA: Util.mix(bg, fg, 0.55)
  readonly property color squareB: Util.mix(bg, accent, 0.50)
  readonly property bool aIsLighter: Util.luminance(squareA) >= Util.luminance(squareB)
  readonly property color lightSquare: themed("light-square", aIsLighter ? squareA : squareB, 1.0)
  readonly property color darkSquare: themed("dark-square", aIsLighter ? squareB : squareA, 1.0)
  // Pieces default to the classic look (white and charcoal with dark
  // outlines), which reads on any board; a theme can still recolour them.
  readonly property color whitePiece: themed("white-piece", "#f9f9f9", 1.0)
  readonly property color blackPiece: themed("black-piece", "#3d3a37", 1.0)
  readonly property color pieceOutline: themed("piece-outline", "#1f1f1f", 1.0)
  readonly property var pieceColors: ({
    whiteBody: hex(whitePiece),
    whiteOutline: hex(pieceOutline),
    blackBody: hex(blackPiece),
    blackOutline: hex(pieceOutline),
    blackDetail: hex(Util.mix(whitePiece, blackPiece, 0.45))
  })

  function hex(c) {
    function part(v) { var h = Math.round(Math.max(0, Math.min(1, v)) * 255).toString(16); return h.length < 2 ? "0" + h : h }
    return "#" + part(c.r) + part(c.g) + part(c.b)
  }
  // The selection ring and last-move tint use the accent, unless it is too
  // close to the squares to see (grey accents); then the theme's text colour.
  readonly property color pointer: Math.min(apart(accent, lightSquare), apart(accent, darkSquare)) >= 0.1 ? accent : fg
  readonly property color highlight: themed("highlight", pointer, 0.38)
  readonly property color checkGlow: themed("check", Commons.Color.urgent, 0.55)

  // Arrows, circles, hints and premoves must stand out from both kinds of
  // square and from the pieces they cross. Of the theme's own signal
  // colours (warning, urgent, accent), the one furthest from all four in
  // OKLab, a perceptual colour space, is used; when none is far enough
  // (greyscale or single-hue themes), a classic orange. A theme can set it
  // outright with [chess] arrow.
  function oklab(c) {
    function lin(v) { return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4) }
    var r = lin(c.r), g = lin(c.g), b = lin(c.b)
    var l = Math.cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
    var m = Math.cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
    var t = Math.cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
    return [0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * t,
            1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * t,
            0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * t]
  }
  function apart(a, b) {
    var x = oklab(a), y = oklab(b)
    return Math.sqrt(Math.pow(x[0] - y[0], 2) + Math.pow(x[1] - y[1], 2) + Math.pow(x[2] - y[2], 2))
  }
  function standsOut(c) {
    return Math.min(apart(c, lightSquare), apart(c, darkSquare), apart(c, whitePiece), apart(c, blackPiece))
  }
  readonly property color pickedMarker: {
    var options = [Commons.Color.warning, Commons.Color.urgent, accent]
    var best = options[0]
    for (var i = 1; i < options.length; i++) if (standsOut(options[i]) > standsOut(best)) best = options[i]
    var orange = Qt.color("#f08c1c")
    return standsOut(best) >= 0.2 || standsOut(best) >= standsOut(orange) ? best : orange
  }
  readonly property color marker: themed("arrow", pickedMarker, 1.0)

  function themed(key, fallback, alpha) {
    // Reading shellValues makes this re-run when the theme changes.
    var values = Commons.Color.shellValues
    return Commons.Color.composed("chess." + key, "chess." + key + "-alpha", fallback, alpha)
  }


  component PieceImage: Image {
    property string piece: ""
    source: piece ? "data:image/svg+xml;base64," + Qt.btoa(Pieces.pieceSvg(piece, window.pieceColors)) : ""
    sourceSize.width: Math.ceil(width * window.devicePixelRatio)
    sourceSize.height: Math.ceil(height * window.devicePixelRatio)
    fillMode: Image.PreserveAspectFit
    smooth: true
    mipmap: true
    asynchronous: false
  }
  readonly property bool flipped: s.playerColor === "b"

  component PlainText: Text {
    textFormat: Text.PlainText
    color: window.fg
    font.family: Style.font.family
    font.pixelSize: Style.font.body
  }

  // Omarchy's Button looks the same when disabled, so fade it.
  component IconButton: Button {
    fontSize: Style.font.icon
    horizontalPadding: Style.spacing.sm
    verticalPadding: Style.spacing.xs
    opacity: enabled ? 1 : 0.4
  }

  component SmallButton: Button {
    bordered: true
    fontSize: Style.font.caption
    horizontalPadding: Style.spacing.md
    verticalPadding: Style.spacing.xs
    opacity: enabled ? 1 : 0.4
  }

  // Captured pieces in a tight row, with the material lead.
  component Captures: Row {
    id: captures
    property var pieces: []
    property int lead: 0
    // Overlap a quarter of a piece, more when the row would not fit the
    // panel (up to all 15 pieces plus the lead).
    readonly property real pieceSize: Style.space(20)
    readonly property real room: window.panelWidth - (lead > 0 ? leadText.implicitWidth : 0)
    readonly property int gaps: pieces.length - 1 + (lead > 0 ? 1 : 0)
    spacing: gaps > 0
      ? Math.min(-Math.round(pieceSize * 0.25), (room - pieceSize * pieces.length) / gaps)
      : 0
    height: pieceSize
    Repeater {
      model: captures.pieces
      delegate: PieceImage { piece: modelData; width: Style.space(20); height: width }
    }
    PlainText {
      id: leadText
      visible: captures.lead > 0
      leftPadding: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      text: "+" + Commons.I18n.formatNumber(captures.lead)
      font.pixelSize: Style.font.caption
      opacity: 0.8
    }
  }

  // Two-step buttons: the first click arms, a second within 3 s confirms.
  property string arming: ""
  Timer { id: armTimer; interval: 3000; onTriggered: window.arming = "" }
  function confirmOr(action, needed, run) {
    if (!needed || arming === action) { arming = ""; armTimer.stop(); run(); return }
    arming = action
    armTimer.restart()
  }
  readonly property bool gameInProgress: s.mode === "game" && s.result === "playing" && s.moves.length > 0

  readonly property var markColors: ({
    blunder: Commons.Color.urgent,
    mistake: Commons.Color.warning,
    inaccuracy: Util.mix(window.fg, Commons.Color.warning, 0.5)
  })
  readonly property var markGlyphs: ({ blunder: "??", mistake: "?", inaccuracy: "?!" })

  BorderSurface {
    id: card
    // offsetX is the gap to the right edge, offsetY to the top.
    x: Math.max(0, Math.min(window.width - width, window.width - width - s.offsetX))
    y: Math.max(0, Math.min(window.height - height, s.offsetY))
    width: column.implicitWidth + window.pad * 2 + Commons.Border.left(borderSpec) + Commons.Border.right(borderSpec)
    height: column.implicitHeight + window.pad * 2 + Commons.Border.top(borderSpec) + Commons.Border.bottom(borderSpec)
    radius: Style.cornerRadius
    color: window.bg
    borderSpec: Commons.Border.localOrSurfaceSpec("popups", "border", Commons.Color.popups.border, Commons.Color.popups.border, Math.max(1, Style.space(2)))
    padding: window.pad

    opacity: window.visible ? 1 : 0
    scale: window.visible ? 1 : 0.97
    Behavior on opacity { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
    Behavior on scale {
      NumberAnimation { duration: Style.duration(180); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut }
    }

    // Arrow keys step through the game: left and right a move at a time,
    // Home to the start, End back to the end.
    Item {
      id: keys
      focus: true
      Keys.onPressed: function(event) {
        if (!window.wantsKeys || (s.moves.length === 0 && !s.exploring)) return
        var key = Util.readingKey ? Util.readingKey(event) : event.key
        if (key === Qt.Key_Left) s.viewStep(-1)
        else if (key === Qt.Key_Right) s.viewStep(1)
        else if (event.key === Qt.Key_Home) s.viewMove(0)
        else if (event.key === Qt.Key_End) s.viewMove(-1)
        else return
        event.accepted = true
      }
    }

    // Resize grip. The right and top edges stay put, so it lives in the
    // bottom-left corner and the board grows down and to the left. Only the
    // square size changes, so the board can never go out of proportion.
    Item {
      id: grip
      width: window.pad + Style.space(4)
      height: width
      anchors.left: parent.left
      anchors.bottom: parent.bottom
      z: 5

      Rectangle {
        x: Style.space(4); y: parent.height - Style.space(4) - height
        width: Math.max(2, Style.space(2)); height: Style.space(9)
        color: Util.alpha(window.fg, gripArea.containsMouse || gripArea.pressed ? 0.8 : 0.35)
      }
      Rectangle {
        x: Style.space(4); y: parent.height - Style.space(4) - height
        width: Style.space(9); height: Math.max(2, Style.space(2))
        color: Util.alpha(window.fg, gripArea.containsMouse || gripArea.pressed ? 0.8 : 0.35)
      }

      MouseArea {
        id: gripArea
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.SizeBDiagCursor
        property point pressPoint: Qt.point(0, 0)
        property int startSquare: 0
        onPressed: function(mouse) {
          pressPoint = mapToItem(window.contentItem, mouse.x, mouse.y)
          startSquare = s.squareSize
        }
        onPositionChanged: function(mouse) {
          if (!pressed) return
          var p = mapToItem(window.contentItem, mouse.x, mouse.y)
          // Left and down both grow it; take the larger pull.
          var grow = Math.max(pressPoint.x - p.x, p.y - pressPoint.y)
          var chrome = card.height - window.boardSize
          var fit = Math.floor(Math.min(window.width - s.offsetX - (card.width - window.boardSize),
                                        window.height - s.offsetY - chrome) / 8)
          var size = Math.round((startSquare * 8 + grow) / 8)
          s.squareSize = Math.max(s.minSquare, Math.min(s.maxSquare, fit, size))
        }
        onReleased: s.save()
      }
    }

    // How to use the board, over everything below the header. The header
    // stays usable; a click anywhere on the overlay closes it.
    Rectangle {
      id: helpOverlay
      visible: s.helpOpen
      z: 30
      x: column.x
      y: column.y + headerBar.height + column.spacing
      width: window.contentWidth
      height: column.height - headerBar.height - column.spacing
      color: Util.alpha(window.bg, 0.97)
      radius: Style.cornerRadius

      MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: s.helpOpen = false
        onWheel: function(wheel) { wheel.accepted = false }
      }

      Flickable {
        id: helpFlick
        anchors.fill: parent
        anchors.margins: Style.spacing.md
        contentHeight: helpColumn.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height

        // A click on the text closes too; a drag still scrolls.
        MouseArea {
          width: helpFlick.width
          height: Math.max(helpFlick.height, helpFlick.contentHeight)
          acceptedButtons: Qt.LeftButton | Qt.RightButton
          onClicked: s.helpOpen = false
        }

        Column {
          id: helpColumn
          width: helpFlick.width - (helpFlick.interactive ? Style.space(10) : 0)
          spacing: Style.spacing.md

          PlainText {
            text: strings.t("help.title")
            font.bold: true
            font.pixelSize: Style.font.title
            color: window.accent
          }
          Flow {
            width: parent.width
            spacing: Style.spacing.lg
            Repeater {
              model: ["moving", "premoves", "arrows", "try", "review", "clock", "window"]
              delegate: Column {
                // Two columns when there is room for them.
                width: helpColumn.width >= Style.space(560) ? (helpColumn.width - Style.spacing.lg) / 2 : helpColumn.width
                spacing: Style.spacing.xs
                PlainText {
                  width: parent.width
                  wrapMode: Text.WordWrap
                  text: strings.t("help." + modelData + ".title")
                  font.bold: true
                  font.pixelSize: Style.font.subtitle
                }
                PlainText {
                  width: parent.width
                  wrapMode: Text.WordWrap
                  text: strings.t("help." + modelData + ".body")
                  font.pixelSize: Style.font.body
                  lineHeight: 1.2
                }
              }
            }
          }
          PlainText {
            width: parent.width
            wrapMode: Text.WordWrap
            text: strings.t("help.close")
            font.pixelSize: Style.font.bodySmall
            opacity: 0.7
          }
        }
      }

      // Where you are in the text, when it is longer than the board.
      Rectangle {
        visible: helpFlick.interactive
        anchors.right: parent.right
        anchors.rightMargin: Style.space(3)
        y: helpFlick.y + helpFlick.visibleArea.yPosition * helpFlick.height
        width: Math.max(3, Style.space(4))
        height: Math.max(Style.space(20), helpFlick.visibleArea.heightRatio * helpFlick.height)
        radius: width / 2
        color: Util.alpha(window.fg, 0.4)
      }
    }

    Column {
      id: column
      x: card.contentLeftInset
      y: card.contentTopInset
      spacing: Style.spacing.md

      // Header: drag handle, rating, and the window buttons.
      // (The resize grip sits in the card's bottom-left corner.)
      Item {
        id: headerBar
        width: window.contentWidth
        height: Math.max(header.implicitHeight, windowButtons.implicitHeight)

        MouseArea {
          id: dragArea
          anchors.fill: parent
          cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
          // Measured in the surface's own coordinates, which stay put.
          property point pressPoint: Qt.point(0, 0)
          property int startX: 0
          property int startY: 0
          onPressed: function(mouse) {
            pressPoint = mapToItem(window.contentItem, mouse.x, mouse.y)
            startX = s.offsetX
            startY = s.offsetY
          }
          onPositionChanged: function(mouse) {
            if (!pressed) return
            var p = mapToItem(window.contentItem, mouse.x, mouse.y)
            var maxX = Math.max(0, window.width - card.width)
            var maxY = Math.max(0, window.height - card.height)
            // Moving right shrinks the gap to the right edge.
            s.offsetX = Math.max(0, Math.min(maxX, Math.round(startX - (p.x - pressPoint.x))))
            s.offsetY = Math.max(0, Math.min(maxY, Math.round(startY + (p.y - pressPoint.y))))
          }
          onReleased: s.save()
        }

        Row {
          id: header
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.spacing.sm

          PlainText {
            anchors.verticalCenter: parent.verticalCenter
            text: s.mode === "puzzle" ? "󰐱" : s.mode === "past" ? "󰋚" : "󰡘"
            color: window.accent
            font.pixelSize: Style.font.iconLarge
          }
          IconButton {
            visible: s.mode === "game"
            anchors.verticalCenter: parent.verticalCenter
            text: "󰍴"
            enabled: s.elo > Chess.MIN_ELO
            tooltipText: strings.t("rating.lower")
            onClicked: s.setElo(s.elo - Chess.ELO_STEP)
          }
          PlainText {
            anchors.verticalCenter: parent.verticalCenter
            width: s.mode === "game" ? Math.max(implicitWidth, Style.space(64)) : implicitWidth
            horizontalAlignment: Text.AlignHCenter
            text: s.mode === "puzzle"
              ? (s.puzzle && s.puzzle.rating ? strings.t("puzzle.titleRated").arg(Commons.I18n.formatNumber(s.puzzle.rating)) : strings.t("puzzle.title"))
              : s.mode === "past" ? strings.t("past.header")
              : strings.t("rating.label").arg(Commons.I18n.formatNumber(s.elo))
            font.bold: true
            WheelHandler {
              enabled: s.mode === "game"
              onWheel: function(event) { s.setElo(s.elo + (event.angleDelta.y > 0 ? 1 : -1) * Chess.ELO_STEP) }
            }
          }
          IconButton {
            visible: s.mode === "game"
            anchors.verticalCenter: parent.verticalCenter
            text: "󰐕"
            enabled: s.elo < Chess.MAX_ELO
            tooltipText: strings.t("rating.higher")
            onClicked: s.setElo(s.elo + Chess.ELO_STEP)
          }
        }

        Row {
          id: windowButtons
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.spacing.xs

          IconButton {
            text: "󰘥"
            selected: s.helpOpen
            tooltipText: strings.t("help.open")
            onClicked: s.helpOpen = !s.helpOpen
          }
          IconButton {
            text: "󰛾"
            selected: s.panelOpen
            tooltipText: s.panelOpen ? strings.t("panel.hide") : strings.t("panel.show")
            onClicked: s.togglePanel()
          }
          IconButton {
            text: s.soundOn ? "󰕾" : "󰖁"
            selected: s.soundOn
            tooltipText: s.soundOn ? strings.t("sound.off") : strings.t("sound.on")
            onClicked: s.toggleSound()
          }
          IconButton {
            text: s.pinned ? "󰐃" : "󰤱"
            selected: s.pinned
            tooltipText: s.pinned ? strings.t("pin.unpin") : strings.t("pin.pin")
            onClicked: s.togglePin()
          }
          IconButton {
            text: "󰅖"
            tooltipText: strings.t("close")
            onClicked: s.hide()
          }
        }
      }

      // Clocks, when the game is timed: the bot's on the left, yours on the
      // right, the running one lit.
      Item {
        visible: !!s.clock && s.mode === "game"
        width: window.contentWidth
        height: visible ? clockRow.implicitHeight : 0

        Row {
          id: clockRow
          x: window.showEvalBar ? window.evalBarWidth + window.gap : 0
          width: window.boardSize
          spacing: Style.spacing.sm
          layoutDirection: Qt.LeftToRight

          Repeater {
            model: [s.playerColor === "w" ? "b" : "w", s.playerColor]
            delegate: Rectangle {
              id: clockPill
              readonly property string side: modelData
              readonly property bool mine: side === s.playerColor
              readonly property real remaining: s.timeLeft(side)
              readonly property bool running: !!s.clock && s.clock.turn === side && s.result === "playing"
              readonly property bool low: remaining < 20000
              width: (clockRow.width - clockRow.spacing) / 2
              height: clockText.implicitHeight + Style.spacing.xs * 2
              radius: Style.space(4)
              color: running ? (low ? Commons.Color.urgent : window.accent) : Util.alpha(window.fg, 0.08)

              PlainText {
                anchors.left: parent.left
                anchors.leftMargin: Style.spacing.sm
                anchors.verticalCenter: parent.verticalCenter
                text: clockPill.mine ? strings.t("clock.you") : strings.t("clock.bot")
                font.pixelSize: Style.font.caption
                color: clockPill.running ? window.bg : window.fg
                opacity: 0.8
              }
              PlainText {
                id: clockText
                anchors.right: parent.right
                anchors.rightMargin: Style.spacing.sm
                anchors.verticalCenter: parent.verticalCenter
                text: Clock.format(clockPill.remaining)
                font.bold: true
                font.features: { "tnum": 1 }
                color: clockPill.running ? window.bg : clockPill.low ? Commons.Color.urgent : window.fg
              }
            }
          }
        }
      }

      Row {
        spacing: window.gap

        // Evaluation bar: white's share grows from white's side of the board.
        Item {
          id: evalBar
          visible: window.showEvalBar
          width: window.evalBarWidth
          height: window.boardSize
          readonly property real cp: s.evalAt(s.shownPly)
          readonly property real whiteShare: Math.max(0.04, Math.min(0.96, Learning.winPercent(cp) / 100))
          readonly property bool whiteAhead: cp >= 0

          Rectangle {
            anchors.fill: parent
            radius: Style.space(3)
            color: window.blackPiece
            clip: true
            // An edge, so the white share does not melt into light themes.
            border.color: Util.alpha(window.fg, 0.55)
            border.width: Math.max(1, Style.space(1))

            Rectangle {
              width: parent.width
              height: parent.height * evalBar.whiteShare
              // White at the bottom unless the board is turned round.
              y: window.flipped ? 0 : parent.height - height
              color: window.whitePiece
              Behavior on height { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
            }
            Rectangle {
              width: parent.width
              height: 1
              y: parent.height / 2
              color: Util.alpha(Commons.Color.urgent, 0.6)
            }
          }

          // The number sits at the end of the side that is ahead.
          PlainText {
            anchors.horizontalCenter: parent.horizontalCenter
            y: (evalBar.whiteAhead !== window.flipped) ? parent.height - height - Style.space(3) : Style.space(3)
            text: s.evalText(s.shownPly).replace(/^[+-]/, "")
            font.pixelSize: Math.max(8, Style.font.caption - 2)
            font.bold: true
            color: evalBar.whiteAhead ? window.blackPiece : window.whitePiece
          }

          HoverHandler { id: evalHover }
          PanelToolTip {
            visible: evalHover.hovered
            text: strings.t("review.evalTip").arg(s.evalText(s.shownPly))
          }
        }

        // The board.
        Item {
          id: boardItem
          width: window.boardSize
          height: window.boardSize
          LayoutMirroring.enabled: false
          LayoutMirroring.childrenInherit: true

          // The game as it stands now (not looking back, not trying moves).
          readonly property bool current: s.viewPly < 0 && !s.exploring
          // The pieces can be moved: the game now, or a line being tried.
          readonly property bool live: current || s.exploring
          readonly property var shown: s.shownState
          // Queued premoves show their pieces where they will land.
          readonly property var pieces: current && s.premoves.length ? s.premoveBoard : shown.board
          readonly property var premoveSquares: {
            var out = []
            if (current) for (var i = 0; i < s.premoves.length; i++) out.push(s.premoves[i].from, s.premoves[i].to)
            return out
          }
          readonly property var targets: live && s.selected >= 0 ? s.targetsFrom(s.selected) : []
          readonly property int lastFrom: s.shownLastMove ? Chess.squareIndex(s.shownLastMove.substr(0, 2)) : -1
          readonly property int lastTo: s.shownLastMove ? Chess.squareIndex(s.shownLastMove.substr(2, 2)) : -1
          readonly property int checkedKing: s.shownCheck ? shown.board.indexOf(shown.turn === "w" ? "K" : "k") : -1
          readonly property int hintFrom: current && s.hintMove ? Chess.squareIndex(s.hintMove.substr(0, 2)) : -1
          readonly property int hintTo: current && s.hintMove ? Chess.squareIndex(s.hintMove.substr(2, 2)) : -1
          // When looking back at a reviewed mistake, where the better move went.
          readonly property var shownMark: s.viewPly > 0 && !s.exploring ? s.markFor(s.viewPly - 1) : null
          readonly property int betterFrom: shownMark ? Chess.squareIndex(shownMark.best.substr(0, 2)) : -1
          readonly property int betterTo: shownMark ? Chess.squareIndex(shownMark.best.substr(2, 2)) : -1

          // An arrow being drawn with the right button.
          property int arrowFrom: -1
          property int arrowTo: -1

          // Drag and drop state; a press that never moves far is a click.
          property int dragFrom: -1
          property bool dragging: false
          property int hoverSquare: -1
          property point dragPos: Qt.point(0, 0)

          // A move sliding into place.
          property int flyFrom: -1
          property int flyTo: -1
          property string flyPiece: ""
          property real flyProgress: 1
          readonly property bool flying: flyAnimation.running

          Connections {
            target: s
            function onAnimSerialChanged() {
              var uci = s.animMove
              if (!uci || !boardItem.current) return
              boardItem.flyFrom = Chess.squareIndex(uci.substr(0, 2))
              boardItem.flyTo = Chess.squareIndex(uci.substr(2, 2))
              boardItem.flyPiece = s.game.board[boardItem.flyTo]
              flyAnimation.restart()
            }
          }
          NumberAnimation {
            id: flyAnimation
            target: boardItem
            property: "flyProgress"
            from: 0
            to: 1
            duration: Style.duration(140)
            easing.type: Easing.OutCubic
          }

          function squareAt(x, y) {
            if (x < 0 || y < 0 || x >= width || y >= height) return -1
            var visual = Math.floor(y / window.squareSize) * 8 + Math.floor(x / window.squareSize)
            return window.flipped ? 63 - visual : visual
          }
          function squarePos(sq) {
            var visual = window.flipped ? 63 - sq : sq
            return Qt.point((visual % 8) * window.squareSize, Math.floor(visual / 8) * window.squareSize)
          }

          Grid {
            columns: 8
            Repeater {
              model: 64
              delegate: Rectangle {
                id: cell
                // Visual position to board square, turning it round for black.
                readonly property int sq: window.flipped ? 63 - index : index
                readonly property int row: Math.floor(sq / 8)
                readonly property int file: sq % 8
                readonly property string piece: boardItem.pieces[sq] || ""
                readonly property bool isTarget: boardItem.targets.indexOf(sq) >= 0
                width: window.squareSize
                height: window.squareSize
                color: (row + file) % 2 === 0 ? window.lightSquare : window.darkSquare

                Rectangle {
                  anchors.fill: parent
                  visible: cell.sq === boardItem.lastFrom || cell.sq === boardItem.lastTo
                  color: window.highlight
                }
                Rectangle {
                  anchors.fill: parent
                  visible: boardItem.premoveSquares.indexOf(cell.sq) >= 0
                  color: Util.alpha(window.marker, 0.45)
                }
                Rectangle {
                  anchors.centerIn: parent
                  width: parent.width * 0.9
                  height: width
                  radius: width / 2
                  visible: cell.sq === boardItem.checkedKing
                  color: window.checkGlow
                }
                Rectangle {
                  anchors.fill: parent
                  visible: cell.sq === s.selected && boardItem.live
                  color: "transparent"
                  border.color: window.pointer
                  border.width: Math.max(2, Style.space(3))
                }
                // Hint, or the better move in a review.
                Rectangle {
                  anchors.fill: parent
                  anchors.margins: Style.space(2)
                  radius: Style.space(4)
                  visible: cell.sq === boardItem.hintFrom || cell.sq === boardItem.hintTo
                    || cell.sq === boardItem.betterFrom || cell.sq === boardItem.betterTo
                  color: "transparent"
                  border.color: boardItem.shownMark ? window.accent : window.marker
                  border.width: Math.max(2, Style.space(3))
                }

                // The square a dragged piece would land on.
                Rectangle {
                  anchors.fill: parent
                  visible: boardItem.dragging && cell.sq === boardItem.hoverSquare && cell.sq !== boardItem.dragFrom
                  color: "transparent"
                  border.color: cell.isTarget ? window.accent : Util.alpha(window.fg, 0.35)
                  border.width: Math.max(2, Style.space(3))
                }

                PieceImage {
                  anchors.fill: parent
                  visible: !!cell.piece && !(boardItem.flying && cell.sq === boardItem.flyTo)
                  // While dragged, the piece travels with the pointer instead.
                  opacity: boardItem.dragging && cell.sq === boardItem.dragFrom ? 0.25 : 1
                  piece: cell.piece
                }

                // Legal move markers: a dot on empty squares, a ring on captures.
                Rectangle {
                  anchors.centerIn: parent
                  visible: cell.isTarget
                  width: cell.piece ? parent.width * 0.92 : parent.width * 0.3
                  height: width
                  radius: width / 2
                  color: cell.piece ? "transparent" : Util.alpha(window.darkInk, 0.35)
                  border.color: Util.alpha(window.darkInk, 0.45)
                  border.width: cell.piece ? Math.max(2, Style.space(3)) : 0
                }

                PlainText {
                  visible: cell.file === (window.flipped ? 7 : 0)
                  anchors { left: parent.left; top: parent.top; leftMargin: 2; topMargin: 1 }
                  text: String(8 - cell.row)
                  font.pixelSize: Style.font.caption
                  color: Util.alpha((cell.row + cell.file) % 2 === 0 ? window.darkInk : window.lightInk, 0.7)
                }
                PlainText {
                  visible: cell.row === (window.flipped ? 0 : 7)
                  anchors { right: parent.right; bottom: parent.bottom; rightMargin: 2; bottomMargin: 0 }
                  text: "abcdefgh"[cell.file]
                  font.pixelSize: Style.font.caption
                  color: Util.alpha((cell.row + cell.file) % 2 === 0 ? window.darkInk : window.lightInk, 0.7)
                }
              }
            }
          }

          // Arrows and circles, drawn over the squares and under moving pieces.
          Canvas {
            id: arrowLayer
            anchors.fill: parent
            z: 8
            readonly property var preview: boardItem.arrowFrom >= 0 && boardItem.arrowTo >= 0
              && boardItem.arrowTo !== boardItem.arrowFrom ? [{ from: boardItem.arrowFrom, to: boardItem.arrowTo }] : []

            function centre(p) {
              var f = window.flipped ? 7 - p[0] : p[0]
              var r = window.flipped ? 7 - p[1] : p[1]
              return { x: (f + 0.5) * window.squareSize, y: (r + 0.5) * window.squareSize }
            }

            onPaint: {
              var ctx = getContext("2d")
              ctx.reset()
              var q = window.squareSize
              var list = s.annotations.concat(preview)
              var best = s.bestShown
              if (!list.length && !best) return
              // The engine's best move, under your own arrows: thinner, in
              // the selection colour so it never looks like one of yours.
              if (best) {
                var bp = Interaction.arrowPath(Chess.squareIndex(best.substr(0, 2)), Chess.squareIndex(best.substr(2, 2))).map(centre)
                var bn = bp.length, bt = bp[bn - 1], bv = bp[bn - 2]
                var bl = Math.sqrt(Math.pow(bt.x - bv.x, 2) + Math.pow(bt.y - bv.y, 2))
                var bdx = (bt.x - bv.x) / bl, bdy = (bt.y - bv.y) / bl
                var bh = q * 0.36, bw = q * 0.2
                var bbx = bt.x - bdx * bh, bby = bt.y - bdy * bh
                var bsx = bp[1].x - bp[0].x, bsy = bp[1].y - bp[0].y
                var bsl = Math.sqrt(bsx * bsx + bsy * bsy)
                ctx.globalAlpha = 0.7
                ctx.strokeStyle = window.hex(window.pointer)
                ctx.fillStyle = window.hex(window.pointer)
                ctx.lineWidth = q * 0.12
                ctx.lineCap = "butt"
                ctx.lineJoin = "miter"
                ctx.beginPath()
                ctx.moveTo(bp[0].x + bsx / bsl * q * 0.2, bp[0].y + bsy / bsl * q * 0.2)
                for (var bk = 1; bk < bn - 1; bk++) ctx.lineTo(bp[bk].x, bp[bk].y)
                ctx.lineTo(bbx, bby)
                ctx.stroke()
                ctx.beginPath()
                ctx.moveTo(bt.x, bt.y)
                ctx.lineTo(bbx - bdy * bw, bby + bdx * bw)
                ctx.lineTo(bbx + bdy * bw, bby - bdx * bw)
                ctx.closePath()
                ctx.fill()
              }
              ctx.globalAlpha = 0.8
              ctx.fillStyle = window.hex(window.marker)
              ctx.strokeStyle = window.hex(window.marker)
              for (var i = 0; i < list.length; i++) {
                var a = list[i]
                if (a.from === a.to) {
                  var c = centre([a.from % 8, Math.floor(a.from / 8)])
                  ctx.lineWidth = q * 0.08
                  ctx.beginPath()
                  ctx.arc(c.x, c.y, q * 0.44, 0, Math.PI * 2)
                  ctx.stroke()
                  continue
                }
                var pts = Interaction.arrowPath(a.from, a.to).map(centre)
                var n = pts.length
                var tip = pts[n - 1], prev = pts[n - 2]
                var len = Math.sqrt(Math.pow(tip.x - prev.x, 2) + Math.pow(tip.y - prev.y, 2))
                var dx = (tip.x - prev.x) / len, dy = (tip.y - prev.y) / len
                var head = q * 0.42, half = q * 0.26
                var baseX = tip.x - dx * head, baseY = tip.y - dy * head
                // The shaft starts a little off the first square's centre.
                var sx = pts[1].x - pts[0].x, sy = pts[1].y - pts[0].y
                var sl = Math.sqrt(sx * sx + sy * sy)
                ctx.lineWidth = q * 0.18
                ctx.lineCap = "butt"
                ctx.lineJoin = "miter"
                ctx.beginPath()
                ctx.moveTo(pts[0].x + sx / sl * q * 0.2, pts[0].y + sy / sl * q * 0.2)
                for (var k = 1; k < n - 1; k++) ctx.lineTo(pts[k].x, pts[k].y)
                ctx.lineTo(baseX, baseY)
                ctx.stroke()
                ctx.beginPath()
                ctx.moveTo(tip.x, tip.y)
                ctx.lineTo(baseX - dy * half, baseY + dx * half)
                ctx.lineTo(baseX + dy * half, baseY - dx * half)
                ctx.closePath()
                ctx.fill()
              }
            }

            onPreviewChanged: requestPaint()
            onWidthChanged: requestPaint()
            Connections {
              target: window
              function onMarkerChanged() { arrowLayer.requestPaint() }
              function onPointerChanged() { arrowLayer.requestPaint() }
            }
            Connections {
              target: s
              function onAnnotationsChanged() { arrowLayer.requestPaint() }
              function onBestShownChanged() { arrowLayer.requestPaint() }
              function onPlayerColorChanged() { arrowLayer.requestPaint() }
            }
          }

          // The piece sliding from its old square to its new one.
          PieceImage {
            visible: boardItem.flying && !!boardItem.flyPiece
            piece: boardItem.flyPiece
            width: window.squareSize
            height: window.squareSize
            readonly property point a: boardItem.flyFrom >= 0 ? boardItem.squarePos(boardItem.flyFrom) : Qt.point(0, 0)
            readonly property point b: boardItem.flyTo >= 0 ? boardItem.squarePos(boardItem.flyTo) : Qt.point(0, 0)
            x: a.x + (b.x - a.x) * boardItem.flyProgress
            y: a.y + (b.y - a.y) * boardItem.flyProgress
            z: 9
          }

          // One pointer handler for the whole board: click a piece then a
          // square, or drag the piece there. Right click drops a premove, or
          // draws: drag for an arrow, click for a circle.
          MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            property point pressPoint: Qt.point(0, 0)
            readonly property int threshold: Style.space(5)
            cursorShape: boardItem.dragging ? Qt.ClosedHandCursor
              : (s.playersTurn || s.thinking) && containsMouse ? Qt.PointingHandCursor : Qt.ArrowCursor

            onPressed: function(mouse) {
              if (mouse.button === Qt.RightButton) {
                s.selected = -1
                // A right click first clears a premove; otherwise it draws.
                if (s.premoves.length && boardItem.current) { s.cancelPremove(); boardItem.arrowFrom = -1; return }
                boardItem.arrowFrom = boardItem.squareAt(mouse.x, mouse.y)
                boardItem.arrowTo = boardItem.arrowFrom
                return
              }
              s.clearAnnotations()
              pressPoint = Qt.point(mouse.x, mouse.y)
              var sq = boardItem.squareAt(mouse.x, mouse.y)
              boardItem.dragFrom = s.canDrag(sq) ? sq : -1
              boardItem.dragging = false
            }
            onPositionChanged: function(mouse) {
              if (pressed && (pressedButtons & Qt.RightButton)) {
                if (boardItem.arrowFrom >= 0) boardItem.arrowTo = boardItem.squareAt(mouse.x, mouse.y)
                return
              }
              if (!pressed || boardItem.dragFrom < 0) return
              if (!boardItem.dragging
                && Math.abs(mouse.x - pressPoint.x) + Math.abs(mouse.y - pressPoint.y) < threshold) return
              if (!boardItem.dragging) {
                boardItem.dragging = true
                s.selected = boardItem.dragFrom
              }
              boardItem.dragPos = Qt.point(mouse.x, mouse.y)
              boardItem.hoverSquare = boardItem.squareAt(mouse.x, mouse.y)
            }
            onReleased: function(mouse) {
              if (mouse.button === Qt.RightButton) {
                var end = boardItem.squareAt(mouse.x, mouse.y)
                if (boardItem.arrowFrom >= 0 && end >= 0) s.annotate(boardItem.arrowFrom, end)
                boardItem.arrowFrom = -1
                boardItem.arrowTo = -1
                return
              }
              var to = boardItem.squareAt(mouse.x, mouse.y)
              if (boardItem.dragging) s.dropPiece(boardItem.dragFrom, to)
              else if (to >= 0) s.clickSquare(to)
              boardItem.dragging = false
              boardItem.dragFrom = -1
              boardItem.hoverSquare = -1
            }
            onCanceled: {
              boardItem.arrowFrom = -1
              boardItem.arrowTo = -1
              boardItem.dragging = false
              boardItem.dragFrom = -1
              boardItem.hoverSquare = -1
            }
          }

          // The piece being dragged, under the pointer.
          PieceImage {
            visible: boardItem.dragging && boardItem.dragFrom >= 0
            piece: boardItem.dragFrom >= 0 ? boardItem.pieces[boardItem.dragFrom] || "" : ""
            width: Math.round(window.squareSize * 1.1)
            height: width
            x: boardItem.dragPos.x - width / 2
            y: boardItem.dragPos.y - height / 2
            z: 10
          }

          // Promotion chooser over the board.
          Rectangle {
            anchors.fill: parent
            visible: !!s.pendingPromotion
            color: Util.alpha(window.bg, 0.72)
            z: 11
            MouseArea { anchors.fill: parent; onClicked: s.cancelPromotion() }

            Row {
              anchors.centerIn: parent
              spacing: Style.spacing.md
              Repeater {
                model: ["q", "r", "b", "n"]
                delegate: Rectangle {
                  width: window.squareSize * 1.3
                  height: width
                  radius: Style.cornerRadius
                  color: hover.hovered ? window.darkSquare : window.lightSquare
                  border.color: window.accent
                  border.width: Math.max(1, Style.space(2))
                  HoverHandler { id: hover }
                  PieceImage {
                    anchors.fill: parent
                    anchors.margins: Style.space(4)
                    piece: s.playerColor === "w" ? modelData.toUpperCase() : modelData
                  }
                  MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: s.choosePromotion(modelData) }
                }
              }
            }
          }
        }

        // Side panel: opening, captures, moves, review, rating, puzzle.
        Item {
          id: panel
          visible: s.panelOpen
          width: window.panelWidth
          height: window.boardSize

          readonly property string botColor: s.playerColor === "w" ? "b" : "w"
          readonly property var takenByBot: s.shownMaterial.takenBy[botColor]
          readonly property var takenByYou: s.shownMaterial.takenBy[s.playerColor]
          readonly property int lead: (s.playerColor === "w" ? 1 : -1) * s.shownMaterial.balance

          Item {
            id: mainPanel
            anchors.fill: parent
            visible: !s.historyOpen

          Column {
            id: panelTop
            width: parent.width
            spacing: Style.spacing.sm

            PlainText {
              width: parent.width
              wrapMode: Text.WordWrap
              maximumLineCount: 2
              elide: Text.ElideRight
              font.pixelSize: Style.font.caption
              font.bold: true
              opacity: 0.85
              text: s.mode === "puzzle" ? strings.t("puzzle.from") : (s.opening || strings.t("panel.noOpening"))
            }
            Captures { pieces: panel.takenByBot; lead: -panel.lead }
          }

          ListView {
            id: moveList
            anchors.top: panelTop.bottom
            anchors.topMargin: Style.spacing.sm
            anchors.bottom: panelBottom.top
            anchors.bottomMargin: Style.spacing.sm
            width: parent.width
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: Math.ceil(s.moves.length / 2)
            onCountChanged: Qt.callLater(function() { moveList.positionViewAtEnd() })
            // Keep the move being looked at in view.
            Connections {
              target: s
              function onShownPlyChanged() {
                if (s.shownPly > 0) moveList.positionViewAtIndex(Math.floor((s.shownPly - 1) / 2), ListView.Contain)
              }
            }

            delegate: Row {
              id: moveRow
              readonly property int whitePly: index * 2
              width: moveList.width
              height: Style.space(20)

              PlainText {
                width: Style.space(28)
                anchors.verticalCenter: parent.verticalCenter
                text: Commons.I18n.formatNumber(index + 1) + "."
                font.pixelSize: Style.font.caption
                opacity: 0.55
              }
              Repeater {
                model: 2
                delegate: Rectangle {
                  readonly property int ply: moveRow.whitePly + index
                  readonly property var mark: s.markFor(ply)
                  readonly property bool current: s.shownPly === ply + 1
                  width: (moveList.width - Style.space(28)) / 2
                  height: moveRow.height
                  radius: Style.space(3)
                  visible: ply < s.moves.length
                  color: current ? Util.alpha(window.accent, 0.25) : moveHover.hovered ? Util.alpha(window.fg, 0.08) : "transparent"
                  HoverHandler { id: moveHover }
                  PlainText {
                    anchors.verticalCenter: parent.verticalCenter
                    leftPadding: Style.space(4)
                    text: (s.history.sans[ply] || "") + (parent.mark ? " " + window.markGlyphs[parent.mark.kind] : "")
                    color: parent.mark ? window.markColors[parent.mark.kind] : window.fg
                    font.pixelSize: Style.font.bodySmall
                    font.bold: parent.current
                  }
                  MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: s.viewMove(parent.ply + 1 >= s.moves.length ? -1 : parent.ply + 1)
                  }
                }
              }
            }
          }

          Column {
            id: panelBottom
            anchors.bottom: parent.bottom
            width: parent.width
            spacing: Style.spacing.sm

            // Review: the button, then the summary and the better move.
            SmallButton {
              visible: s.canReview
              enabled: !s.reviewing
              text: s.reviewing ? strings.t("review.running") : strings.t("review.start")
              iconText: "󰺯"
              onClicked: s.startReview()
            }
            // Review: the game's evaluation, accuracy and your mistakes.
            Canvas {
              id: evalGraph
              visible: !!s.review
              width: parent.width
              height: visible ? Style.space(46) : 0
              readonly property int plies: s.review ? s.review.evals.length - 1 : 0

              function xFor(ply) { return plies > 0 ? ply / plies * width : 0 }
              function yFor(ply) { return height * (1 - Learning.winPercent(s.evalAt(ply)) / 100) }

              onPaint: {
                var ctx = getContext("2d")
                ctx.reset()
                if (!s.review) return
                ctx.fillStyle = window.hex(window.blackPiece)
                ctx.fillRect(0, 0, width, height)
                // White's share as an area from the bottom.
                ctx.beginPath()
                ctx.moveTo(0, height)
                for (var k = 0; k <= plies; k++) ctx.lineTo(xFor(k), yFor(k))
                ctx.lineTo(width, height)
                ctx.closePath()
                ctx.fillStyle = window.hex(window.whitePiece)
                ctx.fill()
                ctx.strokeStyle = window.hex(Commons.Color.urgent)
                ctx.globalAlpha = 0.5
                ctx.beginPath(); ctx.moveTo(0, height / 2); ctx.lineTo(width, height / 2); ctx.stroke()
                ctx.globalAlpha = 1
                // Marked moves as dots, then where you are.
                var marks = s.review.marks
                for (var i = 0; i < marks.length; i++) {
                  var c = window.markColors[marks[i].kind]
                  ctx.fillStyle = window.hex(c)
                  ctx.beginPath()
                  ctx.arc(xFor(marks[i].ply + 1), yFor(marks[i].ply + 1), Style.space(2.5), 0, Math.PI * 2)
                  ctx.fill()
                }
                ctx.strokeStyle = window.hex(window.fg)
                ctx.globalAlpha = 0.55
                ctx.lineWidth = 1
                ctx.strokeRect(0.5, 0.5, width - 1, height - 1)
                ctx.globalAlpha = 1
                ctx.strokeStyle = window.hex(window.accent)
                ctx.lineWidth = Math.max(1, Style.space(2))
                ctx.beginPath(); ctx.moveTo(xFor(s.shownPly), 0); ctx.lineTo(xFor(s.shownPly), height); ctx.stroke()
              }

              Connections {
                target: s
                function onReviewChanged() { evalGraph.requestPaint() }
                function onShownPlyChanged() { evalGraph.requestPaint() }
              }
              Connections {
                target: window
                function onPieceColorsChanged() { evalGraph.requestPaint() }
                function onAccentChanged() { evalGraph.requestPaint() }
              }

              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                function jump(x) {
                  var ply = Math.round(Math.max(0, Math.min(1, x / width)) * evalGraph.plies)
                  s.viewMove(ply >= s.moves.length ? -1 : ply)
                }
                onPressed: function(mouse) { jump(mouse.x) }
                onPositionChanged: function(mouse) { if (pressed) jump(mouse.x) }
              }
            }
            PlainText {
              visible: !!s.review
              width: parent.width
              wrapMode: Text.WordWrap
              font.pixelSize: Style.font.caption
              text: s.review ? strings.t("review.accuracy")
                .arg(Commons.I18n.formatNumber(s.review.accuracy.you, 1))
                .arg(Commons.I18n.formatNumber(s.review.accuracy.bot, 1)) : ""
            }
            PlainText {
              visible: !!s.review
              width: parent.width
              wrapMode: Text.WordWrap
              font.pixelSize: Style.font.caption
              opacity: 0.85
              text: s.review ? (s.review.counts.blunder + s.review.counts.mistake + s.review.counts.inaccuracy > 0
                ? strings.t("review.summary")
                    .arg(strings.tn("review.blunders", s.review.counts.blunder).arg(s.review.counts.blunder))
                    .arg(strings.tn("review.mistakes", s.review.counts.mistake).arg(s.review.counts.mistake))
                    .arg(strings.tn("review.inaccuracies", s.review.counts.inaccuracy).arg(s.review.counts.inaccuracy))
                : strings.t("review.clean")) : ""
            }
            // Kept in place (one line, empty when the move shown has no
            // mark and the best move is hidden) so the buttons below do not
            // move while stepping.
            PlainText {
              visible: !!s.review
              width: parent.width
              elide: Text.ElideRight
              maximumLineCount: 1
              font.pixelSize: Style.font.caption
              color: window.accent
              text: boardItem.shownMark
                ? strings.t(boardItem.shownMark.side === "bot" ? "review.botBetter" : "review.better")
                    .arg(s.sanOf(boardItem.shownMark.best, boardItem.shownMark.ply))
                : s.bestShown ? strings.t("review.best").arg(s.sanOf(s.bestShown, s.shownPly)).arg(s.evalText(s.shownPly))
                : ""
            }

            // The line being tried, or how to start one.
            PlainText {
              visible: s.exploring
              width: parent.width
              wrapMode: Text.WordWrap
              maximumLineCount: 4
              elide: Text.ElideLeft
              font.pixelSize: Style.font.caption
              color: window.accent
              text: s.exploreText ? strings.t("explore.line").arg(s.exploreText) : strings.t("explore.empty")
            }
            SmallButton {
              visible: s.exploring
              iconText: "󰁍"
              text: strings.t("explore.leave")
              onClicked: s.leaveExplore()
            }

            // Step through the game (also the left and right arrow keys).
            Row {
              spacing: Style.spacing.xs
              visible: s.moves.length > 0 || s.exploring
              IconButton { text: "󰘀"; tooltipText: strings.t("nav.first"); onClicked: s.viewMove(0) }
              IconButton { text: "󰅁"; tooltipText: strings.t("nav.back"); onClicked: s.viewStep(-1) }
              IconButton { text: "󰅂"; tooltipText: strings.t("nav.forward"); onClicked: s.viewStep(1) }
              IconButton { text: "󰘁"; tooltipText: strings.t("nav.live"); selected: s.exploring ? s.explore.at === s.explore.line.length : s.viewPly < 0; onClicked: s.viewMove(-1) }
              IconButton {
                visible: !!s.review && !s.exploring
                text: "󰣉"
                selected: s.showBest
                tooltipText: s.showBest ? strings.t("review.bestHide") : strings.t("review.bestShow")
                onClicked: s.toggleBest()
              }
            }

            // Your estimated rating, and the bot to try next.
            PlainText {
              visible: s.myRating > 0 && s.mode === "game"
              width: parent.width
              wrapMode: Text.WordWrap
              font.pixelSize: Style.font.caption
              opacity: 0.8
              text: strings.t("rating.yours").arg(Commons.I18n.formatNumber(s.myRating))
                + (s.gameOver && s.lastRatingChange !== 0
                  ? " (" + (s.lastRatingChange > 0 ? "+" : "") + Commons.I18n.formatNumber(s.lastRatingChange) + ")" : "")
            }
            SmallButton {
              visible: s.gameOver && s.suggestedElo > 0 && s.suggestedElo !== s.elo
              text: strings.t("rating.tryBot").arg(Commons.I18n.formatNumber(s.suggestedElo))
              onClicked: { s.setElo(s.suggestedElo); s.newGame("") }
            }

            // Asked once before the first puzzle fetch.
            PlainText {
              visible: window.arming === "lichess"
              width: parent.width
              wrapMode: Text.WordWrap
              font.pixelSize: Style.font.caption
              color: window.accent
              text: strings.t("puzzle.ask")
            }

            // Tools: daily puzzle, past games, copy PGN.
            Row {
              spacing: Style.spacing.xs
              IconButton {
                visible: s.mode === "game"
                text: "󰐱"
                selected: window.arming === "lichess"
                tooltipText: window.arming === "lichess" ? strings.t("puzzle.allow") : strings.t("puzzle.daily")
                onClicked: {
                  if (s.lichessAllowed) s.startPuzzle()
                  else window.confirmOr("lichess", true, function() { s.allowLichess() })
                }
              }
              IconButton {
                visible: s.mode !== "puzzle"
                text: "󰘬"
                selected: s.exploring
                tooltipText: s.exploring ? strings.t("explore.leave") : strings.t("explore.start")
                onClicked: s.exploring ? s.leaveExplore() : s.startExplore()
              }
              IconButton {
                text: "󰋚"
                tooltipText: strings.t("past.open")
                onClicked: s.historyOpen = true
              }
              IconButton {
                visible: s.mode !== "puzzle"
                text: "󰆏"
                enabled: s.moves.length > 0
                tooltipText: strings.t("pgn.copy")
                onClicked: s.copyPgn()
              }
              SmallButton {
                visible: s.mode !== "game"
                anchors.verticalCenter: parent.verticalCenter
                iconText: "󰁍"
                text: strings.t("puzzle.back")
                onClicked: s.mode === "puzzle" ? s.leavePuzzle() : s.leavePast()
              }
            }

            Captures { pieces: panel.takenByYou; lead: panel.lead }
          }
          }

          // Past games, newest first.
          Item {
            id: historyPanel
            anchors.fill: parent
            visible: s.historyOpen

            Item {
              id: historyHeader
              width: parent.width
              height: Math.max(historyTitle.implicitHeight, historyButtons.implicitHeight)
              PlainText {
                id: historyTitle
                anchors.verticalCenter: parent.verticalCenter
                text: strings.t("past.title")
                font.pixelSize: Style.font.caption
                font.bold: true
              }
              Row {
                id: historyButtons
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.spacing.xs
                IconButton {
                  text: "󰩺"
                  visible: s.pastGames.length > 0
                  selected: window.arming === "clear"
                  tooltipText: window.arming === "clear" ? strings.t("past.clearConfirm") : strings.t("past.clear")
                  onClicked: window.confirmOr("clear", true, function() { s.clearHistory() })
                }
                IconButton {
                  text: "󰅖"
                  tooltipText: strings.t("past.close")
                  onClicked: s.historyOpen = false
                }
              }
            }

            PlainText {
              anchors.top: historyHeader.bottom
              anchors.topMargin: Style.spacing.md
              width: parent.width
              visible: s.pastGames.length === 0
              wrapMode: Text.WordWrap
              font.pixelSize: Style.font.caption
              opacity: 0.7
              text: strings.t("past.empty")
            }

            ListView {
              id: historyList
              anchors.top: historyHeader.bottom
              anchors.topMargin: Style.spacing.sm
              anchors.bottom: parent.bottom
              width: parent.width
              clip: true
              spacing: Style.spacing.xs
              boundsBehavior: Flickable.StopAtBounds
              model: s.pastGames

              delegate: Rectangle {
                id: pastRow
                width: historyList.width
                height: pastColumn.implicitHeight + Style.spacing.sm * 2
                radius: Style.space(4)
                readonly property bool current: s.mode === "past" && !!s.pastEntry && s.pastEntry.id === modelData.id
                color: current ? Util.alpha(window.accent, 0.25) : rowHover.hovered ? Util.alpha(window.fg, 0.08) : "transparent"
                HoverHandler { id: rowHover }

                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: { s.openPast(modelData.id); s.historyOpen = false }
                }

                Column {
                  id: pastColumn
                  x: Style.spacing.sm
                  y: Style.spacing.sm
                  width: parent.width - Style.spacing.sm * 2 - (rowHover.hovered ? deleteButton.width : 0)
                  PlainText {
                    width: parent.width
                    elide: Text.ElideRight
                    font.pixelSize: Style.font.bodySmall
                    font.bold: true
                    color: modelData.outcome === "win" ? window.accent
                      : modelData.outcome === "loss" ? Commons.Color.urgent : window.fg
                    text: s.pastLabel(modelData)
                  }
                  PlainText {
                    width: parent.width
                    elide: Text.ElideRight
                    font.pixelSize: Style.font.caption
                    opacity: 0.7
                    text: s.pastDate(modelData) + " · "
                      + strings.tn("past.moves", Math.ceil(modelData.moves.length / 2)).arg(Commons.I18n.formatNumber(Math.ceil(modelData.moves.length / 2)))
                      + (modelData.ratingChange ? " · " + (modelData.ratingChange > 0 ? "+" : "") + Commons.I18n.formatNumber(modelData.ratingChange) : "")
                      + (modelData.review ? " · 󰄬" : "")
                  }
                }

                IconButton {
                  id: deleteButton
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  opacity: rowHover.hovered ? 1 : 0
                  text: "󰩺"
                  tooltipText: strings.t("past.delete")
                  onClicked: s.deletePast(modelData.id)
                }
              }
            }
          }
        }
      }

      // Footer: status and game buttons.
      Item {
        width: window.contentWidth
        height: Math.max(statusText.implicitHeight, footerButtons.implicitHeight)

        PlainText {
          id: statusText
          anchors.left: parent.left
          anchors.right: footerButtons.left
          anchors.rightMargin: Style.spacing.md
          anchors.verticalCenter: parent.verticalCenter
          elide: Text.ElideRight
          text: window.arming === "new" || window.arming === "flip" ? strings.t("confirm.newGame")
            : window.arming === "resign" ? strings.t("confirm.resign")
            : s.statusText
          font.bold: s.gameOver || s.puzzleState === "solved" || window.arming !== ""
          color: s.gameOver || s.check || window.arming !== "" ? window.accent : window.fg
        }

        Row {
          id: footerButtons
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.spacing.xs

          IconButton {
            visible: s.mode !== "past"
            text: "󰌶"
            enabled: s.playersTurn && !s.hintPending
            tooltipText: s.mode === "game" ? strings.t("hint.game") : strings.t("hint.puzzle")
            onClicked: s.hint()
          }
          IconButton {
            visible: s.mode === "game"
            text: "󰕌"
            enabled: s.moves.length > 0 && !s.gameOver
            tooltipText: strings.t("undo")
            onClicked: s.undo()
          }
          IconButton {
            visible: s.mode === "game"
            text: "󱖡"
            enabled: s.playersTurn && s.moves.length > 1 && !s.drawPending
            tooltipText: strings.t("draw.offer")
            onClicked: s.offerDraw()
          }
          IconButton {
            visible: s.mode === "game"
            text: "󰈽"
            enabled: window.gameInProgress
            selected: window.arming === "resign"
            tooltipText: strings.t("resign")
            onClicked: window.confirmOr("resign", true, function() { s.resign() })
          }
          IconButton {
            visible: s.mode === "game"
            text: "󰔛"
            selected: s.timeControl !== "none"
            tooltipText: strings.t("clock.tooltip").arg(s.controlLabel(s.timeControl))
            onClicked: s.cycleTimeControl(1)
            WheelHandler {
              onWheel: function(event) { s.cycleTimeControl(event.angleDelta.y > 0 ? -1 : 1) }
            }
          }
          IconButton {
            text: "󰓢"
            selected: window.arming === "flip"
            tooltipText: s.playerColor === "w" ? strings.t("newGame.black") : strings.t("newGame.white")
            onClicked: window.confirmOr("flip", window.gameInProgress, function() { s.newGame(s.playerColor === "w" ? "b" : "w") })
          }
          IconButton {
            text: "󰑐"
            selected: window.arming === "new"
            tooltipText: strings.t("newGame")
            onClicked: window.confirmOr("new", window.gameInProgress, function() { s.newGame("") })
          }
        }
      }

      // Without Stockfish: what it would add, and a button to install it.
      Item {
        visible: s.stockfishPath === ""
        width: window.contentWidth
        height: visible ? Math.max(stockfishNote.implicitHeight, stockfishButton.implicitHeight) : 0

        PlainText {
          id: stockfishNote
          anchors.left: parent.left
          anchors.right: stockfishButton.left
          anchors.rightMargin: Style.spacing.md
          anchors.verticalCenter: parent.verticalCenter
          wrapMode: Text.WordWrap
          font.pixelSize: Style.font.caption
          opacity: 0.7
          text: s.installingStockfish ? strings.t("stockfish.installing")
            : s.weakened ? strings.t("rating.needsStockfish").arg(Commons.I18n.formatNumber(Chess.BUILTIN_CEILING))
            : strings.t("stockfish.pitch")
        }
        SmallButton {
          id: stockfishButton
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          text: s.installingStockfish ? strings.t("stockfish.retry") : strings.t("stockfish.install")
          tooltipText: strings.t("stockfish.tooltip")
          onClicked: s.installStockfish()
        }
      }
    }
  }
}
