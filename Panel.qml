import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Turbine: Predator fan and power-mode control in the bar. The bar shows the power mode's
// icon (a fan when the mode is unknown), lit while the fans are forced; the panel draws
// both fans as cluster dials, picks the power mode, and switches the fans between Auto,
// Max and Custom. Every read and write goes through the bundled `fan` script, so the bar
// and the terminal command share one path to the Linuwu-Sense driver.
//
// Left click opens the panel, right click flips between Auto and Max.
Panel {
  id: root
  moduleName: "shwetankg07.turbine"
  ipcTarget: "shwetankg07.turbine"
  // Own the IpcHandler so `fan` can ask every bar to refresh after it writes.
  manageIpc: false

  readonly property string pluginDir: {
    var dir = String(Qt.resolvedUrl("."))
    if (dir.indexOf("file://") === 0) dir = dir.substring(7)
    return dir.replace(/\/$/, "")
  }
  readonly property string fanBin: pluginDir + "/fan"

  readonly property string fanGlyph: "󰈐"
  readonly property var modes: [
    { id: "auto", glyph: "󱜝", label: "Auto" },
    { id: "max", glyph: "󱓞", label: "Max" },
    { id: "custom", glyph: "󰘮", label: "Custom" }
  ]
  // Acer's power modes, in the order the `fan mode` command names them. The driver
  // refuses the `ac` ones on battery.
  readonly property var profiles: [
    { id: "eco", glyph: "󰌪", label: "Eco", ac: false },
    { id: "quiet", glyph: "󰖁", label: "Quiet", ac: true },
    { id: "balanced", glyph: "󰊚", label: "Balanced", ac: false },
    { id: "performance", glyph: "󰓅", label: "Performance", ac: true },
    { id: "turbo", glyph: "󱐋", label: "Turbo", ac: true }
  ]
  readonly property var profileIds: profiles.map(function(p) { return p.id })

  // The last good reading, in the script's terms: -1 is "not reported", and an empty
  // profile is a power mode the kernel didn't name.
  property var fans: ({ ok: false, mode: "auto", profile: "", cpu: 0, gpu: 0, cpuRpm: -1, gpuRpm: -1, cpuTemp: -1, gpuTemp: -1, sysTemp: -1, gpuAsleep: false })
  property bool loaded: false
  property string readProblem: ""
  property string actionProblem: ""
  readonly property string problem: actionProblem !== "" ? actionProblem : readProblem

  // Custom speeds live apart from the reading, so a sample landing mid-drag can't yank
  // the slider back.
  property int customCpu: 60
  property int customGpu: 60
  property bool dragging: false
  property int modeIndex: 0
  property int profileIndex: 0
  // The keyboard cursor's row: 0 is the power modes, 1 the fan modes.
  property int cursorRow: 0
  property bool cursorActive: false

  readonly property var currentProfile: {
    var i = profileIds.indexOf(fans.profile)
    return i >= 0 ? profiles[i] : null
  }
  readonly property string profileLabel: currentProfile ? currentProfile.label : ""

  function profileBlocked(p) { return p.ac && UPower.onBattery }

  readonly property int maxRpm: {
    var n = parseInt(String(setting("maxRpm", 6000)), 10)
    return isFinite(n) ? Math.max(2000, Math.min(12000, n)) : 6000
  }
  readonly property bool forced: fans.ok && fans.mode !== "auto"
  readonly property bool gpuAsleep: fans.ok && fans.gpuAsleep === true

  function share(v) { return v === 0 ? "auto" : v + "%" }

  readonly property string statusText: {
    if (!loaded) return "READING"
    if (!fans.ok) return "NO DRIVER"
    if (fans.mode === "auto") return "AUTO  ·  FIRMWARE CURVE"
    if (fans.mode === "max") return "MAX  ·  FULL BLAST"
    return "CUSTOM  ·  CPU " + share(fans.cpu).toUpperCase() + "  ·  GPU " + share(fans.gpu).toUpperCase()
  }

  readonly property string barLabel: {
    if (!forced || button.vertical) return ""
    if (fans.mode === "max") return "MAX"
    return fans.cpu === fans.gpu ? fans.cpu + "%" : share(fans.cpu) + "/" + share(fans.gpu)
  }

  function broadcast(method) {
    var items = bar && typeof bar.moduleWidgets === "function" ? bar.moduleWidgets(moduleName) : [root]
    for (var i = 0; i < items.length; i++)
      if (items[i] && typeof items[i][method] === "function") items[i][method]()
  }

  function refresh() {
    if (!readProc.running) readProc.running = true
  }

  // The script's output is trusted no further than its shape: every field is coerced
  // to a known mode or an integer before anything is bound to it.
  function apply(text) {
    var next
    try { next = JSON.parse(String(text).trim()) } catch (e) { return }
    if (!next || typeof next !== "object") return
    loaded = true
    if (next.ok !== true) {
      readProblem = String(next.error || "The fan driver did not answer").slice(0, 200)
      fans = Object.assign({}, fans, { ok: false })
      return
    }
    var clean = {
      ok: true,
      mode: ["auto", "max", "custom"].indexOf(next.mode) >= 0 ? next.mode : "custom",
      profile: profileIds.indexOf(next.profile) >= 0 ? next.profile : "",
      gpuAsleep: next.gpuAsleep === true
    }
    var keys = ["cpu", "gpu", "cpuRpm", "gpuRpm", "cpuTemp", "gpuTemp", "sysTemp"]
    for (var i = 0; i < keys.length; i++) {
      var n = Number(next[keys[i]])
      clean[keys[i]] = isFinite(n) ? Math.round(n) : -1
    }
    fans = clean
    readProblem = ""
    if (clean.mode === "custom" && !dragging) {
      if (clean.cpu > 0) customCpu = clean.cpu
      if (clean.gpu > 0) customGpu = clean.gpu
    }
    if (!cursorActive) {
      modeIndex = Math.max(0, ["auto", "max", "custom"].indexOf(clean.mode))
      profileIndex = Math.max(0, profileIds.indexOf(clean.profile))
    }
  }

  function run(args) {
    if (actionProc.running) return
    actionProblem = ""
    actionProc.command = [fanBin].concat(args)
    actionProc.running = true
  }

  function setMode(mode) {
    if (mode === "auto") run(["auto"])
    else if (mode === "max") run(["max"])
    else run([String(customCpu), String(customGpu)])
  }

  function flipMax() { setMode(fans.mode === "max" ? "auto" : "max") }

  function setProfile(id) { run(["mode", id]) }

  ShellIpc {
    target: "shwetankg07.turbine"

    function open(): void { root.open() }
    function close(): void { root.close() }
    function toggle(): void { root.toggle() }
    function refresh(): void { root.broadcast("refresh") }
    function flipMax(): void { root.flipMax() }
    function status(): string { return JSON.stringify(root.fans) }
  }

  Process {
    id: readProc
    command: [root.fanBin, "--json"]
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.apply(text) }
  }

  Process {
    id: actionProc
    // The bar already refreshes itself below, so the script needn't call back.
    environment: ({ "FAN_QUIET": "1" })
    stderr: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.actionProblem = String(text).trim().replace(/^fan: /, "").slice(0, 240)
    }
    onExited: root.broadcast("refresh")
  }

  // Two seconds while the panel is open; a slow heartbeat otherwise, since the bar only
  // shows the mode, and hovering for the tooltip asks for a fresh reading anyway.
  Timer {
    interval: root.opened ? 2000 : 20000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  Connections {
    target: button
    function onTooltipHoveredChanged() { if (button.tooltipHovered) root.refresh() }
  }

  onOpenedChanged: {
    if (!opened) return
    refresh()
    cursorActive = false
    cursorRow = 0
    modeIndex = Math.max(0, ["auto", "max", "custom"].indexOf(fans.mode))
    profileIndex = Math.max(0, profileIds.indexOf(fans.profile))
    if (panel.loadedContent) panel.loadedContent.ignite()
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.fans.ok && root.currentProfile ? root.currentProfile.glyph : root.fanGlyph
    labelText: root.barLabel
    slotSize: Style.bar.iconSlot * (root.barLabel !== "" ? 2 : 1)
    active: root.forced
    dimmed: root.loaded && !root.fans.ok
    tooltipText: !root.fans.ok ? (root.problem || "Fans")
      : (root.profileLabel !== "" ? root.profileLabel + " mode\n" : "")
        + "CPU " + root.fans.cpuRpm + " rpm  ·  " + root.fans.cpuTemp + "°C\n"
        + "GPU " + root.fans.gpuRpm + " rpm  ·  " + (root.gpuAsleep ? "asleep" : root.fans.gpuTemp + "°C")
    onPressed: function(b) {
      if (b === Qt.RightButton) root.flipMax()
      else root.toggle()
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(392))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight)

    content: PanelKeyCatcher {
      id: keys
      anchors.fill: parent
      implicitHeight: column.implicitHeight

      function ignite() { cpuDial.ignite(); gpuDial.ignite() }

      // Up and down switch between the power and fan rows; left and right move along one.
      onMoveRequested: function(dx, dy) {
        if (!root.cursorActive) { root.cursorActive = true; return }
        if (dy !== 0) { root.cursorRow = 1 - root.cursorRow; return }
        if (root.cursorRow === 0)
          root.profileIndex = (root.profileIndex + dx + root.profiles.length) % root.profiles.length
        else
          root.modeIndex = (root.modeIndex + dx + root.modes.length) % root.modes.length
      }
      onActivateRequested: {
        if (!root.cursorActive) return
        if (root.cursorRow === 1) { root.setMode(root.modes[root.modeIndex].id); return }
        var p = root.profiles[root.profileIndex]
        if (!root.profileBlocked(p)) root.setProfile(p.id)
      }
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      Column {
        id: column
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Style.space(14)

        // ---------- Hero: title and mode · system temperature ----------
        Item {
          width: parent.width
          implicitHeight: Math.max(heroLabels.implicitHeight, heroTemp.implicitHeight)

          Column {
            id: heroLabels
            anchors.left: parent.left
            anchors.right: heroTemp.left
            anchors.rightMargin: Style.space(10)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(2)

            Text {
              textFormat: Text.PlainText
              text: "Turbine"
              color: root.bar.foreground
              font.family: root.bar.fontFamily
              font.pixelSize: Style.font.title
              font.bold: true
            }
            Text {
              textFormat: Text.PlainText
              text: root.statusText
              color: root.forced ? Commons.Color.accent : Qt.darker(root.bar.foreground, 1.4)
              font.family: root.bar.fontFamily
              font.pixelSize: Style.font.caption
              font.bold: true
              font.letterSpacing: 1.2
              elide: Text.ElideRight
              width: parent.width
              Behavior on color { ColorAnimation { duration: Style.duration(200) } }
            }
          }

          Column {
            id: heroTemp
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: -Style.space(2)

            Text {
              anchors.right: parent.right
              textFormat: Text.PlainText
              text: root.fans.sysTemp > 0 ? root.fans.sysTemp + "°" : "—"
              color: root.bar.foreground
              font.family: root.bar.fontFamily
              font.pixelSize: Style.font.display
              font.bold: true
            }
            Text {
              anchors.right: parent.right
              textFormat: Text.PlainText
              text: "SYSTEM"
              color: Qt.darker(root.bar.foreground, 1.4)
              font.family: root.bar.fontFamily
              font.pixelSize: Style.font.caption
              font.bold: true
              font.letterSpacing: 1.2
            }
          }
        }

        // ---------- The two fans ----------
        Row {
          anchors.horizontalCenter: parent.horizontalCenter
          spacing: Style.space(16)

          FanDial {
            id: cpuDial
            label: "CPU"
            rpm: root.fans.cpuRpm
            temp: root.fans.cpuTemp
            maxRpm: root.maxRpm
            spinning: root.opened
            foreground: root.bar.foreground
            fontFamily: root.bar.fontFamily
          }
          FanDial {
            id: gpuDial
            label: "GPU"
            rpm: root.fans.gpuRpm
            temp: root.fans.gpuTemp
            note: root.gpuAsleep ? "ASLEEP" : ""
            maxRpm: root.maxRpm
            spinning: root.opened
            foreground: root.bar.foreground
            fontFamily: root.bar.fontFamily
          }
        }

        // ---------- Power mode: icons only, since five labels don't fit one row ----------
        PanelSeparator { foreground: root.bar.foreground }

        Column {
          width: parent.width
          spacing: Style.space(10)

          PanelSectionHeader {
            text: "Power mode" + (root.profileLabel !== "" ? "  ·  " + root.profileLabel : "")
              + (UPower.onBattery ? "  ·  on battery" : "")
            foreground: root.bar.foreground
            fontFamily: root.bar.fontFamily
          }

          Row {
            id: profileRow
            width: parent.width
            spacing: Style.space(6)
            readonly property real cellWidth: (width - spacing * (root.profiles.length - 1)) / root.profiles.length

            Repeater {
              model: root.profiles
              Button {
                required property var modelData
                required property int index
                width: profileRow.cellWidth
                iconText: modelData.glyph
                iconSize: Style.font.title
                tooltipText: modelData.label
                foreground: root.bar.foreground
                fontFamily: root.bar.fontFamily
                horizontalPadding: Style.spacing.controlPaddingX
                verticalPadding: Style.spacing.controlPaddingY + Style.space(2)
                bordered: true
                enabled: root.fans.ok && root.fans.profile !== "" && !root.profileBlocked(modelData)
                active: root.fans.profile === modelData.id
                hasCursor: root.cursorActive && root.cursorRow === 0 && root.profileIndex === index
                onClicked: root.setProfile(modelData.id)
                onHovered: function(h) {
                  if (h) { root.cursorActive = true; root.cursorRow = 0; root.profileIndex = index }
                }
              }
            }
          }
        }

        // ---------- Fan mode ----------
        Column {
          width: parent.width
          spacing: Style.space(10)

          PanelSectionHeader {
            text: "Fan mode"
            foreground: root.bar.foreground
            fontFamily: root.bar.fontFamily
          }

          Row {
            id: modeRow
            width: parent.width
            spacing: Style.space(6)
            readonly property real cellWidth: (width - spacing * (root.modes.length - 1)) / root.modes.length

            Repeater {
              model: root.modes
              Button {
                required property var modelData
                required property int index
                width: modeRow.cellWidth
                iconText: modelData.glyph
                iconSize: Style.font.title
                text: modelData.label
                fontSize: Style.font.bodySmall
                foreground: root.bar.foreground
                fontFamily: root.bar.fontFamily
                horizontalPadding: Style.spacing.controlPaddingX
                verticalPadding: Style.spacing.controlPaddingY + Style.space(2)
                bordered: true
                enabled: root.fans.ok
                active: root.fans.ok && root.fans.mode === modelData.id
                hasCursor: root.cursorActive && root.cursorRow === 1 && root.modeIndex === index
                onClicked: root.setMode(modelData.id)
                onHovered: function(h) {
                  if (h) { root.cursorActive = true; root.cursorRow = 1; root.modeIndex = index }
                }
              }
            }
          }
        }

        // ---------- Custom speeds: dragging a slider switches to Custom on release ----------
        Column {
          width: parent.width
          spacing: Style.space(8)
          opacity: root.fans.mode === "custom" ? 1 : 0.55
          Behavior on opacity { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }

          SpeedRow {
            label: "CPU"
            value: root.customCpu
            onMovedTo: function(v) { root.customCpu = v }
          }
          SpeedRow {
            label: "GPU"
            value: root.customGpu
            onMovedTo: function(v) { root.customGpu = v }
          }
        }

        Text {
          visible: root.problem !== ""
          width: parent.width
          textFormat: Text.PlainText
          text: root.problem
          wrapMode: Text.Wrap
          color: Commons.Color.urgent
          font.family: root.bar.fontFamily
          font.pixelSize: Style.font.bodySmall
        }
      }
    }
  }

  // One custom-speed slider. Below 20% a fan barely moves air, so the scale starts there;
  // the `fan` command still takes anything from 0 to 100.
  component SpeedRow: Row {
    id: speedRow
    property string label: ""
    property int value: 60
    signal movedTo(int v)

    width: parent.width
    spacing: Style.space(10)

    Text {
      width: Style.space(30)
      anchors.verticalCenter: parent.verticalCenter
      textFormat: Text.PlainText
      text: speedRow.label
      color: root.bar.foreground
      opacity: 0.6
      font.family: root.bar.fontFamily
      font.pixelSize: Style.font.bodySmall
      font.bold: true
    }

    PanelSlider {
      bar: root.bar
      width: speedRow.width - Style.space(30) - Style.space(44) - speedRow.spacing * 2
      anchors.verticalCenter: parent.verticalCenter
      minimum: 20
      maximum: 100
      step: 5
      integer: true
      value: speedRow.value
      enabled: root.fans.ok
      onDraggingChanged: root.dragging = dragging
      onMoved: function(v) { speedRow.movedTo(Math.round(v)) }
      onReleased: function(v) {
        speedRow.movedTo(Math.round(v))
        root.setMode("custom")
      }
    }

    Text {
      width: Style.space(44)
      anchors.verticalCenter: parent.verticalCenter
      horizontalAlignment: Text.AlignRight
      textFormat: Text.PlainText
      text: speedRow.value + "%"
      color: root.bar.foreground
      font.family: root.bar.fontFamily
      font.pixelSize: Style.font.bodySmall
      font.bold: true
    }
  }
}
