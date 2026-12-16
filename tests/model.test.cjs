const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const test = require("node:test");

const source = fs.readFileSync(path.join(__dirname, "..", "Model.js"), "utf8");
const model = {};
vm.runInNewContext(source, model, { filename: "Model.js" });
const plain = (value) => JSON.parse(JSON.stringify(value));

test("issue links prefill the installed version using the repository templates", () => {
  for (const kind of ["bug_report", "feature_request"]) {
    const template = fs.readFileSync(path.join(__dirname, "..", ".github", "ISSUE_TEMPLATE", `${kind}.md`), "utf8");
    const url = new URL(model.issueUrl(kind, "2.3.4-beta.1", template));
    assert.equal(url.origin, "https://github.com");
    assert.equal(url.pathname, "/kelmankenberg/Scratchpad-Keeper/issues/new");
    assert.equal(url.searchParams.get("template"), `${kind}.md`);
    const body = url.searchParams.get("body");
    assert.match(body, /### Plugin version\n2\.3\.4-beta\.1/);
    assert.doesNotMatch(body, /plugin-version|^---/);
    assert.match(body, /### (What happened\?|Proposed feature)/);
  }
});

test("issue links reject missing templates, invalid versions, and unknown types", () => {
  assert.throws(() => model.issueUrl("bug_report", "", "<!-- plugin-version -->"), /version/);
  assert.throws(() => model.issueUrl("other", "1.0.0", "<!-- plugin-version -->"), /type/);
  assert.throws(() => model.issueUrl("bug_report", "1.0.0", ""), /template/);
});

test("normalizes desktop ids and rejects unsafe or incomplete records", () => {
  const entry = model.normalizeEntry({
    id: "1",
    name: "Browser",
    desktopId: "org.example.browser.desktop",
    side: "left",
    width: 900,
    height: 700,
    x: 0.25,
    y: 0.5,
  });

  assert.equal(entry.desktopId, "org.example.browser");
  assert.equal(model.normalizeEntry({ ...entry, desktopId: "browser;rm" }), null);
});

test("keeps the existing scratchpad separate from the left and right scratchpads", () => {
  assert.equal(model.workspaceForSide("center"), "scratchpad");
  assert.equal(model.workspaceForSide("left"), "scratchpad-keeper-left");
  assert.equal(model.workspaceForSide("right"), "scratchpad-keeper-right");
  assert.equal(model.workspaceForSide("other"), "");
});

test("moves only a focused window matching the selected app", () => {
  assert.equal(model.windowMatchesApp("foot", "foot", "foot", ""), true);
  assert.equal(model.windowMatchesApp("example-window", "example", "example", ""), true);
  assert.equal(model.windowMatchesApp("FOOT", "foot", "", ""), true);
  assert.equal(model.windowMatchesApp("other-app", "foot", "other-app", ""), false);
  assert.equal(model.windowMatchesApp("", "foot", "", ""), false);
});

test("lists unsaved open windows without duplicating saved windows", () => {
  const saved = [{ windowAppId: "foot" }, { windowAppId: "FOOT" }];
  const windows = [
    { appId: "foot", title: "First terminal" },
    { appId: "Foot", title: "Second terminal" },
    { appId: "foot", title: "Third terminal" },
    { appId: "Spotify", title: "<img src='https://invalid.example/'>" },
    { appId: "", title: "Unnamed app" },
  ];
  assert.deepEqual(plain(model.unmatchedWindows(saved, windows)), windows.slice(2));
  assert.deepEqual(plain(model.unmatchedWindows([{ windowAppId: "" }], windows)), windows);
});

test("records physical keys with modifiers and rejects bare or invalid keys", () => {
  assert.equal(model.capturedShortcut(113, { superKey: true, alt: true }), "ALT + SUPER + CODE:113");
  assert.equal(model.capturedShortcut(10, { ctrl: true }), "CTRL + CODE:10");
  assert.equal(model.capturedShortcut(10, {}), "");
  assert.equal(model.capturedShortcut(0, { superKey: true }), "");
});

test("clamps restored geometry to the monitor and honors left and right sides", () => {
  const monitor = { x: 1920, y: 0, width: 1920, height: 1080 };
  const base = { width: 900, height: 700, x: 0.5, y: 0.5 };

  assert.deepEqual(
    plain(model.geometryFor({ ...base, side: "left" }, monitor, 12)),
    { x: 1932, y: 190, width: 900, height: 700 },
  );
  assert.deepEqual(
    plain(model.geometryFor({ ...base, side: "right" }, monitor, 12)),
    { x: 2928, y: 190, width: 900, height: 700 },
  );
  assert.deepEqual(
    plain(model.geometryFor({ ...base, side: "center" }, monitor, 12)),
    { x: 2430, y: 190, width: 900, height: 700 },
  );
  assert.deepEqual(
    plain(model.geometryFor({ ...base, side: "center", x: 0.25, y: 0.25 }, monitor, 12)),
    { x: 2175, y: 95, width: 900, height: 700 },
  );
});

test("respects reserved bar areas on scaled and rotated monitors", () => {
  assert.deepEqual(plain(model.monitorWorkArea({
    x: 0, y: 0, width: 1920, height: 1080, scale: 1, reserved: [0, 26, 0, 0],
  })), { x: 0, y: 26, width: 1920, height: 1054 });
  assert.deepEqual(plain(model.monitorWorkArea({
    x: 1920, y: -300, width: 1920, height: 1080, scale: 1.25,
    transform: 1, reserved: [0, 30, 10, 20],
  })), { x: 1920, y: -270, width: 854, height: 1486 });
  assert.deepEqual(plain(model.monitorWorkArea({
    x: -2560, y: 100, width: 2560, height: 1440, reserved: [40, 0, 10, 30],
  })), { x: -2520, y: 100, width: 2510, height: 1410 });
});

test("requires complete monitor metadata before moving windows", () => {
  const monitor = { id: 0, x: 0, y: 0, width: 1920, height: 1080, scale: 1,
    reserved: [0, 26, 0, 0], focused: true, specialWorkspace: { name: "" } };
  assert.equal(model.validMonitors([monitor]), true);
  assert.equal(model.validMonitors([{ ...monitor, reserved: undefined }]), false);
  assert.equal(model.validMonitors([{ ...monitor, width: 0 }]), false);
  assert.equal(model.validMonitors([{ ...monitor, focused: false }]), false);
  assert.equal(model.validMonitors([{ ...monitor, specialWorkspace: null }]), false);
});

test("keeps restored and existing windows outside the bar and screen edges", () => {
  const area = model.monitorWorkArea({
    x: 0, y: 0, width: 1920, height: 1080, reserved: [0, 26, 0, 0],
  });
  assert.deepEqual(plain(model.geometryFor({
    side: "left", width: 1920, height: 1080, x: 0, y: 0,
  }, area, 5)), { x: 5, y: 58, width: 1910, height: 990 });
  assert.deepEqual(plain(model.constrainGeometry({
    x: 5, y: 0, width: 917, height: 1060,
  }, area, 5)), { x: 5, y: 31, width: 917, height: 1044 });
  assert.deepEqual(plain(model.constrainGeometry({
    x: 5, y: 38, width: 917, height: 1030,
  }, area, 5)), { x: 5, y: 38, width: 917, height: 1030 });
  assert.deepEqual(plain(model.constrainGeometry({
    x: 5, y: 38, width: 917, height: 1030,
  }, area, 5, model.SIDE_VERTICAL_GAP)), { x: 5, y: 58, width: 917, height: 990 });
  const rightArea = model.monitorWorkArea({
    x: -2560, y: 100, width: 2560, height: 1440, reserved: [40, 0, 10, 30],
  });
  assert.deepEqual(plain(model.geometryFor({
    side: "right", width: 900, height: 700, x: 0, y: 1,
  }, rightArea, 10)), { x: -920, y: 778, width: 900, height: 700 });
});
