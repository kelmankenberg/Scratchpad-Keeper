import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

BarWidget {
  id: root
  moduleName: "kel.scratchpad-keeper"
  readonly property string scratchpadIcon: "󰚹"

  readonly property string home: Quickshell.env("HOME")
  readonly property string dataHome: {
    var configured = Quickshell.env("XDG_DATA_HOME")
    return configured && configured.charAt(0) === "/" ? configured : home + "/.local/share"
  }
  readonly property string stateDirectory: dataHome + "/omarchy/plugins/kel.scratchpad-keeper"
  readonly property string statePath: stateDirectory + "/scratchpads.json"
  readonly property var appEntries: DesktopEntries.applications ? DesktopEntries.applications.values : []
  readonly property var appOptions: {
    var result = []
    for (var i = 0; i < appEntries.length; i++) {
      var entry = appEntries[i]
      var id = Model.normalizeDesktopId(entry.id)
      var label = Model.cleanText(entry.name || id, Model.MAX_NAME_LENGTH)
      if (id && label && !entry.noDisplay && !entry.hidden) result.push({ value: id, label: label })
    }
    return result
  }

  property var entries: []
  property bool statePrepared: false
  property bool storeReady: false
  property bool opened: false
  property string selectedSide: "center"
  property string selectedDesktopId: ""
  property string focusedWindowAddress: ""
  property var capturedGeometry: null
  property string statusMessage: ""
  property bool stateWritePending: false
  property var pendingEntries: null
  property var pendingMove: null
  property var pendingLaunch: null
  property var launchAddresses: []
  property var launchActiveToplevel: null
  property int launchPolls: 0
  property bool settingsOpen: false
  property bool helpOpen: false
  property string pluginVersion: ""
  property string bugTemplate: ""
  property string featureTemplate: ""
  property string shortcutStatus: ""
  property string shortcutOperation: ""
  property string captureSide: ""
  property string leftShortcutValue: ""
  property string rightShortcutValue: ""
  property string moveLeftShortcutValue: ""
  property string moveRightShortcutValue: ""
  property string leftShortcutDisplay: ""
  property string rightShortcutDisplay: ""
  property string moveLeftShortcutDisplay: ""
  property string moveRightShortcutDisplay: ""
  property var shortcutDefaults: ({})
  property bool shortcutsValid: false
  property string generatedShortcutBlock: ""
  property var monitorSnapshot: []
  property var monitorRequests: []
  property bool monitorRequestActive: false

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  function open() {
    if (!storeReady) return
    var window = findFocusedWindow()
    focusedWindowAddress = window ? String(window.address || "") : ""
    Hyprland.refreshToplevels()
    withMonitors(function(ready) { if (ready) opened = true })
  }

  function close() {
    captureSide = ""
    opened = false
  }

  function toggle() {
    if (opened) close()
    else open()
  }

  function toggleHelp() {
    helpOpen = !helpOpen
    settingsOpen = false
    captureSide = ""
  }

  function toggleSettings() {
    settingsOpen = !settingsOpen
    helpOpen = false
    captureSide = ""
    if (settingsOpen) runShortcutHelper("read")
  }

  function submitIssue(kind) {
    try {
      var template = kind === "bug_report" ? bugTemplate : featureTemplate
      var url = Model.issueUrl(kind, pluginVersion, template)
      Quickshell.execDetached(["xdg-open", url])
    } catch (error) {
      console.warn("scratchpad-keeper: could not open issue template", error)
      notify(strings.t("issueUnavailable"))
    }
  }

  function entriesForSide(side) {
    return entries.filter(function(entry) { return entry.side === side })
  }

  function otherWindowsForSide(side) {
    var workspace = "special:" + Model.workspaceForSide(side)
    var windows = Hyprland.toplevels ? Hyprland.toplevels.values : []
    var result = []
    for (var i = 0; i < windows.length; i++) {
      var window = windows[i]
      if (!window.workspace || window.workspace.name !== workspace) continue
      var appId = Model.cleanText(windowAppId(window), Model.MAX_APP_ID_LENGTH)
      var title = Model.cleanText(window.title || "", Model.MAX_NAME_LENGTH)
      result.push({ appId: appId, title: title })
    }
    return Model.unmatchedWindows(entriesForSide(side), result)
  }

  function desktopEntry(id) {
    for (var i = 0; i < appEntries.length; i++) {
      if (Model.normalizeDesktopId(appEntries[i].id) === id) return appEntries[i]
    }
    return null
  }

  function desktopIdForWindow(appId) {
    var actual = String(appId || "")
    if (!actual) return ""
    for (var i = 0; i < appEntries.length; i++) {
      var entry = appEntries[i]
      var id = Model.normalizeDesktopId(entry.id)
      if (id === actual || String(entry.startupClass || entry.startupWMClass || "") === actual) return id
      var commandLine = Array.isArray(entry.command) ? entry.command.join(" ") : String(entry.exec || "")
      if (commandLine.indexOf("--app-id=" + actual) !== -1) return id
    }
    return ""
  }

  function monitorBounds(monitorId) {
    var monitors = monitorSnapshot
    for (var i = 0; i < monitors.length; i++) {
      if (monitorId !== undefined && Number(monitors[i].id) === Number(monitorId))
        return Model.monitorWorkArea(monitors[i])
    }
    for (var j = 0; j < monitors.length; j++)
      if (monitors[j].focused) return Model.monitorWorkArea(monitors[j])
    return null
  }

  function withMonitors(callback) {
    monitorRequests = monitorRequests.concat([callback])
    startMonitorRequest()
  }

  function startMonitorRequest() {
    if (monitorRequestActive || !monitorRequests.length) return
    monitorRequestActive = true
    monitorProcess.running = true
  }

  function findFocusedWindow() {
    if (Hyprland.activeToplevel) return Hyprland.activeToplevel
    var active = ToplevelManager.activeToplevel
    if (!active) return null
    var windows = Hyprland.toplevels ? Hyprland.toplevels.values : []
    for (var i = 0; i < windows.length; i++) {
      if (windows[i].wayland === active) return windows[i]
    }
    return null
  }

  function windowByAddress(address) {
    var windows = Hyprland.toplevels ? Hyprland.toplevels.values : []
    for (var i = 0; i < windows.length; i++) {
      if (String(windows[i].address || "") === address) return windows[i]
    }
    return null
  }

  function windowAppId(window) {
    var info = window && window.lastIpcObject ? window.lastIpcObject : {}
    return String(window && window.wayland && window.wayland.appId || info.class || "")
  }

  function geometryForWindow(window) {
    var info = window.lastIpcObject || {}
    var at = info.at || []
    var size = info.size || []
    var bounds = monitorBounds(info.monitor)
    if (!bounds) return null
    var width = Number(size[0]) || 0
    var height = Number(size[1]) || 0
    if (width < 100 || height < 100) return null
    return {
      width: width,
      height: height,
      x: Math.max(0, Math.min(1, (Number(at[0]) - bounds.x) / Math.max(1, bounds.width - width))),
      y: Math.max(0, Math.min(1, (Number(at[1]) - bounds.y) / Math.max(1, bounds.height - height)))
    }
  }

  function captureFocusedWindow() {
    var window = windowByAddress(focusedWindowAddress)
    if (!window || !(capturedGeometry = geometryForWindow(window))) {
      statusMessage = strings.t("windowNotFound")
      return
    }

    var matchedId = desktopIdForWindow(windowAppId(window))
    if (matchedId) {
      selectedDesktopId = matchedId
      var app = desktopEntry(matchedId)
      if (app) nameField.text = Model.cleanText(app.name || matchedId, Model.MAX_NAME_LENGTH)
      statusMessage = strings.t("captured")
    } else {
      statusMessage = strings.t("capturedNoApp")
    }
  }

  function saveEntries(nextEntries, move) {
    if (!storeReady || stateWritePending) {
      statusMessage = strings.t("stateUnavailable")
      return false
    }
    pendingEntries = Model.normalizeEntries(nextEntries)
    if (pendingEntries.length !== nextEntries.length) {
      pendingEntries = null
      statusMessage = strings.t("invalidPlaceholder")
      return false
    }
    pendingMove = move || null
    stateWritePending = true
    stateFile.setText(JSON.stringify({ schemaVersion: 1, entries: pendingEntries }, null, 2) + "\n")
    return true
  }

  function addPlaceholder() {
    var app = desktopEntry(selectedDesktopId)
    if (!app) {
      statusMessage = strings.t("chooseApp")
      return
    }
    if (entries.length >= Model.MAX_ENTRIES) {
      statusMessage = strings.t("limitReached")
      return
    }

    var window = windowByAddress(focusedWindowAddress)
    if (!window) {
      statusMessage = strings.t("windowNotFound")
      return
    }
    var appId = windowAppId(window)
    var matchedId = desktopIdForWindow(appId)
    if (!Model.windowMatchesApp(appId, selectedDesktopId, matchedId, app.startupClass)) {
      statusMessage = strings.t("windowAppMismatch")
      return
    }

    var geometry = capturedGeometry || geometryForWindow(window)
    if (!geometry) {
      statusMessage = strings.t("windowNotFound")
      return
    }
    var name = Model.cleanText(nameField.text || app.name || selectedDesktopId, Model.MAX_NAME_LENGTH)
    if (!name) name = Model.cleanText(app.name || selectedDesktopId, Model.MAX_NAME_LENGTH)

    var record = {
      id: String(Date.now()) + "-" + String(entries.length),
      name: name,
      desktopId: selectedDesktopId,
      windowAppId: appId,
      side: selectedSide,
      width: geometry.width,
      height: geometry.height,
      x: geometry.x,
      y: geometry.y
    }
    if (saveEntries(entries.concat([record]), { entry: record, address: focusedWindowAddress })) {
      capturedGeometry = null
    }
  }

  function removePlaceholder(id) {
    var next = entries.filter(function(entry) { return entry.id !== id })
    saveEntries(next, null)
  }

  function existingWindow(entry) {
    if (!entry.windowAppId) return null
    var windows = Hyprland.toplevels ? Hyprland.toplevels.values : []
    for (var i = 0; i < windows.length; i++) {
      var appId = windowAppId(windows[i])
      var workspace = windows[i].workspace ? String(windows[i].workspace.name || "") : ""
      if (appId === entry.windowAppId && workspace === "special:" + Model.workspaceForSide(entry.side)) return windows[i]
    }
    return null
  }

  function sideVisible(side) {
    for (var i = 0; i < monitorSnapshot.length; i++) {
      var monitor = monitorSnapshot[i]
      if (monitor.focused)
        return !!monitor.specialWorkspace && monitor.specialWorkspace.name === "special:" + Model.workspaceForSide(side)
    }
    return false
  }

  function notify(message) {
    statusMessage = message
    Quickshell.execDetached(["omarchy-notification-send", strings.t("title"), message])
  }

  function toggleSide(side) {
    if (side !== "left" && side !== "right") return
    if (!storeReady) {
      notify(strings.t("stateUnavailable"))
      return
    }
    withMonitors(function(ready) { if (ready) toggleSideWithMonitors(side) })
  }

  function toggleSideWithMonitors(side) {
    Hyprland.dispatch('hl.dsp.workspace.toggle_special("' + Model.workspaceForSide(side) + '")')
  }

  function launchPlaceholder(entry) {
    if (pendingLaunch) {
      statusMessage = strings.t("alreadyOpening")
      return
    }
    if (!desktopEntry(entry.desktopId)) {
      statusMessage = strings.t("appUnavailable")
      return
    }
    opened = false
    var current = existingWindow(entry)
    if (current) {
      placeWindow(entry, current, true, function(placed) {
        if (placed && current.wayland) current.wayland.activate()
      })
      return
    }

    if (!beginLaunch(entry)) statusMessage = strings.t("appUnavailable")
  }

  function beginLaunch(entry) {
    if (!desktopEntry(entry.desktopId)) return false
    launchAddresses = []
    var windows = Hyprland.toplevels ? Hyprland.toplevels.values : []
    for (var i = 0; i < windows.length; i++) launchAddresses.push(String(windows[i].address || ""))
    pendingLaunch = entry
    launchActiveToplevel = ToplevelManager.activeToplevel
    launchPolls = 0
    statusMessage = strings.t("launching").arg(entry.name)
    launchTimer.restart()
    if (!launchApp(entry)) {
      pendingLaunch = null
      launchTimer.stop()
      return false
    }
    return true
  }

  function launchApp(entry) {
    var app = desktopEntry(entry.desktopId)
    if (!app) return false

    if (app.runInTerminal && Array.isArray(app.command)) {
      var command = app.command.filter(function(word) { return !/^%[a-zA-Z]$/.test(String(word)) })
      if (command.length === 0) return false
      Quickshell.execDetached(["omarchy-launch-tui"].concat(command))
    } else {
      Quickshell.execDetached(["uwsm-app", "--", "gtk-launch", "--", entry.desktopId + ".desktop"])
    }
    return true
  }

  function placeWindow(entry, window, show, done) {
    if (!window) {
      if (done) done(false)
      return
    }
    var originalAddress = String(window.address || "")
    withMonitors(function(ready) {
      var current = ready ? windowByAddress(originalAddress) : null
      var placed = current ? placeWindowWithMonitors(entry, current, show) : false
      if (ready && !current) notify(strings.t("savedWindowGone"))
      if (done) done(placed)
    })
  }

  function placeWindowWithMonitors(entry, window, show) {
    var address = String(window.address || "")
    if (address.indexOf("0x") !== 0) address = "0x" + address
    if (!/^0x[0-9a-f]+$/i.test(address)) {
      console.warn("scratchpad-keeper: refusing to dispatch to an invalid window address")
      statusMessage = strings.t("windowNotFound")
      return false
    }
    var info = window.lastIpcObject || {}
    var workspace = Model.workspaceForSide(entry.side)
    if (!workspace) return false
    if (entry.side === "left" || entry.side === "right") {
      var sideSelector = 'window = "address:' + address + '"'
      var alreadyPlaced = window.workspace && window.workspace.name === "special:" + workspace
      if (!alreadyPlaced) {
        Hyprland.dispatch('hl.dsp.window.float({ action = "off", ' + sideSelector + ' })')
        Hyprland.dispatch('hl.dsp.window.move({ workspace = "special:' + workspace + '", follow = false, ' + sideSelector + ' })')
      }
      if (show && !sideVisible(entry.side))
        Hyprland.dispatch('hl.dsp.workspace.toggle_special("' + workspace + '")')
      statusMessage = strings.t("arranged").arg(entry.name).arg(strings.t("side." + entry.side))
      return true
    }
    var bounds = monitorBounds(info.monitor)
    if (!bounds) {
      notify(strings.t("monitorUnavailable"))
      return false
    }
    var target = Model.geometryFor(entry, bounds, Style.gapsOut)
    var selector = 'window = "address:' + address + '"'
    if (info.fullscreen) {
      Hyprland.dispatch('hl.dsp.window.fullscreen({ mode = "fullscreen", action = "unset", ' + selector + ' })')
      Hyprland.dispatch('hl.dsp.window.fullscreen({ mode = "maximized", action = "unset", ' + selector + ' })')
    }
    Hyprland.dispatch('hl.dsp.window.float({ action = "on", ' + selector + ' })')
    Hyprland.dispatch('hl.dsp.window.move({ workspace = "special:' + workspace + '", follow = false, ' + selector + ' })')
    Hyprland.dispatch('hl.dsp.window.resize({ x = ' + target.width + ', y = ' + target.height + ', relative = false, ' + selector + ' })')
    Hyprland.dispatch('hl.dsp.window.move({ x = ' + target.x + ', y = ' + target.y + ', relative = false, ' + selector + ' })')
    if (show && !sideVisible(entry.side))
      Hyprland.dispatch('hl.dsp.workspace.toggle_special("' + workspace + '")')
    statusMessage = strings.t("arranged").arg(entry.name).arg(strings.t("side." + entry.side.toLowerCase()))
    return true
  }

  function pollForLaunchedWindow() {
    if (!pendingLaunch) {
      launchTimer.stop()
      return
    }
    Hyprland.refreshToplevels()
    var windows = Hyprland.toplevels ? Hyprland.toplevels.values : []
    var matchedWindow = null
    for (var i = 0; i < windows.length; i++) {
      var address = String(windows[i].address || "")
      if (launchAddresses.indexOf(address) !== -1) continue
      var appId = windowAppId(windows[i])
      if (appId && appId === pendingLaunch.windowAppId) {
        matchedWindow = windows[i]
        break
      }
    }
    launchPolls++
    var active = ToplevelManager.activeToplevel
    if (active && active !== launchActiveToplevel) {
      for (var j = 0; j < windows.length; j++) {
        if (windows[j].wayland !== active) continue
        var activeAppId = String(active.appId || "")
        if (activeAppId && activeAppId === pendingLaunch.windowAppId) {
          matchedWindow = windows[j]
          break
        }
      }
    }
    if (matchedWindow) {
      var entry = pendingLaunch
      pendingLaunch = null
      launchActiveToplevel = null
      launchTimer.stop()
      placeWindow(entry, matchedWindow, true)
      return
    }
    if (launchPolls >= 25) {
      pendingLaunch = null
      launchActiveToplevel = null
      launchTimer.stop()
      statusMessage = strings.t("launchFailed")
    }
  }

  function runShortcutHelper(operation) {
    if (shortcutProcess.running) return
    shortcutOperation = operation
    shortcutStatus = ""
    shortcutsValid = false
    generatedShortcutBlock = ""
    var script = decodeURIComponent(String(Qt.resolvedUrl("shortcuts.py")).replace(/^file:\/\//, ""))
    shortcutProcess.command = operation === "read"
      ? ["python3", script, "read"]
      : ["python3", script, operation, leftShortcutValue, rightShortcutValue,
         moveLeftShortcutValue, moveRightShortcutValue]
    shortcutProcess.running = true
  }

  function shortcutDisplay(action) {
    if (action === "left") return leftShortcutDisplay
    if (action === "right") return rightShortcutDisplay
    if (action === "moveLeft") return moveLeftShortcutDisplay
    return moveRightShortcutDisplay
  }

  function setShortcut(action, value, display) {
    if (action === "left") {
      leftShortcutValue = value
      leftShortcutDisplay = display
    } else if (action === "right") {
      rightShortcutValue = value
      rightShortcutDisplay = display
    } else if (action === "moveLeft") {
      moveLeftShortcutValue = value
      moveLeftShortcutDisplay = display
    } else if (action === "moveRight") {
      moveRightShortcutValue = value
      moveRightShortcutDisplay = display
    }
  }

  function useShortcutDefaults() {
    var actions = ["left", "right", "moveLeft", "moveRight"]
    for (var i = 0; i < actions.length; i++) {
      var value = String(shortcutDefaults[actions[i]] || "")
      setShortcut(actions[i], value, value)
    }
    runShortcutHelper("check")
  }

  function startCapture(side) {
    if (shortcutProcess.running) return
    captureSide = side
    shortcutStatus = ""
    captureFocus.forceActiveFocus()
    Qt.callLater(function() {
      if (root.captureSide === side) captureFocus.forceActiveFocus()
    })
    captureTimeout.restart()
  }

  function finishCapture(event) {
    if (!captureSide || !shortcutInhibitor.active) return
    event.accepted = true
    if (event.isAutoRepeat) return
    if (event.key === Qt.Key_Escape && event.modifiers === Qt.NoModifier) {
      captureSide = ""
      return
    }
    if (event.key === Qt.Key_Shift || event.key === Qt.Key_Control
        || event.key === Qt.Key_Alt || event.key === Qt.Key_Meta
        || event.key === Qt.Key_Super_L || event.key === Qt.Key_Super_R) return
    var shortcut = Model.capturedShortcut(event.nativeScanCode, {
      shift: !!(event.modifiers & Qt.ShiftModifier),
      ctrl: !!(event.modifiers & Qt.ControlModifier),
      alt: !!(event.modifiers & Qt.AltModifier),
      superKey: !!(event.modifiers & Qt.MetaModifier)
    })
    if (!shortcut) {
      shortcutStatus = strings.t("shortcutNeedsModifier")
      return
    }
    setShortcut(captureSide, shortcut, shortcut)
    captureSide = ""
    runShortcutHelper("check")
  }

  ShortcutInhibitor {
    id: shortcutInhibitor
    window: panel
    enabled: root.opened && root.settingsOpen && root.captureSide !== ""
    onActiveChanged: {
      if (active) {
        Qt.callLater(function() {
          if (root.captureSide) captureFocus.forceActiveFocus()
        })
      } else if (root.captureSide) {
        root.captureSide = ""
        root.shortcutStatus = strings.t("captureUnavailable")
      }
    }
    onCancelled: {
      if (root.captureSide) {
        root.captureSide = ""
        root.shortcutStatus = strings.t("captureUnavailable")
      }
    }
  }

  Timer {
    id: captureTimeout
    interval: 2000
    onTriggered: {
      if (root.captureSide && (!shortcutInhibitor.active || !captureFocus.activeFocus)) {
        root.captureSide = ""
        root.shortcutStatus = strings.t("captureUnavailable")
      }
    }
  }

  Process {
    id: shortcutProcess
    stdout: StdioCollector { id: shortcutOutput; waitForEnd: true }
    stderr: StdioCollector { id: shortcutError; waitForEnd: true }
    onExited: function(exitCode) {
      try {
        var result = JSON.parse(String(shortcutOutput.text || "{}"))
        if (exitCode !== 0 || result.error) {
          root.shortcutStatus = result.error || String(shortcutError.text || strings.t("shortcutError"))
          return
        }
        var actions = ["left", "right", "moveLeft", "moveRight"]
        for (var i = 0; i < actions.length; i++) {
          var action = actions[i]
          root.setShortcut(action, result[action] || "", result[action + "Display"] || result[action] || "")
        }
        if (result.defaults) root.shortcutDefaults = result.defaults
        if (root.shortcutOperation === "read") {
          Qt.callLater(function() { root.runShortcutHelper("check") })
        } else {
          root.shortcutsValid = true
          root.generatedShortcutBlock = result.configuration || ""
          root.shortcutStatus = root.shortcutOperation === "generate"
            ? strings.t("shortcutsGenerated") : strings.t("shortcutsAvailable")
        }
      } catch (error) {
        root.shortcutStatus = strings.t("shortcutError")
        console.warn("scratchpad-keeper: shortcut settings failed", error)
      }
    }
  }

  FileView {
    path: Qt.resolvedUrl("manifest.json")
    preload: true
    printErrors: true
    onLoaded: {
      try {
        var manifest = JSON.parse(text())
        if (manifest.id !== "kel.scratchpad-keeper"
            || !/^[0-9]+\.[0-9]+\.[0-9]+(?:[-+][A-Za-z0-9.-]+)?$/.test(manifest.version))
          throw new Error("Invalid plugin manifest version")
        root.pluginVersion = manifest.version
      } catch (error) {
        console.warn("scratchpad-keeper: could not read plugin version", error)
        root.statusMessage = strings.t("issueUnavailable")
      }
    }
    onLoadFailed: {
      root.statusMessage = strings.t("issueUnavailable")
      console.warn("scratchpad-keeper: could not load manifest")
    }
  }

  FileView {
    path: Qt.resolvedUrl(".github/ISSUE_TEMPLATE/bug_report.md")
    preload: true
    printErrors: true
    onLoaded: root.bugTemplate = text()
    onLoadFailed: {
      root.statusMessage = strings.t("issueUnavailable")
      console.warn("scratchpad-keeper: could not load bug template")
    }
  }

  FileView {
    path: Qt.resolvedUrl(".github/ISSUE_TEMPLATE/feature_request.md")
    preload: true
    printErrors: true
    onLoaded: root.featureTemplate = text()
    onLoadFailed: {
      root.statusMessage = strings.t("issueUnavailable")
      console.warn("scratchpad-keeper: could not load feature template")
    }
  }

  FileView {
    id: stateFile
    path: root.statePath
    preload: root.statePrepared
    watchChanges: true
    printErrors: true
    onFileChanged: reload()
    onLoaded: {
      root.entries = Model.parseEntries(text())
      root.storeReady = true
    }
    onLoadFailed: function(error) {
      root.storeReady = false
      root.statusMessage = strings.t("stateUnavailable")
      console.warn("scratchpad-keeper: could not read placeholders", error)
    }
    onSaved: {
      var move = root.pendingMove
      root.entries = root.pendingEntries || []
      root.pendingEntries = null
      root.pendingMove = null
      root.stateWritePending = false
      if (!move) return
      var window = root.windowByAddress(move.address)
      if (!window) {
        root.statusMessage = strings.t("savedWindowGone")
        return
      }
      root.placeWindow(move.entry, window, true)
    }
    onSaveFailed: function(error) {
      root.pendingEntries = null
      root.pendingMove = null
      root.stateWritePending = false
      root.statusMessage = strings.t("stateUnavailable")
      console.warn("scratchpad-keeper: could not save placeholders", error)
      reload()
    }
  }

  ShellIpc {
    target: "kel.scratchpad-keeper"
    function toggleLeft(): void { root.toggleSide("left") }
    function toggleRight(): void { root.toggleSide("right") }
  }

  Process {
    id: monitorProcess
    command: ["hyprctl", "-j", "monitors"]
    stdout: StdioCollector { id: monitorOutput; waitForEnd: true }
    stderr: StdioCollector { id: monitorError; waitForEnd: true }
    onExited: function(exitCode) {
      var callback = root.monitorRequests[0]
      root.monitorRequests = root.monitorRequests.slice(1)
      var ready = false
      try {
        var result = JSON.parse(String(monitorOutput.text || ""))
        if (exitCode !== 0 || !Model.validMonitors(result))
          throw new Error("invalid monitor response: " + String(monitorError.text || exitCode))
        root.monitorSnapshot = result
        ready = true
      } catch (error) {
        root.monitorSnapshot = []
        console.warn("scratchpad-keeper: could not read monitor geometry", error)
        root.notify(strings.t("monitorUnavailable"))
      }
      try {
        if (callback) callback(ready)
      } finally {
        root.monitorRequestActive = false
        Qt.callLater(root.startMonitorRequest)
      }
    }
  }

  Process {
    id: prepareStateDirectory
    command: [
      "bash", "-c",
      "mkdir -p -- \"$1\" && { test -f \"$2\" || touch -- \"$2\"; }",
      "scratchpad-keeper",
      root.stateDirectory,
      root.statePath
    ]
    running: true
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        console.warn("scratchpad-keeper: could not prepare the state directory")
        statusMessage = strings.t("stateUnavailable")
        return
      }
      root.statePrepared = true
    }
  }

  Timer {
    id: launchTimer
    interval: 300
    repeat: true
    onTriggered: root.pollForLaunchedWindow()
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.scratchpadIcon + (root.entries.length ? " " + String(root.entries.length) : "")
    tooltipText: strings.t("tooltip")
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.LeftButton) root.toggle()
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    bar: root.bar
    owner: root
    open: root.opened
    focusTarget: root.helpOpen ? helpButton : root.settingsOpen ? captureFocus : nameField
    WlrLayershell.keyboardFocus: panel.open && !panel.yielding
      ? (root.captureSide || !panel.focusPrimed ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.OnDemand)
      : WlrKeyboardFocus.None
    contentWidth: panel.fittedContentWidth(Style.space(460))
    contentHeight: panel.fittedContentHeight(content.implicitHeight)

    Column {
      id: content
      width: parent.width
      spacing: Style.spacing.md

      Item {
        width: parent.width
        implicitHeight: Math.max(headerTitle.implicitHeight, headerActions.implicitHeight)
        height: implicitHeight

        Row {
          id: headerTitle
          anchors.left: parent.left
          anchors.verticalCenter: parent.verticalCenter
          width: Math.max(0, parent.width - headerActions.width - Style.spacing.sm)
          spacing: Style.spacing.sm
          Text {
            id: titleIcon
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: root.scratchpadIcon
            color: Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.icon
          }
          Text {
            width: Math.max(0, headerTitle.width - titleIcon.width - headerTitle.spacing)
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: strings.t("title")
            color: Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.subtitle
            font.bold: true
            elide: Text.ElideRight
          }
        }

        Row {
          id: headerActions
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.spacing.xs
          Button {
            id: helpButton
            iconText: root.helpOpen
              ? (Commons.I18n.rightToLeft ? "󰁔" : "󰁍") : "󰘥"
            tooltipText: root.helpOpen ? strings.t("back") : strings.t("help")
            focusable: true
            onClicked: root.toggleHelp()
          }
          Button {
            id: settingsButton
            iconText: root.settingsOpen
              ? (Commons.I18n.rightToLeft ? "󰁔" : "󰁍") : "󰢻"
            tooltipText: root.settingsOpen ? strings.t("back") : strings.t("settings")
            focusable: true
            onClicked: root.toggleSettings()
          }
        }
      }

      Flickable {
        id: helpPage
        visible: root.helpOpen
        width: parent.width
        height: Math.min(helpText.implicitHeight, Style.space(400))
        contentWidth: width
        contentHeight: helpText.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        onVisibleChanged: if (visible) contentY = 0

        Column {
          id: helpText
          width: helpPage.width
          spacing: Style.spacing.md
          Text {
            width: parent.width
            textFormat: Text.PlainText
            text: strings.t("help")
            color: Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.subtitle
            font.bold: true
          }
          Repeater {
            model: ["scratchpads", "shortcuts", "saving", "windows", "settings", "sessions"]
            delegate: Column {
              required property string modelData
              width: helpText.width
              spacing: Style.spacing.xs
              Text {
                width: parent.width
                textFormat: Text.PlainText
                text: strings.t("help." + modelData + ".title")
                color: Commons.Color.popups.text
                font.family: Style.font.family
                font.pixelSize: Style.font.body
                font.bold: true
                wrapMode: Text.WordWrap
              }
              Text {
                width: parent.width
                textFormat: Text.PlainText
                text: strings.t("help." + modelData + ".body")
                color: Commons.Color.popups.text
                font.family: Style.font.family
                font.pixelSize: Style.font.body
                wrapMode: Text.WordWrap
              }
            }
          }
        }
      }

      Flickable {
        id: settingsPage
        visible: root.settingsOpen
        width: parent.width
        height: Math.min(settingsContent.implicitHeight, Style.space(480))
        contentWidth: width
        contentHeight: settingsContent.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds

      Column {
        id: settingsContent
        width: settingsPage.width
        spacing: Style.spacing.md

        Item {
          id: captureFocus
          width: 0
          height: 0
          focus: true
          onActiveFocusChanged: if (root.captureSide && !activeFocus) captureTimeout.restart()
          Keys.priority: Keys.BeforeItem
          Keys.onPressed: function(event) { root.finishCapture(event) }
        }

        Text {
          width: parent.width
          textFormat: Text.PlainText
          text: strings.t("shortcutsHint")
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.body
          wrapMode: Text.WordWrap
        }

        Repeater {
          model: [
            { action: "left", label: strings.t("leftShortcut") },
            { action: "right", label: strings.t("rightShortcut") },
            { action: "moveLeft", label: strings.t("moveLeftShortcut") },
            { action: "moveRight", label: strings.t("moveRightShortcut") }
          ]
          delegate: Column {
            required property var modelData
            width: settingsContent.width
            spacing: Style.spacing.xs
            Text {
              textFormat: Text.PlainText
              text: modelData.label
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
            }
            Row {
              width: parent.width
              spacing: Style.spacing.xs
              Button {
                width: parent.width - clearShortcutButton.implicitWidth - parent.spacing
                text: root.captureSide === modelData.action ? strings.t("pressShortcut")
                  : root.shortcutDisplay(modelData.action) || strings.t("chooseShortcut")
                selected: root.captureSide === modelData.action
                focusable: true
                enabled: !shortcutProcess.running
                onClicked: root.startCapture(modelData.action)
              }
              Button {
                id: clearShortcutButton
                text: root.captureSide === modelData.action ? strings.t("cancel") : strings.t("clearShortcut")
                focusable: true
                enabled: !shortcutProcess.running
                  && (root.captureSide === "" || root.captureSide === modelData.action)
                onClicked: {
                  if (root.captureSide === modelData.action) {
                    root.captureSide = ""
                    return
                  }
                  root.setShortcut(modelData.action, "", "")
                  root.runShortcutHelper("check")
                }
              }
            }
          }
        }
        Button {
          text: strings.t("useShortcutDefaults")
          enabled: !shortcutProcess.running && root.captureSide === "" && !!root.shortcutDefaults.left
          focusable: true
          onClicked: root.useShortcutDefaults()
        }
        Button {
          text: strings.t("generateShortcuts")
          enabled: !shortcutProcess.running && root.captureSide === "" && root.shortcutsValid
          focusable: true
          onClicked: root.runShortcutHelper("generate")
        }
        Text {
          width: parent.width
          textFormat: Text.PlainText
          visible: text !== ""
          text: root.shortcutStatus
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.body
          wrapMode: Text.WordWrap
        }
        Text {
          width: parent.width
          visible: root.generatedShortcutBlock !== ""
          textFormat: Text.PlainText
          text: strings.t("generatedShortcutHint")
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }
        TextEdit {
          width: parent.width
          height: visible ? contentHeight : 0
          visible: root.generatedShortcutBlock !== ""
          textFormat: TextEdit.PlainText
          text: root.generatedShortcutBlock
          readOnly: true
          selectByMouse: true
          wrapMode: TextEdit.Wrap
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
        }
        Button {
          visible: root.generatedShortcutBlock !== ""
          text: strings.t("copyShortcuts")
          focusable: true
          onClicked: Quickshell.execDetached(["wl-copy", "--", root.generatedShortcutBlock])
        }
        Rectangle {
          width: parent.width
          height: Style.normalBorderWidth
          color: Commons.Color.popups.border
        }
        Text {
          width: parent.width
          textFormat: Text.PlainText
          text: strings.t("feedbackTitle")
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.body
          font.bold: true
        }
        Text {
          width: parent.width
          textFormat: Text.PlainText
          text: root.pluginVersion ? strings.t("feedbackHint").arg(root.pluginVersion)
            : strings.t("issueUnavailable")
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }
        Button {
          text: strings.t("reportBug")
          focusable: true
          enabled: root.pluginVersion !== "" && root.bugTemplate !== ""
          onClicked: root.submitIssue("bug_report")
        }
        Button {
          text: strings.t("requestFeature")
          focusable: true
          enabled: root.pluginVersion !== "" && root.featureTemplate !== ""
          onClicked: root.submitIssue("feature_request")
        }
      }
      }

      Column {
        width: parent.width
        visible: !root.settingsOpen && !root.helpOpen
        spacing: Style.spacing.md

      Row {
        width: parent.width
        spacing: Style.spacing.xs

        Repeater {
          model: [
            { value: "left", label: strings.t("side.left") },
            { value: "center", label: strings.t("side.center") },
            { value: "right", label: strings.t("side.right") }
          ]

          delegate: Button {
            required property var modelData
            text: modelData.label + " (" + (root.entriesForSide(modelData.value).length
              + root.otherWindowsForSide(modelData.value).length) + ")"
            selected: root.selectedSide === modelData.value
            focusable: true
            onClicked: root.selectedSide = modelData.value
          }
        }
      }

      Text {
        textFormat: Text.PlainText
        text: root.entriesForSide(root.selectedSide).length === 0
          && root.otherWindowsForSide(root.selectedSide).length === 0 ? strings.t("empty") : ""
        visible: text !== ""
        color: Qt.darker(Commons.Color.popups.text, 1.3)
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }

      ListView {
        id: entryList
        width: parent.width
        height: Math.min(contentHeight, Style.space(230))
        implicitHeight: height
        clip: true
        spacing: Style.spacing.xs
        model: root.entriesForSide(root.selectedSide)

        delegate: Row {
          required property var modelData
          width: entryList.width
          spacing: Style.spacing.xs

          Button {
            width: parent.width - removeButton.implicitWidth - parent.spacing
            text: modelData.name
            leftAlign: true
            focusable: true
            tooltipText: modelData.width + " x " + modelData.height
            onClicked: root.launchPlaceholder(modelData)
          }

          Text {
            textFormat: Text.PlainText
            text: strings.t("otherOpenWindows")
            visible: root.otherWindowsForSide(root.selectedSide).length > 0
            color: Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          ListView {
            id: otherWindowList
            width: parent.width
            height: Math.min(contentHeight, Style.space(160))
            implicitHeight: height
            clip: true
            spacing: Style.spacing.xs
            model: root.otherWindowsForSide(root.selectedSide)

            delegate: Text {
              required property var modelData
              width: otherWindowList.width
              textFormat: Text.PlainText
              text: modelData.title || modelData.appId || strings.t("unknownWindow")
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.body
              elide: Text.ElideRight
            }
          }

          Button {
            id: removeButton
            text: strings.t("remove")
            focusable: true
            enabled: !root.stateWritePending
            onClicked: root.removePlaceholder(modelData.id)
          }
        }
      }

      Rectangle {
        width: parent.width
        height: Style.normalBorderWidth
        color: Commons.Color.popups.border
      }

      SearchableDropdown {
        id: appPicker
        width: parent.width
        label: strings.t("appsLabel")
        placeholderText: strings.t("appsPlaceholder")
        emptyText: strings.t("noApps")
        value: root.selectedDesktopId
        options: root.appOptions
        onChanged: function(value) {
          root.selectedDesktopId = value
          var app = root.desktopEntry(value)
          if (app) nameField.text = Model.cleanText(app.name || value, Model.MAX_NAME_LENGTH)
        }
      }

      Text {
        textFormat: Text.PlainText
        text: strings.t("nameLabel")
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: true
      }

      TextField {
        id: nameField
        width: parent.width
        placeholderText: strings.t("namePlaceholder")
        maximumLength: Model.MAX_NAME_LENGTH
      }

      Button {
        width: parent.width
        text: strings.t("capture")
        focusable: true
        onClicked: root.captureFocusedWindow()
      }

      Text {
        width: parent.width
        textFormat: Text.PlainText
        text: strings.t("captureHint")
        color: Qt.darker(Commons.Color.popups.text, 1.3)
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        wrapMode: Text.WordWrap
      }

      Text {
        width: parent.width
        textFormat: Text.PlainText
        text: root.statusMessage
        visible: text !== ""
        color: Commons.Color.accent
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        wrapMode: Text.WordWrap
      }

      Button {
        width: parent.width
        text: strings.t("add")
        focusable: true
        active: root.selectedDesktopId !== ""
        enabled: root.storeReady && !root.stateWritePending && root.selectedDesktopId !== ""
        onClicked: root.addPlaceholder()
      }
      }
    }
  }
}
