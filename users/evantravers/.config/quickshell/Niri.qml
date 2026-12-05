// pragma first: Quickshell stops looking for it at the first line with a
// curly brace, even in a comment.
pragma Singleton

// niri state from its IPC event stream.
//
// The first events list every workspace and window; later events change
// them. See https://niri-wm.github.io/niri/IPC.html
import Quickshell
import Quickshell.Io
import QtQuick

Singleton {
  id: root

  property var workspaces: []
  property var windows: []
  readonly property var focusedWindow: windows.find(w => w.is_focused) ?? null

  function workspacesOn(output) {
    return workspaces.filter(w => w.output === output).sort((a, b) => a.idx - b.idx);
  }

  // `niri msg action focus-workspace` takes the workspace's index on the
  // focused screen, not its id. Fine for one screen; with several, focus
  // the screen first.
  function focusWorkspace(idx) {
    Quickshell.execDetached(["niri", "msg", "action", "focus-workspace", String(idx)]);
  }

  function handle(event) {
    if (event.WorkspacesChanged) {
      root.workspaces = event.WorkspacesChanged.workspaces;
    } else if (event.WorkspaceActivated) {
      const { id, focused } = event.WorkspaceActivated;
      const output = root.workspaces.find(w => w.id === id)?.output;
      root.workspaces = root.workspaces.map(w => Object.assign({}, w, {
        is_active: w.output === output ? w.id === id : w.is_active,
        is_focused: focused ? w.id === id : w.is_focused
      }));
    } else if (event.WindowsChanged) {
      root.windows = event.WindowsChanged.windows;
    } else if (event.WindowOpenedOrChanged) {
      const win = event.WindowOpenedOrChanged.window;
      const rest = root.windows
        .filter(w => w.id !== win.id)
        .map(w => win.is_focused ? Object.assign({}, w, { is_focused: false }) : w);
      root.windows = rest.concat([win]);
    } else if (event.WindowClosed) {
      root.windows = root.windows.filter(w => w.id !== event.WindowClosed.id);
    } else if (event.WindowFocusChanged) {
      const id = event.WindowFocusChanged.id;
      root.windows = root.windows.map(w => Object.assign({}, w, { is_focused: w.id === id }));
    }
  }

  Process {
    id: stream
    running: true
    command: ["niri", "msg", "--json", "event-stream"]
    stdout: SplitParser {
      onRead: line => {
        try {
          root.handle(JSON.parse(line));
        } catch (e) {
          console.warn("niri: could not read event:", e);
        }
      }
    }
    // niri restarted or the socket dropped: reconnect after a moment.
    onExited: restart.start()
  }

  Timer {
    id: restart
    interval: 1000
    onTriggered: stream.running = true
  }
}
