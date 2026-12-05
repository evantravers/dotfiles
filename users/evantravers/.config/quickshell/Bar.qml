// One flat bar per screen: workspaces | window title | status and clock.
import Quickshell
import QtQuick

PanelWindow {
  id: bar
  required property var modelData
  screen: modelData

  anchors {
    top: true
    left: true
    right: true
  }
  implicitHeight: Theme.barHeight
  color: Theme.bg

  Workspaces {
    id: left
    output: bar.modelData.name
    anchors.left: parent.left
    anchors.leftMargin: Theme.gap
    anchors.verticalCenter: parent.verticalCenter
  }

  WindowTitle {
    anchors.centerIn: parent
    width: Math.max(0, parent.width - 2 * Math.max(left.width, right.width) - 4 * Theme.gap)
  }

  Row {
    id: right
    spacing: Theme.gap
    anchors.right: parent.right
    anchors.rightMargin: Theme.gap
    anchors.verticalCenter: parent.verticalCenter

    Status {}
    Clock {}
  }
}
