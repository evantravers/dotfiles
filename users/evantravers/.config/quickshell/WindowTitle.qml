// Title of the focused window.
import QtQuick

Label {
  text: Niri.focusedWindow?.title ?? ""
  color: Theme.dim
  elide: Text.ElideRight
  horizontalAlignment: Text.AlignHCenter
}
