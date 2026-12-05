// pragma first: Quickshell stops looking for it at the first line with a
// curly brace, even in a comment.
pragma Singleton

// zenbones colours for the bar, in dark and light.
//
// Values come from upstream's ghostty extras (zenbones.nvim
// extras/ghostty/zenbones_dark and zenbones_light), the same palettes ghostty uses.
// Same levels as the fish theme: fg, a dimmer level, a dimmest level, and
// red only for errors. No accent colours.
//
// The mode follows the GNOME color-scheme key, the same setting ghostty
// reads through the portal. `zenbones-toggle` (niri: Mod+Shift+T) flips it.
import Quickshell
import Quickshell.Io
import QtQuick

Singleton {
  id: root

  // Dark only when the key says so. An unset key means "no preference",
  // which ghostty shows as light, so the bar does too.
  property bool dark: false

  readonly property var palettes: ({
    dark: {
      bg: "#1C1917",
      fg: "#B4BDC3",
      dim: "#888F94",
      dimmest: "#403833",
      error: "#DE6E7C"
    },
    light: {
      bg: "#F0EDEC",
      fg: "#2C363C",
      dim: "#4F5E68",
      dimmest: "#CFC1BA",
      error: "#A8334C"
    }
  })
  readonly property var palette: dark ? palettes.dark : palettes.light

  readonly property color bg: palette.bg
  readonly property color fg: palette.fg
  readonly property color dim: palette.dim
  readonly property color dimmest: palette.dimmest
  readonly property color error: palette.error

  readonly property string font: "JetBrainsMono Nerd Font"
  readonly property int size: 13
  readonly property int barHeight: 26
  readonly property int gap: 14

  readonly property string key: "/org/gnome/desktop/interface/color-scheme"

  // dconf prints the value with quotes, e.g. 'prefer-dark'.
  function apply(value) {
    root.dark = value.trim() === "'prefer-dark'";
  }

  // Current value once at start...
  Process {
    running: true
    command: ["dconf", "read", root.key]
    stdout: StdioCollector {
      onStreamFinished: root.apply(text)
    }
  }

  // ...then every change. `dconf watch` prints the key, then the new value.
  Process {
    running: true
    command: ["dconf", "watch", root.key]
    stdout: SplitParser {
      onRead: line => {
        if (line.trim().startsWith("'"))
          root.apply(line);
      }
    }
  }
}
