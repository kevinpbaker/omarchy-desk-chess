import QtQuick
import qs.Commons
import qs.Ui

// The bar button. The game and the board live in Service.qml, shared by the
// bars on every monitor.
BarWidget {
  id: root
  moduleName: "io.github.kevinpbaker.chess"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  property var service: null

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  // serviceFor() is a call, so nothing notifies a binding: poll until found.
  Timer {
    interval: 100
    repeat: true
    running: root.service === null
    triggeredOnStart: true
    onTriggered: {
      var host = root.bar ? root.bar.shell : null
      if (host && typeof host.serviceFor === "function") root.service = host.serviceFor("io.github.kevinpbaker.chess")
    }
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰡘"
    active: !!root.service && root.service.open && !root.service.shown && root.service.playersTurn
    tooltipText: root.service
      ? strings.t("bar.tooltip").arg(root.service.statusText)
      : strings.t("bar.loading")
    onPressed: function(mouseButton) {
      if (!root.service) return
      if (mouseButton === Qt.RightButton) root.service.togglePin()
      else root.service.toggle()
    }
  }
}
