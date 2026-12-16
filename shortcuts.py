#!/usr/bin/env python3
"""Safely manage this plugin's Hyprland keybindings."""

import json
import ctypes
import ctypes.util
import fcntl
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

BEGIN = "-- BEGIN scratchpad-keeper shortcuts"
END = "-- END scratchpad-keeper shortcuts"
DESCRIPTIONS = {
    "left": "Scratchpad Keeper: toggle left",
    "right": "Scratchpad Keeper: toggle right",
    "moveLeft": "Scratchpad Keeper: move window left",
    "moveRight": "Scratchpad Keeper: move window right",
}
DEFAULT_SHORTCUTS = {
    "left": "SUPER + SHIFT + L",
    "right": "SUPER + SHIFT + R",
    "moveLeft": "SUPER + SHIFT + ALT + L",
    "moveRight": "SUPER + SHIFT + ALT + R",
}
MODIFIERS = {"SHIFT": 1, "CTRL": 4, "ALT": 8, "SUPER": 64}
VALID_KEY = re.compile(r"^(?:[A-Z0-9]|F(?:[1-9]|1[0-2])|LEFT|RIGHT|UP|DOWN|SPACE|TAB|HOME|END|PAGEUP|PAGEDOWN|CODE:[0-9]{1,4})$")
LEGACY_LINE = re.compile(
    r'^o\.bind\("([^"]+)", "Scratchpad Keeper: toggle (left|right)", '
    r'hl\.dsp\.workspace\.toggle_special\("scratchpad-keeper-(left|right)"\)\)$'
)
IPC_LINE = re.compile(
    r'^o\.bind\("([^"]+)", "Scratchpad Keeper: toggle (left|right)", '
    r'"omarchy-shell kel\.scratchpad-keeper toggle(Left|Right)"\)$'
)
MOVE_LINE = re.compile(
    r'^o\.bind\("([^"]+)", "Scratchpad Keeper: move window (left|right)", '
    r'hl\.dsp\.window\.move\(\{ workspace = "special:scratchpad-keeper-(left|right)", follow = false \}\)\)$'
)


def managed_line(line):
    match = LEGACY_LINE.fullmatch(line) or IPC_LINE.fullmatch(line)
    if match:
        shortcut, side, target = match.groups()
        if side != target.lower():
            raise ValueError("The Scratchpad Keeper shortcut block has mismatched sides.")
        return shortcut, side
    match = MOVE_LINE.fullmatch(line)
    if match:
        shortcut, side, target = match.groups()
        if side != target:
            raise ValueError("The Scratchpad Keeper shortcut block has mismatched sides.")
        return shortcut, "move" + side.title()
    raise ValueError("The Scratchpad Keeper shortcut block was edited; fix it before changing shortcuts.")


def parse_shortcut(value):
    value = value.strip().upper()
    if not value:
        return "", 0, ""
    parts = [part.strip() for part in value.split("+")]
    if len(parts) < 2 or len(set(parts)) != len(parts):
        raise ValueError("Use a modifier and key, for example SUPER + CTRL + LEFT.")
    key = parts[-1]
    modifiers = parts[:-1]
    if not VALID_KEY.fullmatch(key) or any(part not in MODIFIERS for part in modifiers):
        raise ValueError("Use SUPER, CTRL, ALT or SHIFT and a supported key.")
    if key.startswith("CODE:") and not 8 <= int(key[5:]) <= 767:
        raise ValueError("Unsupported keyboard keycode.")
    ordered = [modifier for modifier in MODIFIERS if modifier in modifiers]
    return " + ".join(ordered + [key]), sum(MODIFIERS[part] for part in ordered), key


def get_block(content):
    starts = content.count(BEGIN)
    ends = content.count(END)
    if starts != ends or starts > 1:
        raise ValueError("The Scratchpad Keeper shortcut block is malformed; fix bindings.lua first.")
    if not starts:
        return "", content
    before, remainder = content.split(BEGIN, 1)
    block, after = remainder.split(END, 1)
    lines = [line.strip() for line in block.splitlines() if line.strip()]
    for line in lines:
        managed_line(line)
    return block, before.rstrip() + "\n" + after.lstrip("\n")


def read_shortcuts(content):
    block, _ = get_block(content)
    result = dict.fromkeys(DESCRIPTIONS, "")
    for line in (line.strip() for line in block.splitlines() if line.strip()):
        shortcut, side = managed_line(line)
        if result[side]:
            raise ValueError("The Scratchpad Keeper shortcut block contains duplicate or mismatched bindings.")
        result[side] = parse_shortcut(shortcut)[0]
    return result


class XkbNames(ctypes.Structure):
    _fields_ = [(name, ctypes.c_char_p) for name in ("rules", "model", "layout", "variant", "options")]


def keyboard_map(devices):
    library = ctypes.CDLL(ctypes.util.find_library("xkbcommon") or "libxkbcommon.so.0")
    library.xkb_context_new.argtypes = [ctypes.c_int]
    library.xkb_context_new.restype = ctypes.c_void_p
    library.xkb_context_unref.argtypes = [ctypes.c_void_p]
    library.xkb_keymap_new_from_names.argtypes = [ctypes.c_void_p, ctypes.POINTER(XkbNames), ctypes.c_int]
    library.xkb_keymap_new_from_names.restype = ctypes.c_void_p
    library.xkb_keymap_unref.argtypes = [ctypes.c_void_p]
    for function in ("xkb_keymap_min_keycode", "xkb_keymap_max_keycode"):
        getattr(library, function).argtypes = [ctypes.c_void_p]
        getattr(library, function).restype = ctypes.c_uint
    library.xkb_keymap_num_layouts_for_key.argtypes = [ctypes.c_void_p, ctypes.c_uint]
    library.xkb_keymap_num_layouts_for_key.restype = ctypes.c_uint
    library.xkb_keymap_num_levels_for_key.argtypes = [ctypes.c_void_p, ctypes.c_uint, ctypes.c_uint]
    library.xkb_keymap_num_levels_for_key.restype = ctypes.c_uint
    library.xkb_keymap_key_get_syms_by_level.argtypes = [
        ctypes.c_void_p, ctypes.c_uint, ctypes.c_uint, ctypes.c_uint,
        ctypes.POINTER(ctypes.POINTER(ctypes.c_uint)),
    ]
    library.xkb_keymap_key_get_syms_by_level.restype = ctypes.c_int
    library.xkb_keysym_get_name.argtypes = [ctypes.c_uint, ctypes.c_char_p, ctypes.c_size_t]
    library.xkb_keysym_get_name.restype = ctypes.c_int

    keyboards = devices.get("keyboards")
    if not isinstance(keyboards, list) or not keyboards:
        raise ValueError("Could not inspect keyboard layouts for shortcut conflicts.")
    context = library.xkb_context_new(0)
    if not context:
        raise ValueError("Could not inspect keyboard layouts for shortcut conflicts.")
    symbols = {}
    seen = set()
    try:
        for keyboard in keyboards:
            values = tuple(str(keyboard.get(name) or "") for name in ("rules", "model", "layout", "variant", "options"))
            if values in seen:
                continue
            seen.add(values)
            names = XkbNames(*(value.encode() if value else None for value in values))
            keymap = library.xkb_keymap_new_from_names(context, ctypes.byref(names), 0)
            if not keymap:
                raise ValueError("Could not load a keyboard layout for shortcut conflict checking.")
            try:
                for code in range(library.xkb_keymap_min_keycode(keymap), library.xkb_keymap_max_keycode(keymap) + 1):
                    for layout in range(library.xkb_keymap_num_layouts_for_key(keymap, code)):
                        for level in range(library.xkb_keymap_num_levels_for_key(keymap, code, layout)):
                            result = ctypes.POINTER(ctypes.c_uint)()
                            count = library.xkb_keymap_key_get_syms_by_level(keymap, code, layout, level, ctypes.byref(result))
                            for index in range(count):
                                buffer = ctypes.create_string_buffer(128)
                                if library.xkb_keysym_get_name(result[index], buffer, len(buffer)) > 0:
                                    symbols.setdefault(code, set()).add(buffer.value.decode("ascii").upper())
            finally:
                library.xkb_keymap_unref(keymap)
    finally:
        library.xkb_context_unref(context)
    if not symbols:
        raise ValueError("Could not inspect keyboard layouts for shortcut conflicts.")
    return symbols


def key_codes(key, symbols):
    if not key:
        return set()
    if key.startswith("CODE:"):
        return {int(key[5:])}
    aliases = {"PAGEUP": "PRIOR", "PAGEDOWN": "NEXT"}
    key = aliases.get(key, key)
    return {code for code, names in symbols.items() if key in names}


def check_conflicts(shortcuts, bindings, previous, symbols=None):
    symbols = symbols or {}
    selected = {}
    previous_keys = {side: parse_shortcut(value)[1:] for side, value in previous.items() if value}
    for side, value in shortcuts.items():
        normalized, mask, key = parse_shortcut(value)
        if not normalized:
            continue
        signature = (mask, key)
        codes = key_codes(key, symbols)
        if symbols and not codes:
            raise ValueError(f"Could not validate {normalized} against the active keyboard layouts.")
        for (other_mask, other_key), other_codes in selected.items():
            if mask == other_mask and (key == other_key or bool(codes & other_codes)):
                raise ValueError("Scratchpad actions cannot use the same shortcut.")
        selected[signature] = codes
        for binding in bindings:
            bound_key = str(binding.get("key", "")).upper()
            bound_code = int(binding.get("keycode") or 0)
            bound_codes = {bound_code} if bound_code else key_codes(bound_key, symbols)
            if binding.get("modmask") != mask or not (bound_key == key or bool(codes & bound_codes)):
                continue
            description = str(binding.get("description") or "unnamed binding")
            if any(
                description == DESCRIPTIONS[s]
                and previous_keys.get(s)
                and previous_keys[s][0] == mask
                and (previous_keys[s][1] == key or bool(key_codes(previous_keys[s][1], symbols) & codes))
                for s in DESCRIPTIONS
            ):
                continue
            label = display_shortcut(normalized, symbols)
            raise ValueError(f"{label} is already assigned to {description}. Choose another shortcut.")


def display_shortcut(value, symbols):
    normalized, _, key = parse_shortcut(value)
    if not key.startswith("CODE:"):
        return normalized
    names = symbols.get(int(key[5:]), set())
    preferred = [name for name in names if re.fullmatch(r"[A-Z0-9]|F(?:[1-9]|1[0-2])|LEFT|RIGHT|UP|DOWN|SPACE|TAB|HOME|END|PRIOR|NEXT", name)]
    label = sorted(preferred, key=lambda name: (len(name), name))[0] if preferred else key
    label = {"PRIOR": "PAGEUP", "NEXT": "PAGEDOWN"}.get(label, label)
    return normalized.rsplit(" + ", 1)[0] + " + " + label


def render_block(shortcuts):
    lines = [BEGIN]
    for side in DESCRIPTIONS:
        normalized, _, key = parse_shortcut(shortcuts.get(side, ""))
        if normalized:
            if key.startswith("CODE:"):
                modifiers, _ = normalized.rsplit(" + ", 1)
                normalized = modifiers + " + code:" + key[5:]
            if side.startswith("move"):
                target = side[4:].lower()
                action = f'hl.dsp.window.move({{ workspace = "special:scratchpad-keeper-{target}", follow = false }})'
            else:
                action = f'"omarchy-shell kel.scratchpad-keeper toggle{side.title()}"'
            lines.append(f'o.bind("{normalized}", "{DESCRIPTIONS[side]}", {action})')
    lines.append(END)
    return "\n".join(lines)


def atomic_write(path, content):
    fd, temporary = tempfile.mkstemp(prefix=".scratchpad-keeper-", dir=path.parent)
    try:
        os.fchmod(fd, path.stat().st_mode & 0o777)
        with os.fdopen(fd, "w", encoding="utf-8") as file:
            file.write(content)
            file.flush()
            os.fsync(file.fileno())
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def run_hyprctl(*args):
    return subprocess.run(["hyprctl", *args], text=True, capture_output=True, check=True, timeout=10).stdout


def main():
    config = os.environ.get("XDG_CONFIG_HOME", "")
    if not config.startswith("/"):
        config = str(Path.home() / ".config")
    path = Path(config) / "hypr" / "bindings.lua"
    operation = sys.argv[1] if len(sys.argv) > 1 else ""
    if operation == "read" and len(sys.argv) == 2:
        previous = read_shortcuts(path.read_text(encoding="utf-8"))
        symbols = keyboard_map(json.loads(run_hyprctl("devices", "-j")))
        print(json.dumps({**previous, "defaults": DEFAULT_SHORTCUTS,
                          **{side + "Display": display_shortcut(value, symbols) for side, value in previous.items()}}))
        return
    if operation == "defaults" and len(sys.argv) == 2:
        with (path.parent / ".scratchpad-keeper.lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            original = path.read_text(encoding="utf-8")
            get_block(original)
            if BEGIN in original:
                print(json.dumps({"installed": False}))
                return
            apply_shortcuts(path, original, DEFAULT_SHORTCUTS, True)
        return
    if len(sys.argv) not in (4, 6) or operation not in ("check", "save"):
        raise ValueError("Expected read, defaults, check, or save with shortcut values.")
    if operation == "save":
        with (path.parent / ".scratchpad-keeper.lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            original = path.read_text(encoding="utf-8")
            previous = read_shortcuts(original)
            values = list(sys.argv[2:]) + [previous["moveLeft"], previous["moveRight"]]
            apply_shortcuts(path, original, dict(zip(DESCRIPTIONS, values)), True)
    else:
        original = path.read_text(encoding="utf-8")
        previous = read_shortcuts(original)
        values = list(sys.argv[2:]) + [previous["moveLeft"], previous["moveRight"]]
        apply_shortcuts(path, original, dict(zip(DESCRIPTIONS, values)), False)


def apply_shortcuts(path, original, shortcuts, save):
    previous = read_shortcuts(original)
    symbols = keyboard_map(json.loads(run_hyprctl("devices", "-j")))
    existing_errors = run_hyprctl("configerrors").strip()
    if existing_errors:
        raise ValueError(f"Fix the existing Hyprland configuration errors before saving: {existing_errors}")
    bindings = json.loads(run_hyprctl("binds", "-j"))
    result = {side: parse_shortcut(value)[0] for side, value in shortcuts.items()}
    result.update({side + "Display": display_shortcut(value, symbols) for side, value in shortcuts.items()})
    try:
        check_conflicts(shortcuts, bindings, previous, symbols)
    except ValueError as error:
        result["error"] = str(error)
        print(json.dumps(result))
        sys.exit(1)
    if not save:
        print(json.dumps(result))
        return
    _, rest = get_block(original)
    updated = rest.rstrip() + "\n\n" + render_block(shortcuts) + "\n"
    if path.read_text(encoding="utf-8") != original:
        raise ValueError("Keybindings changed while saving. Reopen settings and try again.")
    backup = path.with_name(f"{path.name}.scratchpad-keeper.{time.time_ns()}.bak")
    shutil.copy2(path, backup)
    atomic_write(path, updated)
    try:
        run_hyprctl("reload")
        errors = run_hyprctl("configerrors").strip()
        if errors:
            raise ValueError(errors)
    except (ValueError, subprocess.SubprocessError) as error:
        if path.read_text(encoding="utf-8") == updated:
            atomic_write(path, original)
            run_hyprctl("reload")
        raise ValueError(f"Could not apply shortcuts; restored the previous configuration: {error}") from error
    print(json.dumps(result))


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.SubprocessError, json.JSONDecodeError) as error:
        print(json.dumps({"error": str(error)}))
        sys.exit(1)
