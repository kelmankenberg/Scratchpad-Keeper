var MAX_ENTRIES = 60
var MAX_NAME_LENGTH = 80
var MAX_APP_ID_LENGTH = 160
var SIDES = ["left", "center", "right"]
var SIDE_VERTICAL_GAP = 32

function issueUrl(kind, version, template) {
  if (kind !== "bug_report" && kind !== "feature_request") throw new Error("Invalid issue type")
  if (!/^[0-9]+\.[0-9]+\.[0-9]+(?:[-+][A-Za-z0-9.-]+)?$/.test(version))
    throw new Error("Invalid plugin version")
  var body = String(template || "").replace(/^---\r?\n[\s\S]*?\r?\n---\r?\n/, "").trim()
  if (body.indexOf("<!-- plugin-version -->") === -1) throw new Error("Missing issue template version field")
  body = body.replace("<!-- plugin-version -->", version)
  return "https://github.com/kelmankenberg/Scratchpad-Keeper/issues/new?template="
    + kind + ".md&title=" + encodeURIComponent(kind === "bug_report" ? "[Bug] " : "[Feature] ")
    + "&body=" + encodeURIComponent(body)
}

function capturedShortcut(scanCode, modifiers) {
  var code = Number(scanCode)
  if (!Number.isInteger(code) || code < 8 || code > 767) return ""
  var parts = []
  if (modifiers.shift) parts.push("SHIFT")
  if (modifiers.ctrl) parts.push("CTRL")
  if (modifiers.alt) parts.push("ALT")
  if (modifiers.superKey) parts.push("SUPER")
  if (!parts.length) return ""
  parts.push("CODE:" + code)
  return parts.join(" + ")
}

function workspaceForSide(side) {
  if (side === "left" || side === "right") return "scratchpad-keeper-" + side
  if (side === "center") return "scratchpad"
  return ""
}

function windowMatchesApp(appId, selectedId, matchedId, startupClass) {
  if (!appId || !selectedId) return false
  var expected = String(startupClass || selectedId)
  return matchedId === selectedId || String(appId).toLowerCase() === expected.toLowerCase()
}

function unmatchedWindows(entries, windows) {
  var matched = []
  for (var i = 0; i < entries.length; i++) {
    var appId = String(entries[i].windowAppId || "").toLowerCase()
    if (!appId) continue
    for (var j = 0; j < windows.length; j++) {
      if (!matched[j] && String(windows[j].appId || "").toLowerCase() === appId) {
        matched[j] = true
        break
      }
    }
  }
  return windows.filter(function(window, index) { return !matched[index] })
}

function cleanText(value, maxLength) {
  return String(value || "").replace(/[\u0000-\u001f\u007f]/g, " ").trim().slice(0, maxLength)
}

function normalizeDesktopId(value) {
  var id = cleanText(value, MAX_APP_ID_LENGTH)
  return id.slice(-8) === ".desktop" ? id.slice(0, -8) : id
}

function normalizeEntry(value) {
  if (!value || typeof value !== "object") return null

  var id = cleanText(value.id, 100)
  var name = cleanText(value.name, MAX_NAME_LENGTH)
  var desktopId = normalizeDesktopId(value.desktopId)
  var side = String(value.side || "")
  var width = Math.round(Number(value.width))
  var height = Math.round(Number(value.height))
  var x = Number(value.x)
  var y = Number(value.y)
  var windowAppId = cleanText(value.windowAppId, 160)

  if (!id || !name || !/^[A-Za-z0-9._-]{1,160}$/.test(desktopId)) return null
  if (SIDES.indexOf(side) === -1) return null
  if (!Number.isFinite(width) || !Number.isFinite(height) || width < 100 || height < 100) return null
  if (!Number.isFinite(x) || !Number.isFinite(y)) return null

  return {
    id: id,
    name: name,
    desktopId: desktopId,
    windowAppId: windowAppId,
    side: side,
    width: Math.min(width, 10000),
    height: Math.min(height, 10000),
    x: Math.max(0, Math.min(1, x)),
    y: Math.max(0, Math.min(1, y))
  }
}

function normalizeEntries(value) {
  var source = Array.isArray(value) ? value : value && Array.isArray(value.entries) ? value.entries : []
  var entries = []
  for (var i = 0; i < source.length && entries.length < MAX_ENTRIES; i++) {
    var entry = normalizeEntry(source[i])
    if (entry) entries.push(entry)
    else console.warn("scratchpad-keeper: ignoring an invalid placeholder record")
  }
  if (source.length > MAX_ENTRIES) console.warn("scratchpad-keeper: placeholder limit reached; extra records ignored")
  return entries
}

function parseEntries(raw) {
  var text = String(raw || "").trim()
  if (!text) return []
  try {
    return normalizeEntries(JSON.parse(text))
  } catch (error) {
    console.warn("scratchpad-keeper: could not parse saved placeholders", error)
    return []
  }
}

function validMonitors(monitors) {
  if (!Array.isArray(monitors) || !monitors.length) return false
  var focused = false
  for (var i = 0; i < monitors.length; i++) {
    var m = monitors[i]
    if (!m || !Number.isFinite(m.id) || !Number.isFinite(m.x) || !Number.isFinite(m.y)
        || !Number.isFinite(m.width) || m.width <= 0 || !Number.isFinite(m.height) || m.height <= 0
        || !Number.isFinite(m.scale) || m.scale <= 0 || !Array.isArray(m.reserved) || m.reserved.length !== 4
        || !m.reserved.every(function(value) { return Number.isFinite(value) && value >= 0 }))
      return false
    if (m.focused && m.specialWorkspace && typeof m.specialWorkspace.name === "string") focused = true
  }
  return focused
}

function monitorWorkArea(info) {
  info = info || {}
  var scale = Number(info.scale) > 0 ? Number(info.scale) : 1
  var rotated = Number(info.transform) % 2 === 1
  var width = Number(rotated ? info.height : info.width)
  var height = Number(rotated ? info.width : info.height)
  width = width > 0 ? width / scale : 1280
  height = height > 0 ? height / scale : 800
  var reserved = Array.isArray(info.reserved) ? info.reserved : []
  var left = Math.min(Math.max(0, width - 1), Math.max(0, Number(reserved[0]) || 0))
  var top = Math.min(Math.max(0, height - 1), Math.max(0, Number(reserved[1]) || 0))
  var right = Math.min(Math.max(0, width - left - 1), Math.max(0, Number(reserved[2]) || 0))
  var bottom = Math.min(Math.max(0, height - top - 1), Math.max(0, Number(reserved[3]) || 0))
  return {
    x: (Number(info.x) || 0) + left,
    y: (Number(info.y) || 0) + top,
    width: width - left - right,
    height: height - top - bottom
  }
}

function constrainGeometry(rect, bounds, gap, verticalGap) {
  var originX = Number(bounds.x) || 0
  var originY = Number(bounds.y) || 0
  var areaLeft = Math.ceil(originX)
  var areaTop = Math.ceil(originY)
  var areaWidth = Math.max(1, Math.floor(originX + (Number(bounds.width) || 1)) - areaLeft)
  var areaHeight = Math.max(1, Math.floor(originY + (Number(bounds.height) || 1)) - areaTop)
  var margin = Math.max(0, Math.min(64, Math.round(Number(gap) || 0)))
  var marginX = Math.min(margin, Math.floor((areaWidth - 1) / 2))
  var desiredY = Math.max(margin, Math.min(64, Math.round(Number(verticalGap) || 0)))
  var marginY = Math.min(desiredY, Math.floor((areaHeight - 1) / 2))
  var width = Math.max(1, Math.min(areaWidth - marginX * 2, Math.round(Number(rect.width) || 1)))
  var height = Math.max(1, Math.min(areaHeight - marginY * 2, Math.round(Number(rect.height) || 1)))
  var left = areaLeft + marginX
  var top = areaTop + marginY
  var x = Math.max(left, Math.min(left + areaWidth - marginX * 2 - width, Math.round(Number(rect.x) || 0)))
  var y = Math.max(top, Math.min(top + areaHeight - marginY * 2 - height, Math.round(Number(rect.y) || 0)))
  return { x: x, y: y, width: width, height: height }
}

function geometryFor(entry, monitor, gap) {
  var bounds = monitor || {}
  var screenWidth = Math.max(1, Number(bounds.width) || 1)
  var screenHeight = Math.max(1, Number(bounds.height) || 1)
  var margin = Math.max(0, Math.min(64, Math.round(Number(gap) || 0)))
  var maxWidth = Math.max(1, screenWidth - margin * 2)
  var maxHeight = Math.max(1, screenHeight - margin * 2)
  var width = Math.max(1, Math.min(maxWidth, Math.round(Number(entry.width) || 1)))
  var height = Math.max(1, Math.min(maxHeight, Math.round(Number(entry.height) || 1)))
  var maxX = Math.max(0, screenWidth - width)
  var maxY = Math.max(0, screenHeight - height)
  var x = Math.round(Math.max(0, Math.min(1, Number(entry.x) || 0)) * maxX)
  var y = Math.round(Math.max(0, Math.min(1, Number(entry.y) || 0)) * maxY)

  if (entry.side === "left") x = margin
  else if (entry.side === "right") x = screenWidth - width - margin
  x = Math.max(0, Math.min(screenWidth - width, x))
  y = Math.max(0, Math.min(screenHeight - height, y))

  return constrainGeometry({
    x: Math.round(Number(bounds.x) || 0) + x,
    y: Math.round(Number(bounds.y) || 0) + y,
    width: width,
    height: height
  }, bounds, gap, entry.side === "left" || entry.side === "right" ? SIDE_VERTICAL_GAP : 0)
}
