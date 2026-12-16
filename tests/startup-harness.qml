import QtQuick
import Quickshell

ShellRoot {
  id: root
  property var widget
  property string failure: ""
  property int attempts: 0
  property bool checkingMonitors: false
  property int monitorChecks: 0
  property int settingsCheck: 0

  function checkMonitor(ready) {
    if (!ready || !widget.monitorBounds(undefined)) {
      failure = "Could not read live monitor geometry"
      return
    }
    if (!widget.pluginVersion || !widget.bugTemplate || !widget.featureTemplate) {
      failure = "Plugin version or issue templates did not load"
      return
    }
    if (++monitorChecks === 2) {
      var expectedApp = Quickshell.env("SCRATCHPAD_TEST_LIVE_APP")
      if (expectedApp) {
        var windows = widget.otherWindowsForSide(Quickshell.env("SCRATCHPAD_TEST_LIVE_SIDE"))
        var found = windows.some(function(window) {
          return window.appId.toLowerCase() === expectedApp.toLowerCase()
        })
        if (!found) {
          failure = "Expected live window was not listed"
          return
        }
        var savedApp = Quickshell.env("SCRATCHPAD_TEST_SAVED_APP")
        if (savedApp && windows.some(function(window) {
          return window.appId.toLowerCase() === savedApp.toLowerCase()
        })) {
          failure = "Saved live window was listed twice"
          return
        }
      }
      if (Quickshell.env("SCRATCHPAD_TEST_SETTINGS") === "1") {
        widget.settingsOpen = true
        widget.runShortcutHelper("read")
        settingsCheck = 1
      } else {
        console.log("STORAGE_PASS")
        Qt.quit()
      }
    }
  }

  Component.onCompleted: {
    var component = Qt.createComponent(Quickshell.env("SCRATCHPAD_TEST_PLUGIN"))
    if (component.status !== Component.Ready) {
      failure = component.errorString()
      return
    }
    widget = component.createObject(null)
    if (!widget) failure = "Could not create plugin"
    else {
      widget.settingsOpen = true
      widget.captureSide = "left"
      widget.toggleHelp()
      if (!widget.helpOpen || widget.settingsOpen || widget.captureSide)
        failure = "Help navigation did not cancel settings capture"
      widget.toggleHelp()
    }
  }

  Timer {
    interval: 200
    repeat: true
    running: true
    onTriggered: {
      if (root.failure) {
        console.log("STORAGE_FAIL", root.failure)
        Qt.quit()
      } else if (root.widget && root.widget.storeReady) {
        var entries = root.widget.entries
        if (entries.length !== 2 || entries[0].side !== "left" || entries[1].side !== "right") {
          console.log("STORAGE_FAIL unexpected entries", entries.length)
          Qt.quit()
        } else if (root.settingsCheck) {
          if (root.settingsCheck === 1 && root.widget.shortcutDefaults.left && root.widget.shortcutsValid) {
            root.widget.useShortcutDefaults()
            root.settingsCheck = 2
          } else if (root.settingsCheck === 2 && root.widget.shortcutsValid) {
            if (root.widget.moveLeftShortcutValue.split(" + ").sort().join("+")
                  !== root.widget.shortcutDefaults.moveLeft.split(" + ").sort().join("+")
                || root.widget.moveRightShortcutValue.split(" + ").sort().join("+")
                  !== root.widget.shortcutDefaults.moveRight.split(" + ").sort().join("+"))
              root.failure = "Move shortcut defaults were not applied to settings"
            else {
              root.widget.runShortcutHelper("generate")
              root.settingsCheck = 3
            }
          } else if (root.settingsCheck === 3 && root.widget.generatedShortcutBlock) {
            if (root.widget.generatedShortcutBlock.indexOf("BEGIN scratchpad-keeper shortcuts") === -1)
              root.failure = "Shortcut configuration was not generated"
            else {
              console.log("STORAGE_PASS")
              Qt.quit()
            }
          }
          if (++root.attempts > 30) root.failure = "Shortcut settings timed out"
        } else if (Quickshell.env("SCRATCHPAD_TEST_MONITORS") === "1") {
          if (!root.checkingMonitors) {
            root.checkingMonitors = true
            root.widget.withMonitors(root.checkMonitor)
            root.widget.withMonitors(root.checkMonitor)
          }
          if (++root.attempts > 30) root.failure = "Monitor checks timed out"
        } else {
          console.log("STORAGE_PASS")
          Qt.quit()
        }
      } else if (++root.attempts > 30) {
        console.log("STORAGE_FAIL startup timed out")
        Qt.quit()
      }
    }
  }
}
