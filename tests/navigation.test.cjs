const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

const qml = fs.readFileSync(path.join(__dirname, "..", "BarWidget.qml"), "utf8");
const navigation = qml.slice(qml.indexOf("  function toggleHelp("),
  qml.indexOf("  function entriesForSide("));

test("Help and Settings are mutually exclusive and cancel shortcut capture", () => {
  const operations = [];
  const context = {
    helpOpen: false,
    settingsOpen: true,
    captureSide: "left",
    runShortcutHelper(operation) { operations.push(operation); },
  };
  vm.runInNewContext(navigation, context);
  context.toggleHelp();
  assert.equal(context.helpOpen, true);
  assert.equal(context.settingsOpen, false);
  assert.equal(context.captureSide, "");
  context.toggleSettings();
  assert.equal(context.helpOpen, false);
  assert.equal(context.settingsOpen, true);
  assert.deepEqual(operations, ["read"]);
  context.toggleSettings();
  assert.equal(context.settingsOpen, false);
  assert.deepEqual(operations, ["read"]);
  context.toggleHelp();
  context.toggleHelp();
  assert.equal(context.helpOpen, false);
  assert.equal(context.settingsOpen, false);
});
