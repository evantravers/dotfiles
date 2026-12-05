// niri workspaces on this screen. Active is fg and bold, the rest dimmest.
import QtQuick

Row {
  id: root
  required property string output
  spacing: 10

  Repeater {
    model: Niri.workspacesOn(root.output)

    Label {
      required property var modelData
      text: modelData.name || modelData.idx
      color: modelData.is_active ? Theme.fg : Theme.dimmest
      font.bold: modelData.is_active

      MouseArea {
        anchors.fill: parent
        anchors.margins: -4
        onClicked: Niri.focusWorkspace(parent.modelData.idx)
      }
    }
  }
}
