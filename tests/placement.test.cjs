const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

const qml = fs.readFileSync(path.join(__dirname, "..", "BarWidget.qml"), "utf8");
const placement = qml.slice(qml.indexOf("  function placeWindowWithMonitors("),
  qml.indexOf("  function pollForLaunchedWindow("));

function harness(visible = false) {
  const commands = [];
  const text = { arg() { return this; } };
  const context = {
    Hyprland: { dispatch(command) { commands.push(command); } },
    Model: { workspaceForSide(side) { return `scratchpad-keeper-${side}`; } },
    strings: { t() { return text; } },
    sideVisible() { return visible; },
    console,
  };
  vm.runInNewContext(placement, context);
  return { context, commands };
}

test("toggling empty scratchpads never launches or restores saved apps", () => {
  const toggle = qml.slice(qml.indexOf("  function toggleSideWithMonitors("),
    qml.indexOf("  function launchPlaceholder("));
  const { context, commands } = harness();
  context.entries = [{ side: "right", desktopId: "thunar" }];
  context.pendingLaunch = { side: "left" };
  vm.runInNewContext(toggle, context);
  for (const side of ["left", "right"]) context.toggleSideWithMonitors(side);
  assert.deepEqual(commands, [
    'hl.dsp.workspace.toggle_special("scratchpad-keeper-left")',
    'hl.dsp.workspace.toggle_special("scratchpad-keeper-right")',
  ]);
});

test("new side scratchpad windows join native tiling without manual sizing or fullscreen changes", () => {
  for (const side of ["left", "right"]) {
    const { context, commands } = harness();
    assert.equal(context.placeWindowWithMonitors(
      { side, name: "Terminal" },
      { address: "123abc", workspace: { name: "1" }, lastIpcObject: { fullscreen: 2 } },
      true,
    ), true);
    assert.equal(commands.length, 3);
    assert.match(commands[0], /float\(\{ action = "off"/);
    assert.match(commands[1], new RegExp(`workspace = "special:scratchpad-keeper-${side}"`));
    assert.match(commands[2], /toggle_special/);
    assert.doesNotMatch(commands.join("\n"), /resize|fullscreen/);
  }
});

test("reopening an existing side window preserves its fullscreen and floating state", () => {
  for (const visible of [true, false]) {
    const { context, commands } = harness(visible);
    context.placeWindowWithMonitors(
      { side: "right", name: "Terminal" },
      { address: "123abc", workspace: { name: "special:scratchpad-keeper-right" },
        lastIpcObject: { fullscreen: 2, floating: true } },
      true,
    );
    assert.equal(commands.length, visible ? 0 : 1);
    assert.doesNotMatch(commands.join("\n"), /float\(|resize|fullscreen/);
  }
});
