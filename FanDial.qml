import QtQuick
import QtQuick.Shapes
import qs.Commons
import qs.Commons as Commons

// One fan as a cluster dial, after Omarchy's speed-test dial: a 270° scale open at the
// bottom, a tick ring that lights up to the reading, a value arc that glows in the theme
// accent and heats toward the urgent colour as the temperature climbs, and a rotor in
// the middle that spins at a rate following the fan's real RPM.
Item {
  id: dial

  required property string label
  property real rpm: -1
  property real temp: -1
  property string note: ""           // shown instead of the temperature, e.g. "asleep"
  property real maxRpm: 6000
  property real coolTemp: 60         // below this the dial is pure accent
  property real critTemp: 95         // at this it is pure urgent
  // The rotor redraws every frame, so it only turns while the panel is open.
  property bool spinning: false
  property color foreground: Commons.Color.foreground
  property string fontFamily: Style.font.family

  readonly property real diameter: Style.space(152)
  readonly property real dialStart: 135          // 0° is 3 o'clock, clockwise (PathAngleArc)
  readonly property real dialSweep: 270
  readonly property int tickCount: 31
  readonly property real arcWidth: Style.space(4)
  readonly property real arcRadius: diameter / 2 - arcWidth * 1.5

  readonly property real heat: temp > 0 ? clamp((temp - coolTemp) / Math.max(1, critTemp - coolTemp)) : 0
  readonly property color tone: mix(Commons.Color.accent, Commons.Color.urgent, heat)

  // Every write to the arc goes through `shown`, so the power-on sweep and live
  // readings share one animation.
  property real shown: 0
  readonly property real fraction: maxRpm > 0 ? clamp(shown / maxRpm) : 0
  readonly property bool arcVisible: fraction > 0.004

  function clamp(v) { return Math.max(0, Math.min(1, v)) }
  function mix(a, b, t) {
    return Qt.rgba(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t, 1)
  }
  function alpha(c, a) { return Qt.rgba(c.r, c.g, c.b, a) }
  function ignite() { ignition.restart() }

  implicitWidth: diameter
  implicitHeight: diameter + caption.implicitHeight + Style.space(2)

  onRpmChanged: if (!ignition.running) shown = Math.max(0, rpm)
  Behavior on shown {
    enabled: !ignition.running
    NumberAnimation { duration: Style.duration(600); easing.type: Easing.OutCubic }
  }

  // A cluster powering on: the arc sweeps to full scale and settles on the reading.
  SequentialAnimation {
    id: ignition
    NumberAnimation { target: dial; property: "shown"; to: dial.maxRpm; duration: Style.duration(360); easing.type: Easing.OutCubic }
    NumberAnimation { target: dial; property: "shown"; to: Math.max(0, dial.rpm); duration: Style.duration(520); easing.type: Easing.OutCubic }
    onFinished: dial.shown = Math.max(0, dial.rpm)
  }

  Item {
    id: face
    width: dial.diameter
    height: dial.diameter

    Shape {
      anchors.fill: parent
      preferredRendererType: Shape.CurveRenderer

      ShapePath {
        strokeWidth: dial.arcWidth
        strokeColor: dial.alpha(dial.foreground, 0.12)
        fillColor: "transparent"
        capStyle: ShapePath.RoundCap
        PathAngleArc {
          centerX: face.width / 2; centerY: face.height / 2
          radiusX: dial.arcRadius; radiusY: dial.arcRadius
          startAngle: dial.dialStart; sweepAngle: dial.dialSweep
        }
      }

      // Under-glow, standing in for the backlit ring of a real cluster.
      ShapePath {
        strokeWidth: dial.arcWidth * 3.5
        strokeColor: dial.arcVisible ? dial.alpha(dial.tone, 0.2) : "transparent"
        fillColor: "transparent"
        capStyle: ShapePath.RoundCap
        PathAngleArc {
          centerX: face.width / 2; centerY: face.height / 2
          radiusX: dial.arcRadius; radiusY: dial.arcRadius
          startAngle: dial.dialStart; sweepAngle: dial.dialSweep * dial.fraction
        }
      }

      ShapePath {
        strokeWidth: dial.arcWidth
        strokeColor: dial.arcVisible ? dial.tone : "transparent"
        fillColor: "transparent"
        capStyle: ShapePath.RoundCap
        PathAngleArc {
          centerX: face.width / 2; centerY: face.height / 2
          radiusX: dial.arcRadius; radiusY: dial.arcRadius
          startAngle: dial.dialStart; sweepAngle: dial.dialSweep * dial.fraction
        }
      }
    }

    // Tick ring just inside the arc; ticks under the reading light up.
    Repeater {
      model: dial.tickCount

      Item {
        required property int index
        readonly property bool major: index % 5 === 0
        readonly property bool lit: index / (dial.tickCount - 1) <= dial.fraction && dial.arcVisible

        anchors.fill: parent
        rotation: dial.dialStart + (index / (dial.tickCount - 1)) * dial.dialSweep - 270

        Rectangle {
          anchors.horizontalCenter: parent.horizontalCenter
          y: dial.arcWidth * 3.5 + (parent.major ? 0 : Style.space(2))
          width: parent.major ? Math.max(2, Style.space(2)) : 1
          height: parent.major ? Style.space(8) : Style.space(5)
          radius: width / 2
          color: parent.lit ? dial.alpha(dial.tone, parent.major ? 0.95 : 0.7)
                            : dial.alpha(dial.foreground, parent.major ? 0.28 : 0.12)
          Behavior on color { ColorAnimation { duration: Style.duration(160) } }
        }
      }
    }

    // ---------- Rotor ----------
    Item {
      id: rotorBox
      readonly property real radius: dial.diameter * 0.2
      width: radius * 2
      height: radius * 2
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.verticalCenter: parent.verticalCenter
      anchors.verticalCenterOffset: -Style.space(8)

      // Degrees per second the rotor turns: a fifth-of-a-turn per thousand RPM reads as
      // "fast" without strobing at a 240 Hz refresh. `rate` eases toward it, so a
      // change of speed spools up and down instead of jumping.
      readonly property real targetRate: Math.max(0, dial.rpm) * 0.075
      property real rate: 0

      // Seven swept blades with broad tips, drawn as one path so the whole rotor is one
      // shape to turn. Points are polar: a fraction of the radius, and radians clockwise
      // from 12 o'clock; the roots tuck under the hub.
      readonly property string blades: {
        var r = radius, n = 7, out = ""
        function p(rr, ang) {
          return (r + rr * r * Math.sin(ang)).toFixed(2) + " " + (r - rr * r * Math.cos(ang)).toFixed(2)
        }
        for (var i = 0; i < n; i++) {
          var a = i * 2 * Math.PI / n
          out += "M " + p(0.30, a - 0.15)
               + " Q " + p(0.72, a + 0.02) + " " + p(0.96, a + 0.48)
               + " L " + p(0.96, a + 0.80)
               + " Q " + p(0.62, a + 0.60) + " " + p(0.30, a + 0.30) + " Z "
        }
        return out
      }

      // The shroud the blades spin inside.
      Rectangle {
        anchors.centerIn: parent
        width: rotorBox.radius * 2.16
        height: width
        radius: width / 2
        color: "transparent"
        border.width: 1
        border.color: dial.alpha(dial.foreground, 0.16)
      }

      // Motion trail: a faint copy lagging behind, only visible once the fan is fast.
      Shape {
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        rotation: rotor.rotation - rotorBox.rate * 0.045
        opacity: Math.min(0.32, rotorBox.rate / 1200)
        ShapePath {
          strokeColor: "transparent"
          fillColor: dial.tone
          PathSvg { path: rotorBox.blades }
        }
      }

      Shape {
        id: rotor
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
          strokeColor: "transparent"
          fillColor: dial.alpha(dial.tone, 0.92)
          PathSvg { path: rotorBox.blades }
        }
      }

      Rectangle {
        anchors.centerIn: parent
        width: rotorBox.radius * 0.62
        height: width
        radius: width / 2
        color: Commons.Color.background
        border.width: Math.max(1.5, Style.space(2))
        border.color: dial.tone
        Rectangle {
          anchors.centerIn: parent
          width: parent.width * 0.32
          height: width
          radius: width / 2
          color: dial.tone
        }
      }

      FrameAnimation {
        running: dial.spinning && !Style.reduceMotion
        onTriggered: {
          rotorBox.rate += (rotorBox.targetRate - rotorBox.rate) * Math.min(1, frameTime * 2.5)
          rotor.rotation = (rotor.rotation + rotorBox.rate * frameTime) % 360
        }
      }
    }

    // RPM readout in the open foot of the scale, the way a cluster puts its numerals.
    Column {
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.bottom: parent.bottom
      anchors.bottomMargin: Style.space(4)
      spacing: -Style.space(2)

      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        textFormat: Text.PlainText
        text: dial.rpm >= 0 ? Commons.I18n.formatNumber(Math.round(dial.rpm)) : "—"
        color: dial.foreground
        font.family: dial.fontFamily
        font.pixelSize: Style.font.title + Style.space(2)
        font.bold: true
      }
      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        textFormat: Text.PlainText
        text: "RPM"
        color: dial.alpha(dial.foreground, 0.5)
        font.family: dial.fontFamily
        font.pixelSize: Style.font.caption
        font.bold: true
        font.letterSpacing: 1.4
      }
    }
  }

  Text {
    id: caption
    anchors.top: face.bottom
    anchors.topMargin: Style.space(2)
    anchors.horizontalCenter: parent.horizontalCenter
    textFormat: Text.PlainText
    text: dial.label + "  ·  " + (dial.note !== "" ? dial.note : (dial.temp > 0 ? Math.round(dial.temp) + "°C" : "—"))
    color: dial.heat > 0.5 ? dial.tone : dial.alpha(dial.foreground, 0.7)
    font.family: dial.fontFamily
    font.pixelSize: Style.font.caption
    font.bold: true
    font.letterSpacing: 1.2
    Behavior on color { ColorAnimation { duration: Style.duration(200) } }
  }
}
