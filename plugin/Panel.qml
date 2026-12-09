// SPDX-License-Identifier: MIT
// Click popup below the bar icon: current wallpaper preview, live schedule
// progress, quick rotation trigger, and theme-native settings.
//
// Built on the shell's own kit (PanelHero / BorderSurface / SizedImage /
// PanelSectionHeader / PanelSeparator / Button / Toggle) so every surface
// follows the active Omarchy theme. All rotation state lives in the CLI;
// every mutation invokes `live-wallpaper` and reconciles from `status --json`.

import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

Panel {
  id: root
  moduleName: "io.github.barryzzz.live-wallpaper"
  manageIpc: false

  property var anchorItem: null
  property var hostWidget: null

  // Parsed status from `live-wallpaper status --json`.
  property var status: null
  // Optimistic config overrides so chip/toggle clicks respond immediately
  // while the CLI commits in the background; cleared on each status refresh.
  property var pendingConfig: ({})
  property bool busy: false
  property bool switching: false

  // `bar.foreground` (not `bar.barForeground`) matches every built-in panel so
  // text keeps full contrast against the popup surface even on transparent bars.
  readonly property color contentForeground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color dimForeground: Qt.darker(contentForeground, 1.45)
  readonly property string contentFontFamily: bar && bar.fontFamily ? bar.fontFamily : Style.font.family

  readonly property string scriptPath: decodeURIComponent(
    String(Qt.resolvedUrl("live-wallpaper.sh")).replace(/^file:\/\//, "")
  )

  onOpenedChanged: if (opened) refresh()

  function switchPanel(direction) {
    if (root.bar && typeof root.bar.switchPanelFrom === "function")
      return root.bar.switchPanelFrom(root.hostWidget || root, direction)
    return false
  }

  function refresh() {
    if (!statusProc.running) statusProc.running = true
  }

  function applyStatus(raw) {
    var text = String(raw || "").trim()
    if (!text) return
    try {
      root.status = JSON.parse(text)
      root.pendingConfig = ({})
    } catch (e) {
      root.status = null
    }
  }

  function run(args, isSwitch) {
    if (actionProc.running) return
    root.busy = true
    root.switching = !!isSwitch
    actionProc.command = [root.scriptPath].concat(args)
    actionProc.running = true
  }

  function updateConfig(key, value) {
    var next = Object.assign({}, root.pendingConfig)
    next[key] = value
    root.pendingConfig = next
    run(["config", "set", key, String(value)], false)
  }

  function toggleNotify() {
    var next = !root.notifyEnabled
    var patch = Object.assign({}, root.pendingConfig)
    patch.notify = next
    root.pendingConfig = patch
    run(["config", "toggle", "notify"], false)
  }

  function configValue(key, fallback) {
    if (root.pendingConfig && root.pendingConfig[key] !== undefined)
      return root.pendingConfig[key]
    if (root.status && root.status.config && root.status.config[key] !== undefined)
      return root.status.config[key]
    return fallback
  }

  // Drives live countdown & "ago" re-evaluation while the panel is open.
  property int tick: 0

  Timer {
    interval: 1000
    running: root.opened
    repeat: true
    onTriggered: root.tick++
  }

  readonly property string activeSource: String(configValue("source", "both"))
  readonly property real activeIntervalHours: Number(configValue("interval_hours", 24))
  readonly property int activeArchiveDays: Number(configValue("bing_archive_days", 1))
  readonly property string activeResolution: String(configValue("bing_resolution", "UHD"))
  readonly property bool notifyEnabled: Boolean(configValue("notify", true))
  readonly property bool showBingOptions: activeSource === "bing" || activeSource === "both"

  readonly property string currentImagePath: (root.status && root.status.current)
    ? String(root.status.current) : ""
  readonly property string currentImageName: {
    if (!currentImagePath) return ""
    var parts = currentImagePath.split("/")
    return parts[parts.length - 1] || currentImagePath
  }
  readonly property string lastSourceBadge: {
    var s = root.status && root.status.last_source ? String(root.status.last_source) : ""
    if (s === "local") return "本地"
    if (s === "bing") return "Bing"
    return ""
  }

  readonly property bool neverSwitched: !root.status
    || root.status.last_switch === null
    || root.status.last_switch === undefined

  readonly property real secondsUntilSwitch: {
    var _ = root.tick
    if (!root.status || root.status.next_due_at === null || root.status.next_due_at === undefined)
      return -1
    var at = Number(root.status.next_due_at)
    return isFinite(at) ? (at - Date.now() / 1000) : -1
  }

  readonly property bool overdue: !neverSwitched && secondsUntilSwitch < 0

  readonly property real scheduleProgress: {
    if (neverSwitched) return 0
    if (overdue) return 1
    var total = activeIntervalHours * 3600
    if (!isFinite(total) || total <= 0) return 0
    return Util.clamp(1 - (secondsUntilSwitch / total), 0.02, 1)
  }

  readonly property var sourceChoices: [
    { value: "local", label: "本地主题", shortLabel: "本地" },
    { value: "bing",  label: "Bing 每日", shortLabel: "Bing" },
    { value: "both",  label: "交替",      shortLabel: "交替" }
  ]

  readonly property var intervalChoices: [
    { value: "0.25", label: "15m" },
    { value: "1",    label: "1h"  },
    { value: "6",    label: "6h"  },
    { value: "12",   label: "12h" },
    { value: "24",   label: "24h" }
  ]

  readonly property var archiveDayChoices: [
    { value: "1",  label: "1 天"  },
    { value: "3",  label: "3 天"  },
    { value: "7",  label: "7 天"  },
    { value: "16", label: "16 天" }
  ]

  function shortSourceLabel(value) {
    for (var i = 0; i < sourceChoices.length; i++)
      if (sourceChoices[i].value === String(value)) return sourceChoices[i].shortLabel
    return String(value || "")
  }

  function compactIntervalLabel(hours) {
    var n = Number(hours)
    if (!isFinite(n) || n <= 0) return ""
    if (n < 1) return Math.round(n * 60) + "m"
    return (n === Math.floor(n) ? String(n) : n.toFixed(1)) + "h"
  }

  function configPill() {
    if (!root.status) return ""
    return shortSourceLabel(activeSource) + " · " + compactIntervalLabel(activeIntervalHours)
  }

  function heroMeta() {
    var _ = root.tick
    if (!root.status) return "正在读取状态…"
    if (neverSwitched) return "等待首次切换"
    var elapsed = Math.max(0, Math.floor(Date.now() / 1000 - Number(root.status.last_switch)))
    var ago = elapsed < 60 ? "刚刚切换"
      : elapsed < 3600 ? Math.floor(elapsed / 60) + " 分钟前切换"
      : elapsed < 86400 ? Math.floor(elapsed / 3600) + " 小时前切换"
      : Math.floor(elapsed / 86400) + " 天前切换"
    return lastSourceBadge ? (lastSourceBadge + " · " + ago) : ago
  }

  function countdownValue() {
    if (!root.status) return "读取中…"
    if (neverSwitched) return "尚未切换"
    if (overdue) return "已到期，等待切换"
    var total = Math.max(0, Math.floor(secondsUntilSwitch))
    var hours = Math.floor(total / 3600)
    var minutes = Math.floor((total % 3600) / 60)
    var seconds = total % 60
    if (hours > 0) return hours + " 小时 " + minutes + " 分"
    if (minutes > 0) return minutes + " 分 " + seconds + " 秒"
    return seconds + " 秒"
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.hostWidget || root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(340))
    contentHeight: panel.fittedContentHeight(content.implicitHeight)

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      Column {
        id: content
        width: parent.width
        spacing: Style.space(12)

        // ---- Hero: title, last switch info, and active mode pill ----
        PanelHero {
          width: parent.width
          iconComponent: Component {
            WallpaperIcon {
              color: root.contentForeground
              width: Style.space(26)
              height: Style.space(26)
            }
          }
          iconSize: Style.space(26)
          title: "Live Wallpaper"
          meta: root.heroMeta()
          detail: root.configPill()
          foreground: root.contentForeground
          fontFamily: root.contentFontFamily
        }

        // ---- Status card: current wallpaper preview + schedule progress ----
        BorderSurface {
          width: parent.width
          implicitHeight: cardColumn.implicitHeight
          radius: Style.cornerRadius
          color: Style.normalFillFor(root.contentForeground, Commons.Color.accent)
          borderSpec: Border.controlSpec("normal", root.contentForeground, Commons.Color.accent)
          clip: true

          Column {
            id: cardColumn
            width: parent.width
            spacing: 0

            // Current wallpaper thumbnail (only decoded while panel is visible).
            Item {
              visible: root.currentImagePath !== ""
              width: parent.width
              height: visible ? Style.space(114) : 0
              clip: true

              SizedImage {
                id: previewImage
                anchors.fill: parent
                anchors.margins: Style.space(2)
                crop: true
                cache: false
                url: panel.visible && root.currentImagePath ? Util.fileUrl(root.currentImagePath) : ""
              }

              // Legibility scrim over bottom edge of the preview.
              Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.leftMargin: Style.space(2)
                anchors.rightMargin: Style.space(2)
                anchors.bottomMargin: Style.space(2)
                height: Style.space(42)
                gradient: Gradient {
                  GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, 0.0) }
                  GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.72) }
                }

                Row {
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.bottom: parent.bottom
                  anchors.leftMargin: Style.space(10)
                  anchors.rightMargin: Style.space(10)
                  anchors.bottomMargin: Style.space(7)
                  spacing: Style.space(8)

                  Text {
                    textFormat: Text.PlainText
                    text: root.currentImageName
                    color: "#ffffff"
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.bodySmall
                    font.bold: true
                    elide: Text.ElideMiddle
                    width: parent.width - (sourceTag.visible ? sourceTag.implicitWidth + parent.spacing : 0)
                    anchors.verticalCenter: parent.verticalCenter
                  }

                  Rectangle {
                    id: sourceTag
                    visible: root.lastSourceBadge !== ""
                    implicitWidth: sourceTagText.implicitWidth + Style.space(10)
                    implicitHeight: sourceTagText.implicitHeight + Style.space(4)
                    radius: Style.cornerRadius
                    color: Qt.rgba(1, 1, 1, 0.18)
                    anchors.verticalCenter: parent.verticalCenter

                    Text {
                      id: sourceTagText
                      textFormat: Text.PlainText
                      anchors.centerIn: parent
                      text: root.lastSourceBadge
                      color: "#ffffff"
                      font.family: root.contentFontFamily
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }
                  }
                }
              }
            }

            // Countdown text + elapsed interval progress bar.
            Column {
              id: scheduleFooter
              readonly property int pad: Style.space(10)
              width: parent.width
              padding: pad
              spacing: Style.space(8)

              Item {
                width: scheduleFooter.width - scheduleFooter.pad * 2
                implicitHeight: Math.max(countdownLabelText.implicitHeight, countdownValueText.implicitHeight)

                Text {
                  id: countdownLabelText
                  textFormat: Text.PlainText
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  text: "下次切换"
                  color: root.dimForeground
                  font.family: root.contentFontFamily
                  font.pixelSize: Style.font.bodySmall
                }

                Text {
                  id: countdownValueText
                  textFormat: Text.PlainText
                  anchors.left: countdownLabelText.right
                  anchors.leftMargin: Style.space(8)
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  horizontalAlignment: Text.AlignRight
                  elide: Text.ElideRight
                  text: root.countdownValue()
                  color: root.contentForeground
                  opacity: root.overdue ? 1.0 : 0.92
                  font.family: root.contentFontFamily
                  font.pixelSize: Style.font.bodySmall
                  font.bold: true
                }
              }

              Rectangle {
                id: progressTrack
                width: scheduleFooter.width - scheduleFooter.pad * 2
                height: Style.space(4)
                radius: height / 2
                color: Util.alpha(root.contentForeground, 0.14)

                Rectangle {
                  anchors.left: parent.left
                  anchors.top: parent.top
                  anchors.bottom: parent.bottom
                  radius: parent.radius
                  width: root.scheduleProgress > 0
                    ? Math.max(height, Math.round(parent.width * root.scheduleProgress))
                    : 0
                  color: Style.selectedStateColor(root.contentForeground, Commons.Color.accent)

                  Behavior on width {
                    NumberAnimation { duration: Style.duration(240); easing.type: Easing.OutCubic }
                  }
                }
              }
            }
          }
        }

        // ---- Primary Action: switch now (stays open to preview result) ----
        Button {
          id: switchButton
          width: parent.width
          text: root.switching ? "正在切换壁纸…" : "立即切换壁纸"
          iconText: "󰑐"
          iconSpinning: root.switching
          bordered: true
          focusable: true
          foreground: root.contentForeground
          fontFamily: root.contentFontFamily
          verticalPadding: Style.spacing.controlPaddingY + Style.space(2)
          enabled: !root.busy
          onClicked: root.run(["next", "--force", "--quiet"], true)
        }

        PanelSeparator { foreground: root.contentForeground }

        // ---- Source ----
        Column {
          width: parent.width
          spacing: Style.space(8)

          PanelSectionHeader {
            text: "图片来源"
            foreground: root.contentForeground
            fontFamily: root.contentFontFamily
          }

          SegmentedChoice {
            width: parent.width
            options: root.sourceChoices
            value: root.activeSource
            foreground: root.contentForeground
            fontFamily: root.contentFontFamily
            onChanged: function(v) { root.updateConfig("source", v) }
          }
        }

        // ---- Interval ----
        Column {
          width: parent.width
          spacing: Style.space(8)

          PanelSectionHeader {
            text: "切换间隔"
            foreground: root.contentForeground
            fontFamily: root.contentFontFamily
          }

          SegmentedChoice {
            width: parent.width
            options: root.intervalChoices
            value: String(root.activeIntervalHours)
            numeric: true
            foreground: root.contentForeground
            fontFamily: root.contentFontFamily
            onChanged: function(v) { root.updateConfig("interval_hours", Number(v)) }
          }
        }

        // ---- Bing archive depth (progressive disclosure when Bing is active) ----
        Item {
          width: parent.width
          height: root.showBingOptions ? bingSection.implicitHeight : 0
          opacity: root.showBingOptions ? 1 : 0
          clip: true
          visible: height > 0 || root.showBingOptions

          Behavior on height {
            NumberAnimation {
              duration: Style.duration(180)
              easing.type: Easing.Bezier
              easing.bezierCurve: Style.easeOut
            }
          }
          Behavior on opacity {
            NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic }
          }

          Column {
            id: bingSection
            width: parent.width
            spacing: Style.space(8)

            Item {
              width: parent.width
              implicitHeight: Math.max(bingHeader.implicitHeight, resolutionMeta.implicitHeight)

              PanelSectionHeader {
                id: bingHeader
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                text: "Bing 图库天数"
                foreground: root.contentForeground
                fontFamily: root.contentFontFamily
              }

              Text {
                id: resolutionMeta
                textFormat: Text.PlainText
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                text: root.activeResolution
                color: root.dimForeground
                font.family: root.contentFontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
              }
            }

            SegmentedChoice {
              width: parent.width
              options: root.archiveDayChoices
              value: String(root.activeArchiveDays)
              numeric: true
              foreground: root.contentForeground
              fontFamily: root.contentFontFamily
              onChanged: function(v) { root.updateConfig("bing_archive_days", Number(v)) }
            }
          }
        }

        PanelSeparator { foreground: root.contentForeground }

        // ---- Notifications ----
        Toggle {
          width: parent.width
          label: "切换通知"
          description: "壁纸更新时显示桌面通知"
          checked: root.notifyEnabled
          foreground: root.contentForeground
          fontFamily: root.contentFontFamily
          onClicked: root.toggleNotify()
        }
      }
    }
  }

  Process {
    id: statusProc
    command: [root.scriptPath, "status", "--json"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyStatus(text)
    }
    onExited: {
      root.busy = false
      root.switching = false
    }
  }

  Process {
    id: actionProc
    command: []
    running: false
    stdout: StdioCollector { waitForEnd: true }
    onExited: root.refresh()
  }
}
