# Scratchpad Keeper

An Omarchy shell plugin for **left and right tiling scratchpads**, persistent
saved apps, and customizable keyboard shortcuts. Keep useful windows out of
the way and bring them back when needed without changing the default Center
scratchpad.

![Scratchpad Keeper panel with saved app, scratchpad tabs, Help, and Settings](preview.png)

The preview is captured from the real plugin using sample saved-app data.

## Features

- Independent Left and Right special workspaces; Center uses Omarchy's existing scratchpad.
- Native Hyprland tiling, fullscreen, maximized mode, and Alt+Tab window switching.
- Multiple saved apps per scratchpad, retained across logins and reboots.
- Separate shortcuts for showing/hiding scratchpads and moving focused windows.
- Keyboard shortcut recording with active-layout conflict checks.
- Help and Settings icons in the panel header.
- Bug-report and feature-request drafts with the installed plugin version prefilled.
- Current Omarchy theme and language integration; English strings are included.

## Requirements

Run inside a current Omarchy session with its QML shell (`qs.Commons` and
`qs.Ui`) and Hyprland's Lua dispatcher API. Older Hyprland configurations
without `hl.dsp` are not supported.

Runtime dependencies:

| Dependency | Purpose |
| --- | --- |
| Omarchy and Quickshell | Bar widget, keyboard panel, theme, notifications, and shell IPC |
| Hyprland / `hyprctl` | Special workspaces, window management, and keyboard configuration |
| Python 3 and `libxkbcommon` | Read-only shortcut parsing and keyboard-layout conflict checks |
| `wl-copy` (`wl-clipboard`) | Copy generated shortcut configuration |
| Bash and coreutils | Prepare the plugin's data directory |
| UWSM / `uwsm-app`, `gtk-launch` | Launch saved desktop applications |
| `xdg-open` and a browser | Open GitHub feedback drafts |

These tools normally ship with Omarchy. A GitHub login is needed to submit
feedback, not to use the plugin. Node.js is needed only for the tests.

## Install

```sh
omarchy plugin add https://github.com/kelmankenberg/Scratchpad-Keeper.git --enable
omarchy bar put kel.scratchpad-keeper --section right
```

The plugin **never writes, replaces, backs up, or rolls back your Hyprland
keybinding files**. Enabling it does not install shortcuts automatically.
In Settings, choose **Use defaults** and **Generate configuration**, then
copy the generated block into `~/.config/hypr/bindings.lua` using your editor.
Replace only an existing Scratchpad Keeper block, or add one if absent.
Preserve unrelated edits and any symlink or configuration-management workflow.
Save your edits, then run `hyprctl reload` and `hyprctl configerrors`.

Existing shortcut blocks from version 1.0.0 keep working without migration.
If recommended shortcuts conflict, choose other combinations. Settings reads
the existing block (through symlinks without changing them) and validates
against active keyboard layouts. Drafts are not applied automatically, and
should be regenerated if your configuration changes before you apply them.

If a plugin-code update does not appear after reloading plugins, run
`omarchy restart shell`.

## Default shortcuts

L and R below are the **letter keys**, not arrows.

| Action | Shortcut |
| --- | --- |
| Show/hide Left | Super+Shift+L |
| Show/hide Right | Super+Shift+R |
| Move focused window to Left | Super+Shift+Alt+L |
| Move focused window to Right | Super+Shift+Alt+R |
| Show/hide Center (Omarchy default) | Super+S |
| Move focused window to Center (Omarchy default) | Super+Alt+S |

Toggling an empty scratchpad opens its dimmed workspace. **It never launches
saved apps automatically.** Moving a window with a shortcut does not save
it for relaunch.

On Left and Right, Super+F toggles fullscreen, Super+Alt+F toggles maximized,
and Alt+Tab switches apps. Showing or hiding a scratchpad preserves the
windows' fullscreen and floating state.

## Save and reopen apps

1. Focus the app window, then click the stacked-notepad icon in the bar.
2. Choose Left, Center, or Right and select the matching installed app.
3. Optionally enter a name, then choose **Save and move window**.
4. Repeat to save additional apps to the same scratchpad.

Click a saved entry to launch the app or show its existing scratchpad window.
Newly placed Left/Right saved apps join normal tiling rather than restoring
fixed floating geometry. Center retains the plugin's saved-geometry behavior.
**Remove** deletes the saved entry, not the running window.

Saved app entries and shortcuts persist across logins; running windows do
not survive logout or reboot. Reopen saved apps by clicking their entries
after login. Windows moved without saving are not remembered for relaunch.

Data is stored at:

```text
$XDG_DATA_HOME/omarchy/plugins/kel.scratchpad-keeper/scratchpads.json
```

If `XDG_DATA_HOME` is unset, the location is
`~/.local/share/omarchy/plugins/kel.scratchpad-keeper/scratchpads.json`.

## Settings, Help, and feedback

Use the gear icon to configure all four side-scratchpad shortcuts. Click a
control and press a modifier plus a key. Escape cancels recording; Clear
removes that action from the draft. Existing bindings remain active until
you edit your configuration. **Use defaults** fills the recommended
combinations; **Generate configuration** checks for conflicts and prepares
a selectable block. **Copy configuration** copies it to your clipboard.
Apply it yourself in your editor as described above.

The Help icon explains usage, shortcuts, saved apps, tiling, and persistence.
Settings is scrollable and includes **Report a bug** and **Request a feature**.
These open a GitHub draft using this repository's issue templates and the
version from `manifest.json`. Review the draft and submit it on GitHub.

The plugin does not collect or attach logs, saved-app data, or credentials,
and does not submit issues automatically. Applications are launched from
their installed desktop entries, not arbitrary saved shell commands.
Plugins run unsandboxed inside the Omarchy shell; review the source before
enabling one.

## Update and remove

```sh
omarchy plugin update kel.scratchpad-keeper
```

Before removing the plugin, delete only its marked shortcut block from your
Hyprland configuration using your editor, preserving unrelated settings.
Then reload Hyprland and remove the plugin:

```sh
hyprctl reload
hyprctl configerrors
omarchy plugin remove kel.scratchpad-keeper
```

Removing the plugin does not delete saved-app data or backups from older versions.
Existing windows remain managed by Hyprland. These commands do not alter
Omarchy's Center scratchpad shortcuts.

## Development

The repository root is the plugin directory. Keep `.github/ISSUE_TEMPLATE/`
in the installed copy; Settings loads those files to prepare feedback.

```sh
node --test tests/*.test.cjs
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s tests -p 'test_*.py'
omarchy plugin validate .
omarchy agent look plugin .
```

The startup test uses isolated saved-app data. Live QML checks require a
Wayland session, Quickshell, and the Omarchy shell libraries.

## License

[MIT](LICENSE).
