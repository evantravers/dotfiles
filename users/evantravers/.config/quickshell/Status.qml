// Tray icons, network and audio.
import Quickshell
import Quickshell.Networking
import Quickshell.Services.Pipewire
import Quickshell.Services.SystemTray
import Quickshell.Widgets
import QtQuick

Row {
  id: root
  spacing: Theme.gap

  // Tray: click to activate, right-click (or click on menu-only items)
  // for the menu.
  Row {
    spacing: 8
    anchors.verticalCenter: parent.verticalCenter

    Repeater {
      model: SystemTray.items

      IconImage {
        id: icon
        required property SystemTrayItem modelData
        source: modelData.icon
        implicitSize: 16
        anchors.verticalCenter: parent.verticalCenter

        QsMenuAnchor {
          id: menu
          menu: icon.modelData.menu
          anchor.item: icon
          anchor.edges: Edges.Bottom
          anchor.gravity: Edges.Bottom
        }

        MouseArea {
          anchors.fill: parent
          acceptedButtons: Qt.LeftButton | Qt.RightButton
          onClicked: event => {
            const item = icon.modelData;
            if (item.hasMenu && (event.button === Qt.RightButton || item.onlyMenu))
              menu.open();
            else
              item.activate();
          }
        }
      }
    }
  }

  // Network: one glyph, red when nothing is connected.
  Label {
    readonly property var devices: Networking.devices.values
    readonly property var up: devices.find(d => d.connected)
    text: !up ? "󰤮" : up.type === DeviceType.Wifi ? "󰤨" : "󰈀"
    color: up ? Theme.dim : Theme.error
  }

  // Audio: volume of the default output. Scroll to change, click to mute.
  Label {
    id: audio
    readonly property var sink: Pipewire.defaultAudioSink
    readonly property bool muted: sink?.audio?.muted ?? true
    readonly property int volume: Math.round((sink?.audio?.volume ?? 0) * 100)

    text: muted ? "󰝟" : "󰕾 " + volume + "%"
    color: muted ? Theme.dimmest : Theme.dim

    PwObjectTracker {
      objects: audio.sink ? [audio.sink] : []
    }

    MouseArea {
      anchors.fill: parent
      onClicked: if (audio.sink) audio.sink.audio.muted = !audio.sink.audio.muted
      onWheel: wheel => {
        if (!audio.sink) return;
        const step = wheel.angleDelta.y > 0 ? 0.05 : -0.05;
        audio.sink.audio.volume = Math.max(0, Math.min(1, audio.sink.audio.volume + step));
      }
    }
  }
}
