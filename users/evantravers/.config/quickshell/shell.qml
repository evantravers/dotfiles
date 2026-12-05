// zenbones bar for niri. Docs: https://quickshell.outfoxxed.me/docs/
//
// Theme.qml   colours, and light/dark from the GNOME color-scheme key
// Niri.qml    workspaces and windows from niri's event stream
// Bar.qml     the bar itself
import Quickshell

ShellRoot {
  Variants {
    model: Quickshell.screens

    Bar {}
  }
}
