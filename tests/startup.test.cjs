const assert = require("node:assert/strict");
const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { pathToFileURL } = require("node:url");

test("loads saved placeholders before the plugin becomes ready", (t) => {
  const shellDir = path.join(process.env.OMARCHY_PATH || "/usr/share/omarchy", "shell");
  if (!process.env.WAYLAND_DISPLAY || !fs.existsSync(path.join(shellDir, "Ui"))) {
    t.skip("requires a Wayland session and the Omarchy shell");
    return;
  }
  if (spawnSync("quickshell", ["--version"]).error) {
    t.skip("requires quickshell");
    return;
  }

  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "scratchpad-startup-"));
  const config = path.join(tmp, "config");
  const data = path.join(tmp, "data");
  const stateDir = path.join(data, "omarchy", "plugins", "kel.scratchpad-keeper");
  const statePath = path.join(stateDir, "scratchpads.json");
  fs.mkdirSync(config);
  fs.mkdirSync(stateDir, { recursive: true });
  const links = fs.readdirSync(shellDir).filter((name) => name !== "shell.qml");
  try {
    for (const name of links) fs.symlinkSync(path.join(shellDir, name), path.join(config, name));
    fs.copyFileSync(path.join(__dirname, "startup-harness.qml"), path.join(config, "shell.qml"));
    const entry = { id: "1", name: "Test", desktopId: "example", windowAppId: "foot",
      width: 200, height: 200, x: 0.5, y: 0.5 };
    fs.writeFileSync(statePath, JSON.stringify({
      schemaVersion: 1,
      entries: [{ ...entry, side: "left" }, { ...entry, id: "2", side: "right" }],
    }));
    const result = spawnSync("quickshell", ["--no-color", "--path", config], {
      encoding: "utf8",
      timeout: 15000,
      env: { ...process.env, QT_QPA_PLATFORM: "wayland", XDG_DATA_HOME: data,
        SCRATCHPAD_TEST_MONITORS: process.env.HYPRLAND_INSTANCE_SIGNATURE ? "1" : "0",
        SCRATCHPAD_TEST_PLUGIN: pathToFileURL(path.join(__dirname, "..", "BarWidget.qml")).href },
    });
    assert.equal(result.status, 0, result.stderr || result.error?.message);
    assert.match(result.stdout + result.stderr, /STORAGE_PASS/);
    assert.doesNotMatch(result.stdout + result.stderr, /STORAGE_FAIL/);
  } finally {
    fs.unlinkSync(statePath);
    fs.unlinkSync(path.join(config, "shell.qml"));
    for (const name of links) fs.unlinkSync(path.join(config, name));
    fs.rmdirSync(config);
    fs.rmdirSync(stateDir);
    fs.rmdirSync(path.dirname(stateDir));
    fs.rmdirSync(path.dirname(path.dirname(stateDir)));
    fs.rmdirSync(data);
    fs.rmdirSync(tmp);
  }
});
