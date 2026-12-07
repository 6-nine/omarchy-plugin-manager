# Plugin Manager for Omarchy

A plug icon in the Omarchy bar that opens a panel for managing your shell
plugins: turn them on and off, search them, and add, update or remove your own.

![Plugin Manager panel](preview.png)

## Features

- **Two tabs:** *Yours* (plugins you installed or cloned) and *Built-in* (the
  ones that ship with Omarchy), each with a count.
- **On/off switch** on every row, applied immediately.
- **Search** by name, ID or description.
- **Remove** with an inline confirmation. Plugins that aren't git checkouts
  are moved to a backup rather than deleted (the stock `omarchy plugin remove`
  behaviour).
- **Add** and **Update** open a terminal, so you type the git URL yourself and
  review the incoming diff before an update is applied. Nothing is downloaded
  or updated silently.
- Follows your theme, and works entirely from the keyboard.

| Key | Action |
| --- | --- |
| ↑ ↓ / j k | Move |
| Space / Enter | Turn the selected plugin on or off |
| Tab / ← → | Switch between *Yours* and *Built-in* |
| `/` | Search |
| `x` | Remove (press again or Enter to confirm, Esc to cancel) |
| `+` | Add a plugin from git |
| Esc | Cancel, clear the search, or close |

The bar itself and the Plugin Manager's own row can't be switched off from the
panel, so you can't lock yourself out.

## Install

```bash
omarchy plugin add https://github.com/6-nine/omarchy-plugin-manager.git --enable
```

To place the icon next to the weather widget:

```bash
omarchy bar move io.github.6-nine.plugin-manager --section centerEnd --after omarchy.weather
```

## Usage

Click the plug icon in the bar, or summon the panel from a keybinding or
script:

```bash
omarchy-shell shell toggle io.github.6-nine.plugin-manager
```

## Dependencies

- A current Omarchy with the Quickshell-based shell and the `omarchy plugin`
  commands (`omarchy-plugin-enable`, `-disable`, `-remove`, `-add`, `-update`,
  `omarchy-plugin-catalog`).
- `bash` and `jq` (both installed with Omarchy).
- `omarchy-launch-floating-terminal-with-presentation` for the Add and Update
  terminals (ships with Omarchy).

The plugin makes no network requests of its own. Adding and updating plugins
use git through the stock Omarchy commands, in a terminal you can see. It
needs no root access.

## How it works

`catalog.sh` merges the running shell's plugin list
(`omarchy-shell shell listPlugins`) with each plugin's manifest
(`omarchy-plugin-catalog`) and notes which of your plugins are git checkouts
or symlinks. The panel calls the stock `omarchy plugin` commands with
arguments passed directly (never through a shell), and only after checking
each plugin ID against a strict pattern.

## Remove

```bash
omarchy plugin remove io.github.6-nine.plugin-manager
```

This also takes the icon off the bar.

## License

[MIT](LICENSE)
