# Rex Commands

## Identify Session

```sh
rex whoami --json          # session_id, window_id, block_id
rex session inspect --json # layout
```

Check `<rex-client .../>` tag — on `ios`, ask before splitting.

## Launch Neovim

Use `<skill-dir>/scripts/tour open` which handles split + RPC wait + state:

```sh
"$TOUR" open "$FILE"
"$TOUR" open --split=below --ratio=55 "$FILE"  # narrow displays
```

Underlying flags: `-b "$REX_BLOCK"`, `--split=right`, `--ratio 60`, `--focus=false`, `--label Tour`.

## Monitor

```sh
rex block call -b "$NVIM_BLOCK" process  # .foreground.name == "nvim"
rex block call -b "$NVIM_BLOCK" size     # {columns, rows}
rex capture -b "$NVIM_BLOCK" --trim      # screenshot
```

## Layout

```sh
rex focus "$NVIM_BLOCK"              # or "$REX_BLOCK"
rex zoom "$NVIM_BLOCK" --on/--off    # maximize/restore
```

## Remote Hosts

Forward socket: `rex -S "$HOST" forward new -L "$LOCAL:$REMOTE"`, then `tour --sock "$LOCAL" ...`.

## Cleanup

```sh
"$TOUR" close          # RPC quit, close pane, remove state
"$TOUR" close --force  # discard unsaved
```
