import importlib.util
import contextlib
import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

spec = importlib.util.spec_from_file_location("shortcuts", Path(__file__).parents[1] / "shortcuts.py")
shortcuts = importlib.util.module_from_spec(spec)
spec.loader.exec_module(shortcuts)


class ShortcutTests(unittest.TestCase):
    def test_round_trip_and_preserve_unrelated_config(self):
        desired = {"left": "SUPER + SHIFT + LEFT", "right": "SUPER + SHIFT + RIGHT"}
        block = shortcuts.render_block(desired)
        original = "-- user settings\no.bind(\"SUPER + A\", \"App\", \"app\")\n"
        content = original + "\n" + block + "\n"
        self.assertEqual(shortcuts.read_shortcuts(content), {
            "left": "SHIFT + SUPER + LEFT", "right": "SHIFT + SUPER + RIGHT",
            "moveLeft": "", "moveRight": "",
        })
        _, rest = shortcuts.get_block(content)
        self.assertEqual(rest, original)

    def test_reads_legacy_and_writes_ipc_bindings(self):
        legacy = (
            shortcuts.BEGIN + '\n'
            'o.bind("SUPER + code:113", "Scratchpad Keeper: toggle left", '
            'hl.dsp.workspace.toggle_special("scratchpad-keeper-left"))\n'
            + shortcuts.END
        )
        saved = shortcuts.read_shortcuts(legacy)
        self.assertEqual(saved, {"left": "SUPER + CODE:113", "right": "", "moveLeft": "", "moveRight": ""})
        updated = shortcuts.render_block(saved)
        self.assertIn('"omarchy-shell kel.scratchpad-keeper toggleLeft"', updated)
        self.assertEqual(shortcuts.read_shortcuts(updated), saved)
        with self.assertRaisesRegex(ValueError, "mismatched sides"):
            shortcuts.read_shortcuts(updated.replace("toggleLeft", "toggleRight"))

    def test_round_trips_all_four_actions(self):
        desired = shortcuts.DEFAULT_SHORTCUTS
        block = shortcuts.render_block(desired)
        self.assertIn('hl.dsp.window.move({ workspace = "special:scratchpad-keeper-left", follow = false })', block)
        self.assertIn('hl.dsp.window.move({ workspace = "special:scratchpad-keeper-right", follow = false })', block)
        self.assertEqual(shortcuts.read_shortcuts(block), {
            key: shortcuts.parse_shortcut(value)[0] for key, value in desired.items()
        })
        with self.assertRaisesRegex(ValueError, "mismatched sides"):
            shortcuts.read_shortcuts(block.replace('special:scratchpad-keeper-left', 'special:scratchpad-keeper-right'))

    def test_new_actions_cannot_conflict_with_other_scratchpad_actions(self):
        symbols = {46: {"L"}, 27: {"R"}}
        with self.assertRaisesRegex(ValueError, "same shortcut"):
            shortcuts.check_conflicts({
                "left": "SUPER + SHIFT + L", "moveLeft": "SUPER + SHIFT + CODE:46",
            }, [], {}, symbols)

    def test_defaults_generate_without_changing_existing_settings(self):
        with tempfile.TemporaryDirectory() as directory:
            config = Path(directory) / "hypr"
            config.mkdir()
            path = config / "bindings.lua"
            original = "-- personal settings\n"
            path.write_text(original)
            responses = {"devices": "{}", "binds": "[]", "configerrors": ""}
            with mock.patch.dict(os.environ, {"XDG_CONFIG_HOME": directory}), \
                 mock.patch.object(sys, "argv", ["shortcuts.py", "defaults"]), \
                 mock.patch.object(shortcuts, "keyboard_map", return_value={46: {"L"}, 27: {"R"}}), \
                 mock.patch.object(shortcuts, "run_hyprctl", side_effect=lambda *args: responses[args[0]]), \
                 contextlib.redirect_stdout(io.StringIO()) as output:
                shortcuts.main()
                result = json.loads(output.getvalue())
                self.assertFalse(result["applied"])
                self.assertEqual(shortcuts.read_shortcuts(result["configuration"]), {
                    key: shortcuts.parse_shortcut(value)[0] for key, value in shortcuts.DEFAULT_SHORTCUTS.items()
                })
                self.assertEqual(path.read_text(), original)
                self.assertEqual(list(config.iterdir()), [path])

    def test_legacy_two_argument_save_preserves_move_shortcuts(self):
        with tempfile.TemporaryDirectory() as directory:
            config = Path(directory) / "hypr"
            config.mkdir()
            path = config / "bindings.lua"
            original = shortcuts.render_block({
                "left": "", "right": "",
                "moveLeft": "SUPER + SHIFT + ALT + L",
                "moveRight": "SUPER + SHIFT + ALT + R",
            })
            path.write_text(original)
            responses = {"devices": "{}", "binds": "[]", "configerrors": ""}
            with mock.patch.dict(os.environ, {"XDG_CONFIG_HOME": directory}), \
                 mock.patch.object(sys, "argv", ["shortcuts.py", "save", "SUPER + F10", ""]), \
                 mock.patch.object(shortcuts, "keyboard_map", return_value={76: {"F10"}, 46: {"L"}, 27: {"R"}}), \
                 mock.patch.object(shortcuts, "run_hyprctl", side_effect=lambda *args: responses[args[0]]), \
                 contextlib.redirect_stdout(io.StringIO()) as output:
                shortcuts.main()
            saved = shortcuts.read_shortcuts(json.loads(output.getvalue())["configuration"])
            self.assertEqual(saved["left"], "SUPER + F10")
            self.assertEqual(saved["moveLeft"], "SHIFT + ALT + SUPER + L")
            self.assertEqual(saved["moveRight"], "SHIFT + ALT + SUPER + R")
            self.assertEqual(path.read_text(), original)

    def test_default_conflicts_never_change_bindings(self):
        with tempfile.TemporaryDirectory() as directory:
            config = Path(directory) / "hypr"
            config.mkdir()
            path = config / "bindings.lua"
            original = "-- personal settings\n"
            path.write_text(original)
            bindings = json.dumps([{"key": "L", "modmask": 65, "description": "Existing action"}])
            responses = {"devices": "{}", "binds": bindings, "configerrors": ""}
            with mock.patch.dict(os.environ, {"XDG_CONFIG_HOME": directory}), \
                 mock.patch.object(sys, "argv", ["shortcuts.py", "defaults"]), \
                 mock.patch.object(shortcuts, "keyboard_map", return_value={46: {"L"}, 27: {"R"}}), \
                 mock.patch.object(shortcuts, "run_hyprctl", side_effect=lambda *args: responses[args[0]]), \
                 contextlib.redirect_stdout(io.StringIO()), \
                 self.assertRaises(SystemExit):
                shortcuts.main()
            self.assertEqual(path.read_text(), original)

    def test_rejects_live_binding_conflicts_without_overwriting(self):
        current = [{"modmask": 72, "key": "LEFT", "description": "Move window to group on left"}]
        with self.assertRaisesRegex(ValueError, "Move window to group on left"):
            shortcuts.check_conflicts(
                {"left": "SUPER + ALT + LEFT", "right": ""}, current, {"left": "", "right": ""}
            )

    def test_detects_symbolic_and_physical_binding_conflicts(self):
        keymap = {10: {"1", "EXCLAM"}, 113: {"LEFT"}}
        with self.assertRaisesRegex(ValueError, "workspace 1"):
            shortcuts.check_conflicts(
                {"left": "SUPER + CODE:10", "right": ""},
                [{"key": "", "keycode": 10, "modmask": 64, "description": "workspace 1"}],
                {"left": "", "right": ""}, keymap,
            )
        with self.assertRaisesRegex(ValueError, "group left"):
            shortcuts.check_conflicts(
                {"left": "SUPER + ALT + CODE:113", "right": ""},
                [{"key": "LEFT", "keycode": 0, "modmask": 72, "description": "group left"}],
                {"left": "", "right": ""}, keymap,
            )
        with self.assertRaisesRegex(ValueError, "same shortcut"):
            shortcuts.check_conflicts(
                {"left": "SUPER + CODE:113", "right": "SUPER + LEFT"},
                [], {"left": "", "right": ""}, keymap,
            )

    def test_own_symbolic_binding_can_be_recaptured_by_physical_key(self):
        keymap = {113: {"LEFT"}}
        previous = {"left": "SUPER + LEFT", "right": ""}
        current = [{"key": "LEFT", "keycode": 0, "modmask": 64, "description": shortcuts.DESCRIPTIONS["left"]}]
        shortcuts.check_conflicts({"left": "SUPER + CODE:113", "right": ""}, current, previous, keymap)

    def test_existing_owned_binding_can_be_retained_but_not_other_bindings(self):
        existing = [{"modmask": 65, "key": "LEFT", "description": shortcuts.DESCRIPTIONS["left"]}]
        previous = {"left": "SHIFT + SUPER + LEFT", "right": ""}
        shortcuts.check_conflicts(previous, existing, previous)
        existing.append({"modmask": 65, "key": "LEFT", "description": "Someone else's action"})
        with self.assertRaisesRegex(ValueError, "Someone else's action"):
            shortcuts.check_conflicts(previous, existing, previous)

    def test_rejects_duplicate_and_invalid_shortcuts(self):
        with self.assertRaisesRegex(ValueError, "same shortcut"):
            shortcuts.check_conflicts(
                {"left": "SUPER + LEFT", "right": "SUPER + LEFT"}, [], {"left": "", "right": ""}
            )
        with self.assertRaises(ValueError):
            shortcuts.parse_shortcut('SUPER + LEFT"); os.execute("bad')

    def test_rejects_modified_managed_block(self):
        content = shortcuts.BEGIN + "\no.bind('unexpected')\n" + shortcuts.END
        with self.assertRaisesRegex(ValueError, "edited"):
            shortcuts.read_shortcuts(content)

    def test_generates_configuration_without_writing_or_reloading(self):
        with tempfile.TemporaryDirectory() as directory:
            config = Path(directory) / "hypr"
            config.mkdir()
            path = config / "bindings.lua"
            original = "-- personal settings\no.bind(\"SUPER + A\", \"App\", \"app\")\n"
            path.write_text(original)
            responses = {"devices": "{}", "binds": "[]", "configerrors": ""}
            with mock.patch.dict(os.environ, {"XDG_CONFIG_HOME": directory}), \
                 mock.patch.object(sys, "argv", ["shortcuts.py", "generate", "SHIFT + CTRL + ALT + SUPER + CODE:114", "SHIFT + ALT + CODE:27"]), \
                 mock.patch.object(shortcuts, "keyboard_map", return_value={114: {"RIGHT"}, 27: {"R"}}), \
                 mock.patch.object(shortcuts, "run_hyprctl", side_effect=lambda *args: responses[args[0]]), \
                 contextlib.redirect_stdout(io.StringIO()) as output:
                shortcuts.main()
            result = json.loads(output.getvalue())["configuration"]
            self.assertIn('"SHIFT + CTRL + ALT + SUPER + code:114"', result)
            self.assertIn('"SHIFT + ALT + code:27"', result)
            self.assertEqual(shortcuts.read_shortcuts(result), {
                "left": "SHIFT + CTRL + ALT + SUPER + CODE:114", "right": "SHIFT + ALT + CODE:27",
                "moveLeft": "", "moveRight": "",
            })
            self.assertEqual(path.read_text(), original)
            self.assertEqual(list(config.iterdir()), [path])

    def test_config_errors_leave_files_unchanged(self):
        with tempfile.TemporaryDirectory() as directory:
            config = Path(directory) / "hypr"
            config.mkdir()
            path = config / "bindings.lua"
            original = "-- personal settings\n"
            path.write_text(original)
            def hyprctl(*args):
                return "invalid configuration" if args[0] == "configerrors" else {"devices": "{}", "binds": "[]"}[args[0]]
            with mock.patch.dict(os.environ, {"XDG_CONFIG_HOME": directory}), \
                 mock.patch.object(sys, "argv", ["shortcuts.py", "save", "SUPER + F10", ""]), \
                 mock.patch.object(shortcuts, "keyboard_map", return_value={76: {"F10"}}), \
                 mock.patch.object(shortcuts, "run_hyprctl", side_effect=hyprctl), \
                 contextlib.redirect_stdout(io.StringIO()), \
                 self.assertRaisesRegex(ValueError, "configuration errors"):
                shortcuts.main()
            self.assertEqual(path.read_text(), original)

    def test_all_helper_modes_preserve_managed_symlinks_and_targets(self):
        for operation in ("read", "check", "generate", "save", "defaults"):
            with self.subTest(operation=operation), tempfile.TemporaryDirectory() as directory:
                config = Path(directory) / "hypr"
                config.mkdir()
                target = Path(directory) / "managed-bindings.lua"
                target.write_text("-- managed config\n")
                path = config / "bindings.lua"
                path.symlink_to(target)
                inode = target.stat().st_ino
                mtime = target.stat().st_mtime_ns
                args = [] if operation in ("read", "defaults") else ["SUPER + SHIFT + L", "SUPER + SHIFT + R"]
                responses = {"devices": "{}", "binds": "[]", "configerrors": ""}
                with mock.patch.dict(os.environ, {"XDG_CONFIG_HOME": directory}), \
                     mock.patch.object(sys, "argv", ["shortcuts.py", operation, *args]), \
                     mock.patch.object(shortcuts, "keyboard_map", return_value={46: {"L"}, 27: {"R"}}), \
                     mock.patch.object(shortcuts, "run_hyprctl", side_effect=lambda *args: responses[args[0]]), \
                     contextlib.redirect_stdout(io.StringIO()):
                    shortcuts.main()
                self.assertTrue(path.is_symlink())
                self.assertEqual(path.readlink(), target)
                self.assertEqual(target.read_text(), "-- managed config\n")
                self.assertEqual(target.stat().st_ino, inode)
                self.assertEqual(target.stat().st_mtime_ns, mtime)
                self.assertEqual(list(config.iterdir()), [path])

    def test_concurrent_edits_are_never_overwritten_on_success_or_failure(self):
        for operation in ("check", "generate", "save", "defaults"):
            for failure in (False, True):
                with self.subTest(operation=operation, failure=failure), tempfile.TemporaryDirectory() as directory:
                    config = Path(directory) / "hypr"
                    config.mkdir()
                    target = Path(directory) / "managed-bindings.lua"
                    target.write_text("-- original\n")
                    path = config / "bindings.lua"
                    path.symlink_to(target)
                    edited = '-- original\no.bind("SUPER + A", "My new action", "app")\n'
                    def hyprctl(*args):
                        if args[0] == "binds":
                            target.write_text(edited)
                            if failure:
                                raise subprocess.TimeoutExpired("hyprctl", 10)
                            return "[]"
                        return {"devices": "{}", "configerrors": ""}[args[0]]
                    args = [] if operation == "defaults" else ["SUPER + SHIFT + L", "SUPER + SHIFT + R"]
                    exception = subprocess.TimeoutExpired if failure else ValueError
                    with mock.patch.dict(os.environ, {"XDG_CONFIG_HOME": directory}), \
                         mock.patch.object(sys, "argv", ["shortcuts.py", operation, *args]), \
                         mock.patch.object(shortcuts, "keyboard_map", return_value={46: {"L"}, 27: {"R"}}), \
                         mock.patch.object(shortcuts, "run_hyprctl", side_effect=hyprctl), \
                         contextlib.redirect_stdout(io.StringIO()), \
                         self.assertRaises(exception):
                        shortcuts.main()
                    self.assertTrue(path.is_symlink())
                    self.assertEqual(target.read_text(), edited)
                    self.assertEqual(list(config.iterdir()), [path])


if __name__ == "__main__":
    unittest.main()
