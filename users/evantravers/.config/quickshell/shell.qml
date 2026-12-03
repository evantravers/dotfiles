// Starter bar: a clock along the top of every screen.
// Docs: https://quickshell.outfoxxed.me/docs/
import Quickshell
import QtQuick

ShellRoot {
  SystemClock {
    id: clock
    precision: SystemClock.Seconds
  }

  Variants {
    model: Quickshell.screens

    PanelWindow {
      required property var modelData
      screen: modelData

      anchors {
        top: true
        left: true
        right: true
      }
      implicitHeight: 28
      color: "#1c1917"

      Text {
        anchors.centerIn: parent
        color: "#e7e5e4"
        font.family: "JetBrainsMono Nerd Font"
        font.pixelSize: 13
        text: Qt.formatDateTime(clock.date, "ddd d MMM  hh:mm:ss")
      }
    }
  }
}
