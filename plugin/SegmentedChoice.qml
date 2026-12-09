// SPDX-License-Identifier: MIT
// Equal-width row of native kit Buttons filling its parent width.
//
// Built on qs.Ui.Button so every chip inherits Omarchy's theme control tokens
// (normal / hover / selected / pressed / focus), press-scale motion,
// Style.duration(), and HorizontalFit text shrinking automatically.

import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

Row {
  id: root

  property var options: []           // [{ value, label }]
  property string value: ""
  property bool numeric: false       // compare numerically ("1" == "1.0")
  property color foreground: Commons.Color.foreground
  property color accent: Commons.Color.accent
  property string fontFamily: Style.font.family
  property real fontSize: Style.font.bodySmall

  signal changed(string value)

  spacing: Style.spacing.md

  function optionValue(o) {
    return (o && typeof o === "object") ? String(o.value) : String(o)
  }

  function optionLabel(o) {
    return (o && typeof o === "object" && o.label !== undefined) ? String(o.label) : String(o)
  }

  function isSelected(o) {
    var candidate = optionValue(o)
    if (numeric) {
      var a = Number(candidate)
      var b = Number(value)
      if (isFinite(a) && isFinite(b)) return a === b
    }
    return candidate === String(value)
  }

  readonly property real chipWidth: {
    var n = options.length
    if (n <= 0) return 0
    return Math.max(Style.space(34), (width - spacing * (n - 1)) / n)
  }

  Repeater {
    model: root.options

    delegate: Button {
      required property var modelData
      readonly property string chipValue: root.optionValue(modelData)

      width: root.chipWidth
      text: root.optionLabel(modelData)
      selected: root.isSelected(modelData)
      bordered: true
      focusable: true
      enabled: root.enabled
      foreground: root.foreground
      accent: root.accent
      fontFamily: root.fontFamily
      fontSize: root.fontSize
      horizontalPadding: Style.spacing.md
      verticalPadding: Style.spacing.controlPaddingY
      onClicked: if (!selected) root.changed(chipValue)
    }
  }
}
