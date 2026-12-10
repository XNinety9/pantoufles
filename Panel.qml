pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

Panel {
  id: root
  moduleName: "x99.pantoufles"
  ipcTarget: "x99.pantoufles"
  manageIpc: false

  // ---------------------------------------------------------------- state

  // The cursor walks the file list. The file under it is the one whose diff
  // is open (accordion), so j/k flips through diffs and a/s decide each one;
  // once a file is resolved it leaves the list and the next one slides in.
  property int cursorIndex: 0
  property string cursorPath: ""
  property bool cursorActive: false
  property string openPath: ""
  property string commitMessage: ""
  property string pendingConfirm: ""
  property string pendingTarget: ""

  readonly property Flickable panelFlick: panel.loadedContent ? panel.loadedContent.panelFlick : null
  readonly property Item fileColumn: panel.loadedContent ? panel.loadedContent.fileColumn : null
  readonly property Item commitField: panel.loadedContent ? panel.loadedContent.commitField : null
  readonly property var confirmDialog: panel.loadedContent ? panel.loadedContent.confirmDialog : null

  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color urgent: bar ? bar.urgent : Commons.Color.urgent
  readonly property color accent: Commons.Color.accent
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  // Diff colours follow the theme's green/red, falling back to accent/urgent.
  property string themeColorsText: ""
  readonly property color addColor: Model.themeColor(themeColorsText, ["green", "color2"]) || accent
  readonly property color delColor: Model.themeColor(themeColorsText, ["red", "color1"]) || urgent

  readonly property int panelWidth: Math.max(420, Math.min(1400, parseInt(setting("panelWidth", 760), 10) || 760))
  readonly property int panelMaxHeight: Math.max(300, Math.min(1600, parseInt(setting("panelMaxHeight", 860), 10) || 860))
  readonly property bool vertical: bar ? bar.vertical === true : false
  readonly property bool showCount: setting("showCount", true) !== false

  // The list as shown: filtered with `/`, grouped by folder when long.
  property string filterText: ""
  property bool filterActive: false
  readonly property var arranged: Model.arrange(cz.files, filterText)
  readonly property var files: arranged.files
  property bool helpOpen: false
  // The per-file button under the mouse: its diff shows which lines go.
  property string previewVerb: ""
  property string previewPath: ""
  readonly property var selectedFile: cursorIndex >= 0 && cursorIndex < files.length ? files[cursorIndex] : null

  // ---------------------------------------------------------------- strings

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function verbLabel(verb) { return strings.t("action." + verb) }

  function heroMeta() {
    if (!cz.installed) return strings.t("hero.notInstalled")
    if (!cz.loaded) return strings.t("hero.loading")
    if (cz.count === 0) return strings.t("hero.clean")
    return strings.tn("hero.drift", cz.count).arg(Commons.I18n.formatNumber(cz.count))
  }

  // Ticks while the panel is open so "checked 2 min ago" stays true.
  property double now: Date.now()
  Timer {
    interval: 15000
    repeat: true
    running: root.opened
    triggeredOnStart: true
    onTriggered: root.now = Date.now()
  }

  // How fresh the list is: "checking…" during a refresh, else its age.
  function freshness() {
    if (cz.refreshing) return strings.t("fresh.checking")
    if (cz.lastUpdated <= 0) return ""
    var minutes = Math.floor(Math.max(0, root.now - cz.lastUpdated) / 60000)
    if (minutes < 1) return strings.t("fresh.now")
    if (minutes < 60) return strings.tn("fresh.minutes", minutes).arg(Commons.I18n.formatNumber(minutes))
    var hours = Math.floor(minutes / 60)
    return strings.tn("fresh.hours", hours).arg(Commons.I18n.formatNumber(hours))
  }

  function heroLine() {
    var fresh = cz.installed && cz.loaded ? freshness() : ""
    return heroMeta() + (fresh !== "" ? " · " + fresh : "")
  }

  function isFileVerb(verb) { return verb === "apply" || verb === "readd" || verb === "forget" }

  function fileByPath(path) {
    for (var i = 0; i < files.length; i++) if (files[i].path === path) return files[i]
    return null
  }

  // "2/4 · Pushing to origin/main" for an action with several stages (or
  // a pull being undone), "" otherwise. Before the helper reports its first
  // stage, the first one it will go through.
  function stageText() {
    var plan = Model.stagesFor(cz.runningAction)
    var stage = cz.runningStage !== "" ? cz.runningStage : (plan.length > 1 ? plan[0] : "")
    if (stage === "" || (plan.length < 2 && stage !== "undo")) return ""
    var n = cz.runningStageCount
    var text
    if (stage === "backup" || stage === "commit" || stage === "restore")
      text = n >= 0 ? strings.tn("stage." + stage, n).arg(Commons.I18n.formatNumber(n)) : strings.t("stage." + stage + "Some")
    else
      text = strings.t("stage." + stage)
    if (text.indexOf("%1") !== -1)
      text = text.arg(cz.push.remote ? String(cz.push.remote) + "/" + String(cz.push.branch) : "")
    var i = plan.indexOf(stage)
    if (i < 0) return text
    return strings.t("stage.step").arg(Commons.I18n.formatNumber(i + 1)).arg(Commons.I18n.formatNumber(plan.length)).arg(text)
  }

  function runningText() {
    var running = strings.t("running." + cz.runningAction)
    if (running.indexOf("%1") !== -1) running = running.arg(Model.splitPath(cz.runningTarget).name)
    return running
  }

  // The outcome of an action, as the status bar and notifications say it.
  function resultText(verb, target, ok, message) {
    var detail = message !== "" ? " — " + message : ""
    if (!ok) return strings.t("status.failed").arg(verbLabel(verb)) + detail
    var done = strings.t("done." + verb)
    if (done.indexOf("%1") !== -1) done = done.arg(Model.splitPath(target).name)
    return done + detail
  }

  // What the status bar says: {tone: busy|ok|error, text, detail, retry},
  // or null when there is nothing to say and the key hints show instead.
  function statusInfo() {
    if (cz.busy) return { tone: "busy", text: runningText(), detail: stageText(), retry: false }
    var r = cz.lastResult
    var t = cz.terminal
    // A Merge/Edit terminal is open: unless something failed, say so.
    if (t && !(r && !r.ok)) {
      return { tone: "wait", text: strings.t("term." + t.verb).arg(Model.splitPath(t.path).name), retry: false }
    }
    if (r && r.info !== undefined) {
      var key = "term." + r.verb.replace(/^term-/, "") + (r.info ? ".still" : ".done")
      return { tone: r.info ? "info" : "ok", text: strings.t(key).arg(Model.splitPath(r.target).name), retry: false }
    }
    if (r && r.back) {
      var back = r.back === 1 ? strings.t("status.back").arg(Model.splitPath(r.target).name)
        : strings.tn("status.backMany", r.back).arg(Commons.I18n.formatNumber(r.back))
      return { tone: "error", text: back, retry: false }
    }
    if (r) {
      // An undo that was refused would be refused again.
      var canRetry = !r.ok && r.verb !== "undo" && (!isFileVerb(r.verb) || fileByPath(r.target) !== null)
      return { tone: r.ok ? "ok" : "error", text: resultText(r.verb, r.target, r.ok, r.message), retry: canRetry }
    }
    if (cz.lastError !== "") return { tone: "error", text: cz.lastError, retry: true }
    return null
  }

  // Run again what just failed, through the same path the user took
  // (confirmations included), against the panel's current state.
  function retry() {
    var r = cz.lastResult
    if (!r) { cz.refresh(); return }
    var verb = r.verb, target = r.target
    cz.dismissResult()
    if (verb === "pull") cz.run("pull")
    else if (verb === "commit-push") commitPush()
    else if (verb === "apply-all" || verb === "readd-all") askConfirm(verb)
    else { var f = fileByPath(target); if (f) fileAction(verb, f) }
  }

  // ---------------------------------------------------------------- cursor

  function setCursor(index, follow) {
    if (files.length === 0) { cursorIndex = -1; cursorPath = ""; return }
    cursorIndex = Math.max(0, Math.min(files.length - 1, index))
    cursorPath = files[cursorIndex].path
    if (follow !== false) openPath = cursorPath
    scrollCursorIntoView()
  }

  function moveCursor(dy) {
    if (!cursorActive) { cursorActive = true; if (cursorIndex < 0) setCursor(0); return }
    setCursor(cursorIndex + dy)
  }

  function toggleOpen(path) {
    openPath = openPath === path ? "" : path
  }

  function scrollCursorIntoView() {
    if (!panelFlick || !fileColumn) return
    Qt.callLater(function() {
      if (!panelFlick || !fileColumn) return
      var row = null
      for (var i = 0; i < fileColumn.children.length; i++) {
        var c = fileColumn.children[i]
        if (c.rowIndex === root.cursorIndex) { row = c; break }
      }
      if (!row) return
      var margin = Style.space(6)
      var top = row.mapToItem(panelFlick.contentItem, 0, 0).y
      // Show the header and as much of the open diff as fits.
      var bottom = top + Math.min(row.height, panelFlick.height - margin * 2)
      var maxY = Math.max(0, panelFlick.contentHeight - panelFlick.height)
      if (top < panelFlick.contentY + margin) panelFlick.contentY = Math.max(0, top - margin)
      else if (bottom > panelFlick.contentY + panelFlick.height - margin) panelFlick.contentY = Math.min(maxY, bottom + margin - panelFlick.height)
    })
  }

  onFilesChanged: {
    var idx = Model.nextCursor(files, cursorPath, cursorIndex)
    var wasOpen = openPath !== "" && openPath === cursorPath
    cursorIndex = idx
    cursorPath = idx >= 0 ? files[idx].path : ""
    // The resolved file vanished: open the one that took its place.
    if (wasOpen || openPath === "") openPath = cursorPath
    else {
      var stillThere = false
      for (var i = 0; i < files.length; i++) if (files[i].path === openPath) stillThere = true
      if (!stillThere) openPath = cursorPath
    }
  }

  // ---------------------------------------------------------------- actions

  function fileAction(verb, file) {
    var f = file || selectedFile
    if (cz.busy) { cz.refused(); return }
    if (!f || !Model.canDo(f, verb)) return
    if (verb === "merge") { cz.merge(f.path); return }
    if (verb === "edit") { cz.editSource(f.path); return }
    if (verb === "forget") { askConfirm("forget", f.path); return }
    cz.run(verb, f.path)
  }

  function askConfirm(verb, target) {
    if (cz.busy) { cz.refused(); return }
    if (!confirmDialog) return
    if (verb === "apply-all" && cz.applyCount === 0) return
    if (verb === "readd-all" && cz.keepCount === 0) return
    pendingConfirm = verb
    pendingTarget = target || ""
    confirmDialog.selectedIndex = 1
    confirmDialog.opened = true
  }

  function finishConfirm(accepted) {
    if (confirmDialog) confirmDialog.opened = false
    var verb = pendingConfirm, target = pendingTarget
    pendingConfirm = ""
    pendingTarget = ""
    if (accepted && verb !== "") cz.run(verb, target !== "" ? target : undefined)
    if (panel.loadedContent) panel.loadedContent.forceActiveFocus()
  }

  // The question, then the files it is about (the first eight).
  function confirmMessage() {
    var head = "", paths = [], extra = 0
    if (pendingConfirm === "apply-all") {
      head = strings.tn("confirm.applyAll", cz.applyCount).arg(Commons.I18n.formatNumber(cz.applyCount))
      paths = Model.bulkTargets("apply-all", cz.files).map(function(f) { return f.path })
      extra = cz.moreFiles
    } else if (pendingConfirm === "readd-all") {
      head = strings.tn("confirm.readdAll", cz.keepCount).arg(Commons.I18n.formatNumber(cz.keepCount))
      paths = Model.bulkTargets("readd-all", cz.files).map(function(f) { return f.path })
    } else if (pendingConfirm === "forget") {
      head = strings.t("confirm.forget")
      paths = [pendingTarget]
    } else {
      return ""
    }
    var list = Model.confirmList(paths, extra, 8)
    var body = list.lines.map(function(path) { return "• ~/" + path }).join("\n")
    if (list.more > 0) body += "\n" + strings.tn("confirm.more", list.more).arg(Commons.I18n.formatNumber(list.more))
    return head + (body !== "" ? "\n\n" + body : "")
  }

  // Under "everything is in sync": how the dotfiles repo stands.
  function cleanDetail() {
    if (!cz.git || cz.git.available === false) return strings.t("empty.detail")
    if (cz.gitOperation !== "") return strings.t("clean.repoBusy")
    if (cz.gitDirty > 0) return strings.tn("clean.repoDirty", cz.gitDirty).arg(Commons.I18n.formatNumber(cz.gitDirty))
    if (cz.behind > 0) return strings.tn("clean.repoBehind", cz.behind).arg(Commons.I18n.formatNumber(cz.behind))
    var ahead = Math.max(cz.ahead, cz.pushAhead)
    if (ahead > 0) return strings.tn("clean.repoAhead", ahead).arg(Commons.I18n.formatNumber(ahead))
    var upstream = String(cz.git.upstream || "")
    return upstream !== "" ? strings.t("clean.repoSynced").arg(upstream) : strings.t("clean.repoClean")
  }

  // Keys, in the order the help lists them: [keys, what they do].
  readonly property var helpRows: [
    ["j / k", strings.t("help.move")], ["⏎ / Space", strings.t("help.open")],
    ["s", strings.t("help.readd")], ["a", strings.t("help.apply")],
    ["m", strings.t("help.merge")], ["e", strings.t("help.edit")], ["f", strings.t("help.forget")],
    ["S / A", strings.t("help.bulk")], ["u", strings.t("help.undo")], ["/", strings.t("help.filter")],
    ["p", strings.t("help.pull")], ["c", strings.t("help.commit")], ["L", strings.t("help.lazygit")],
    ["b", strings.t("help.backups")], ["r", strings.t("help.refresh")], ["x", strings.t("help.dismiss")],
    ["?", strings.t("help.help")], ["Esc", strings.t("help.close")]
  ]

  function openFilter() {
    filterActive = true
    var field = panel.loadedContent ? panel.loadedContent.filterField : null
    if (field) field.forceActiveFocus()
  }

  // Esc in the filter: drop it and go back to the list.
  function clearFilter() {
    filterText = ""
    filterActive = false
    if (panel.loadedContent) panel.loadedContent.forceActiveFocus()
  }

  function commitPush() {
    if (cz.busy) { cz.refused(); return }
    // The fingerprint of the change list on screen and the token of the
    // push destination on screen: the helper commits only that exact set
    // and pushes only there.
    cz.run("commit-push", cz.git ? String(cz.git.fingerprint || "") : "", commitMessage.trim(),
           String(cz.push.token || ""))
  }

  // An action that failed while the panel was closed: the bar icon stays in
  // the urgent colour until the panel is opened.
  property bool needsAttention: false

  // The panel was closed before the action ended: say how it went. The
  // text is neutralized (the daemon reads markup, see Model.notificationText)
  // and goes as its own argument, never through a shell; clicking the
  // notification opens the panel.
  function notifyResult(verb, target, ok, message) {
    Quickshell.execDetached(["omarchy-notification-send",
      "--app-name", "Pantoufles", "-g", ok ? "󰋜" : "󰀨", "-u", ok ? "low" : "normal",
      "Pantoufles", Model.notificationText(resultText(verb, target, ok, message)),
      "--exec", "omarchy-shell", root.ipcTarget, "open"])
  }

  // The bar icon's tooltip: what runs, what failed, or the drift count.
  function barTooltip() {
    if (cz.busy) {
      var stage = stageText()
      return runningText() + (stage !== "" ? "\n" + stage : "")
    }
    if (cz.terminal) return strings.t("term." + cz.terminal.verb).arg(Model.splitPath(cz.terminal.path).name)
    if (needsAttention && cz.lastResult && !cz.lastResult.ok)
      return resultText(cz.lastResult.verb, cz.lastResult.target, false, cz.lastResult.message)
    return heroMeta()
  }

  Connections {
    target: cz
    function onActionFinished(verb, target, ok, message) {
      if (verb === "commit-push" && ok) root.commitMessage = ""
      if (!root.opened) {
        root.notifyResult(verb, target, ok, message)
        if (!ok) root.needsAttention = true
      }
    }
  }

  // ---------------------------------------------------------------- lifecycle

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onOpenedChanged: if (opened) {
    needsAttention = false
    // Each opening starts from the whole list.
    filterText = ""
    filterActive = false
    helpOpen = false
    cursorActive = false
    themeFile.reload()
    cz.refresh()
    if (panelFlick) panelFlick.contentY = 0
    if (openPath === "" && files.length > 0) setCursor(0)
    Qt.callLater(function() { if (panel.loadedContent) panel.loadedContent.forceActiveFocus() })
  }

  Service {
    id: cz
    settings: root.settings
  }

  FileView {
    id: themeFile
    path: Commons.Color.currentThemePath + "/colors.toml"
    printErrors: false
    onLoaded: root.themeColorsText = text()
  }

  Connections {
    target: Commons.Color
    function onAccentChanged() { themeFile.reload() }
  }

  ShellIpc {
    target: root.ipcTarget
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function refresh(): string { cz.refresh(); return "ok" }
    function status(): string { return cz.count + " file(s) out of sync" }  // i18n: ignore
  }

  // ---------------------------------------------------------------- bar

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    // While an action runs the house becomes a spinner, so an action left
    // running with the panel closed still shows; a failure meanwhile turns
    // it urgent until the panel is opened.
    text: cz.busy ? "󰝲" : "󰋜"
    active: root.needsAttention
    labelText: root.showCount && cz.count > 0 && !root.vertical ? Commons.I18n.formatNumber(cz.count) : ""
    opacity: cz.busy || root.needsAttention || cz.count > 0 || cz.gitDirty > 0 || cz.ahead > 0 ? 1.0 : 0.55
    tooltipText: root.barTooltip()
    NumberAnimation on textRotation {
      running: cz.busy && !Style.reduceMotion
      from: 0; to: 360; duration: Style.duration(900); loops: Animation.Infinite
      onRunningChanged: if (!running) button.textRotation = 0
    }
    onPressed: function(b) {
      if (b === Qt.RightButton) cz.refresh()
      else if (b === Qt.MiddleButton) cz.openLazygit()
      else root.toggle()
    }
  }

  // ---------------------------------------------------------------- panel

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(root.panelWidth))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Style.space(root.panelMaxHeight))

    content: PanelKeyCatcher {
      id: keyCatcher
      property alias panelFlick: panelFlick
      property alias fileColumn: fileColumn
      property alias commitField: commitInput
      property alias confirmDialog: confirm
      property alias filterField: filterInput

      anchors.fill: parent
      implicitHeight: topBlock.implicitHeight + Style.space(12) + column.implicitHeight + Style.space(10) + statusArea.implicitHeight
      blocked: commitInput.activeFocus || filterInput.activeFocus || confirm.opened

      onMoveRequested: function(dx, dy) { if (root.helpOpen) return; if (dy !== 0) root.moveCursor(dy) }
      onActivateRequested: {
        if (root.helpOpen) { root.helpOpen = false; return }
        if (!root.cursorActive) { root.cursorActive = true; if (root.cursorIndex < 0) root.setCursor(0); return }
        if (root.selectedFile) root.toggleOpen(root.selectedFile.path)
      }
      onCloseRequested: {
        if (root.helpOpen) root.helpOpen = false
        else root.close()
      }
      // The kit reads x (and Delete) as "delete": here it dismisses the message.
      onDeleteRequested: { if (root.helpOpen) root.helpOpen = false; else cz.dismissResult() }
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(t) {
        if (root.helpOpen) { root.helpOpen = false; return }
        if (t === "?") root.helpOpen = true
        else if (t === "/") root.openFilter()
        else if (t === "a") root.fileAction("apply")
        else if (t === "s") root.fileAction("readd")
        else if (t === "m") root.fileAction("merge")
        else if (t === "e") root.fileAction("edit")
        else if (t === "f") root.fileAction("forget")
        else if (t === "A") root.askConfirm("apply-all")
        else if (t === "S") root.askConfirm("readd-all")
        else if (t === "r" || t === "R") cz.refresh()
        else if (t === "p") cz.run("pull")
        else if (t === "u") { if (cz.busy) cz.refused(); else cz.undo() }
        else if (t === "c") commitInput.forceActiveFocus()
        else if (t === "L") cz.openLazygit()
        else if (t === "b") cz.openBackups()
      }

      // ? : every key, over the panel; any key or click closes it.
      Rectangle {
        anchors.fill: parent
        z: 40
        visible: root.helpOpen
        color: Util.alpha(Commons.Color.background, 0.85)

        MouseArea { anchors.fill: parent; onClicked: root.helpOpen = false }

        Column {
          anchors.centerIn: parent
          width: Math.min(parent.width - Style.space(32), Style.space(460))
          spacing: Style.space(10)

          PanelSectionHeader {
            text: strings.t("help.title")
            foreground: root.foreground
            fontFamily: root.fontFamily
          }

          GridLayout {
            width: parent.width
            columns: 2
            columnSpacing: Style.space(16)
            rowSpacing: Style.space(4)

            Repeater {
              model: root.helpRows.length * 2
              Text {
                required property int index
                readonly property bool isKey: index % 2 === 0
                textFormat: Text.PlainText
                text: root.helpRows[Math.floor(index / 2)][isKey ? 0 : 1]
                color: isKey ? root.accent : root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                font.bold: isKey
                Layout.fillWidth: !isKey
                wrapMode: Text.WordWrap
              }
            }
          }
        }
      }

      ConfirmDialog {
        id: confirm
        anchors.fill: parent
        z: 50
        message: root.confirmMessage()
        confirmText: root.pendingConfirm !== "" ? root.verbLabel(root.pendingConfirm) : ""
        foreground: root.foreground
        fontFamily: root.fontFamily
        onCanceled: root.finishConfirm(false)
        onConfirmed: root.finishConfirm(true)

        Item {
          focus: confirm.opened
          Keys.onPressed: function(event) { if (confirm.handleKey(event)) event.accepted = true }
        }
      }

      ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // ------------------------------------------------ fixed header
        Column {
          id: topBlock
          Layout.fillWidth: true
          spacing: Style.space(10)

          PanelHero {
            id: hero
            width: parent.width
            title: "Pantoufles"
            meta: root.heroLine()
            foreground: root.foreground
            fontFamily: root.fontFamily
            iconOpacity: cz.count > 0 ? 1.0 : 0.6
            iconComponent: Component {
              Text {
                text: "󰋜"
                color: cz.count > 0 ? root.accent : root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.display
              }
            }
            trailingControl: Component {
              Row {
                spacing: Style.space(4)

                PanelActionButton {
                  iconText: "󰑐"
                  tooltipText: strings.t("tip.refresh")
                  foreground: hero.foreground
                  fontFamily: hero.fontFamily
                  enabled: !cz.refreshing
                  onClicked: cz.refresh()
                  NumberAnimation on rotation {
                    running: cz.refreshing
                    from: 0; to: 360; duration: 900
                    loops: Animation.Infinite
                  }
                  onRotationChanged: if (!cz.refreshing && rotation !== 0) rotation = 0
                }

                PanelActionButton {
                  iconText: "󰁯"
                  tooltipText: strings.t("tip.backups")
                  foreground: hero.foreground
                  fontFamily: hero.fontFamily
                  onClicked: cz.openBackups()
                }

                PanelActionButton {
                  iconText: ""
                  tooltipText: strings.t("tip.lazygit")
                  foreground: hero.foreground
                  fontFamily: hero.fontFamily
                  enabled: cz.sourceDir !== ""
                  onClicked: cz.openLazygit()
                }
              }
            }
          }

          // A thin moving line while chezmoi status runs, so stale content
          // never passes for fresh. Its room is kept, so nothing jumps.
          Item {
            width: parent.width
            height: 2
            clip: true
            opacity: cz.refreshing ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Style.duration(cz.refreshing ? 180 : 120) } }
            Rectangle {
              id: refreshSweep
              width: parent.width * 0.3
              height: parent.height
              radius: 1
              color: Util.alpha(root.accent, 0.8)
              NumberAnimation on x {
                running: cz.refreshing && !Style.reduceMotion
                from: -refreshSweep.width; to: refreshSweep.parent.width
                duration: Style.duration(1100); loops: Animation.Infinite
              }
            }
          }

          // Bulk actions, for when you're sure.
          RowLayout {
            visible: cz.count > 0
            width: parent.width
            spacing: Style.space(8)

            ActionButton {
              Layout.fillWidth: true
              Layout.preferredWidth: 1
              verb: "readd-all"
              idleIcon: "󰕒"
              text: strings.t("bulk.readdAll")
              tip: strings.t("bulk.readdAllTip")
              available: cz.keepCount > 0 && root.filterText === ""
              reason: root.filterText !== "" ? strings.t("why.filtered") : strings.t("why.readdAll")
              onActivated: root.askConfirm("readd-all")
            }

            ActionButton {
              Layout.fillWidth: true
              Layout.preferredWidth: 1
              verb: "apply-all"
              idleIcon: "󰇚"
              text: strings.t("bulk.applyAll")
              tip: strings.t("bulk.applyAllTip")
              available: cz.applyCount > 0 && root.filterText === ""
              reason: root.filterText !== "" ? strings.t("why.filtered") : strings.t("why.applyAll")
              onActivated: root.askConfirm("apply-all")
            }
          }
        }

        Item { Layout.fillWidth: true; implicitHeight: Style.space(12) }

        // ------------------------------------------------ scrolling body
        Flickable {
          id: panelFlick
          Layout.fillWidth: true
          Layout.fillHeight: true
          contentWidth: width
          contentHeight: column.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          flickableDirection: Flickable.VerticalFlick
          interactive: contentHeight > height
          ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

          Column {
            id: column
            width: panelFlick.width
            spacing: Style.space(12)

            // Not installed / all clean.
            Column {
              visible: cz.loaded && cz.count === 0 && cz.lastError === ""
              width: parent.width
              spacing: Style.space(4)
              topPadding: Style.space(10)
              bottomPadding: Style.space(10)

              Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: cz.installed ? "󰄬" : "󰅙"
                color: cz.installed ? root.addColor : root.urgent
                font.family: root.fontFamily
                font.pixelSize: Style.font.display
              }
              Text {
                textFormat: Text.PlainText
                anchors.horizontalCenter: parent.horizontalCenter
                text: cz.installed ? strings.t("empty.title") : strings.t("hero.notInstalled")
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
              }
              // And the repo: anything left to commit, pull or push?
              Text {
                textFormat: Text.PlainText
                visible: cz.installed
                anchors.horizontalCenter: parent.horizontalCenter
                text: root.cleanDetail()
                color: cz.gitDirty > 0 || cz.behind > 0 || cz.ahead > 0 || cz.pushAhead > 0 || cz.gitOperation !== ""
                  ? root.accent : root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }
            }

            Column {
              visible: cz.count > 0
              width: parent.width
              spacing: Style.space(8)

              RowLayout {
                width: parent.width
                PanelSectionHeader {
                  Layout.fillWidth: true
                  text: strings.t("section.files")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                }
                // Legend for the diff colours.
                Text {
                  textFormat: Text.PlainText
                  text: "− " + strings.t("legend.chezmoi")
                  color: root.delColor
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
                Text {
                  textFormat: Text.PlainText
                  text: "+ " + strings.t("legend.local")
                  color: root.addColor
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  Layout.leftMargin: Style.space(8)
                }
              }

              // / : narrow the list by path. Esc clears it, Enter or ↓ goes
              // back to the list.
              RowLayout {
                visible: root.filterActive || root.filterText !== ""
                width: parent.width
                spacing: Style.space(8)

                SafeTextField {
                  id: filterInput
                  Layout.fillWidth: true
                  maximumLength: 200
                  foreground: root.foreground
                  placeholderText: strings.t("filter.placeholder")
                  text: root.filterText
                  onTextChanged: root.filterText = text
                  Keys.onPressed: function(event) {
                    if (event.key === Qt.Key_Escape) {
                      root.clearFilter()
                      event.accepted = true
                    } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Down) {
                      keyCatcher.forceActiveFocus()
                      root.cursorActive = true
                      root.setCursor(0)
                      event.accepted = true
                    }
                  }
                }
                Text {
                  textFormat: Text.PlainText
                  text: strings.t("filter.count").arg(Commons.I18n.formatNumber(root.files.length)).arg(Commons.I18n.formatNumber(cz.files.length))
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
              }

              Text {
                textFormat: Text.PlainText
                visible: root.filterText !== "" && root.files.length === 0
                width: parent.width
                text: strings.t("filter.none").arg(root.filterText)
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideMiddle
              }

              Column {
                id: fileColumn
                width: parent.width
                spacing: Style.space(6)

                Repeater {
                  model: root.files
                  // A folder heading above the first file of each folder
                  // (when the list is grouped), then the file.
                  Column {
                    id: fileSlot
                    required property var modelData
                    required property int index
                    readonly property int rowIndex: index
                    readonly property string dir: Model.splitPath(modelData.path).dir
                    readonly property bool startsGroup: root.arranged.grouped
                      && (index === 0 || Model.splitPath(root.files[index - 1].path).dir !== dir)
                    width: fileColumn.width
                    spacing: Style.space(4)
                    topPadding: startsGroup && index > 0 ? Style.space(6) : 0

                    RowLayout {
                      visible: fileSlot.startsGroup
                      width: parent.width
                      spacing: Style.space(6)
                      Text {
                        text: "󰉋"
                        color: root.dim
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.bodySmall
                      }
                      Text {
                        textFormat: Text.PlainText
                        Layout.fillWidth: true
                        text: "~/" + fileSlot.dir
                        color: root.dim
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.bodySmall
                        font.bold: true
                        elide: Text.ElideMiddle
                      }
                      Text {
                        textFormat: Text.PlainText
                        text: Commons.I18n.formatNumber(root.arranged.counts[fileSlot.dir] || 0)
                        color: root.dim
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                      }
                    }

                    FileRow {
                      width: fileSlot.width
                      file: fileSlot.modelData
                      rowIndex: fileSlot.index
                      showDir: !root.arranged.grouped
                    }
                  }
                }
              }

              Text {
                textFormat: Text.PlainText
                visible: cz.moreFiles > 0
                width: parent.width
                text: strings.tn("files.more", cz.moreFiles).arg(Commons.I18n.formatNumber(cz.moreFiles))
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                horizontalAlignment: Text.AlignHCenter
              }
            }

            PanelSeparator {
              visible: cz.git !== null && cz.git.available !== false
              foreground: root.foreground
            }

            // ------------------------------------------------ source repo
            Column {
              visible: cz.git !== null && cz.git.available !== false
              width: parent.width
              spacing: Style.space(8)

              PanelSectionHeader {
                text: strings.t("section.repo")
                foreground: root.foreground
                fontFamily: root.fontFamily
              }

              RowLayout {
                width: parent.width
                spacing: Style.space(10)

                Text {
                  text: ""
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.icon
                }
                Text {
                  textFormat: Text.PlainText
                  text: cz.git ? String(cz.git.branch || "?") : ""
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.body
                }
                Badge { visible: cz.ahead > 0; label: "↑" + Commons.I18n.formatNumber(cz.ahead); tint: root.accent }
                Badge { visible: cz.behind > 0; label: "↓" + Commons.I18n.formatNumber(cz.behind); tint: root.urgent }
                Text {
                  textFormat: Text.PlainText
                  Layout.fillWidth: true
                  text: cz.gitDirty > 0
                    ? strings.tn("repo.dirty", cz.gitDirty).arg(Commons.I18n.formatNumber(cz.gitDirty))
                    : (cz.ahead > 0 ? strings.t("repo.unpushed") : strings.t("repo.clean"))
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  elide: Text.ElideRight
                }
              }

              // The push destination, exactly as Commit & push will use it.
              Text {
                width: parent.width
                textFormat: Text.PlainText
                text: cz.canPush
                  ? strings.t("repo.pushTo").arg(String(cz.push.remote) + "/" + String(cz.push.branch)
                      + " (" + String(cz.push.url || "") + ")")
                  : (String(cz.push.error || "") !== "" ? strings.t("repo.noPush").arg(String(cz.push.error)) : "")
                visible: text !== ""
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                elide: Text.ElideMiddle
              }

              // Uncommitted source files, compact.
              Column {
                visible: cz.gitDirty > 0
                width: parent.width
                spacing: Style.space(2)
                // Every file Commit & push would record is listed (scroll
                // past ~8 rows); the helper refuses to commit a set the panel
                // couldn't show in full.
                ListView {
                  id: dirtyList
                  width: parent.width
                  height: Math.min(contentHeight, Style.space(18) * 8)
                  clip: true
                  boundsBehavior: Flickable.StopAtBounds
                  model: cz.git && cz.git.dirty ? cz.git.dirty : []
                  delegate: Row {
                    id: dirtyRow
                    required property var modelData
                    spacing: Style.space(8)
                    Text {
                      textFormat: Text.PlainText
                      width: Style.space(22)
                      text: String(dirtyRow.modelData.code || "")
                      color: dirtyRow.modelData.code === "A" || dirtyRow.modelData.code === "??" ? root.addColor : (dirtyRow.modelData.code === "D" ? root.delColor : root.accent)
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                    }
                    Text {
                      textFormat: Text.PlainText
                      text: String(dirtyRow.modelData.path || "")
                      color: root.dim
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                    }
                  }
                }
                Text {
                  textFormat: Text.PlainText
                  visible: dirtyList.contentHeight > dirtyList.height || cz.gitDirty > dirtyList.count
                  text: cz.gitDirty > dirtyList.count ? strings.t("repo.tooMany") : strings.t("repo.scroll")
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
              }

              SafeTextField {
                id: commitInput
                width: parent.width
                maximumLength: 2000
                foreground: root.foreground
                placeholderText: strings.t("repo.messagePlaceholder")
                text: root.commitMessage
                onTextChanged: root.commitMessage = text
                Keys.onPressed: function(event) {
                  if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    root.commitPush()
                    keyCatcher.forceActiveFocus()
                    event.accepted = true
                  } else if (event.key === Qt.Key_Escape) {
                    keyCatcher.forceActiveFocus()
                    event.accepted = true
                  }
                }
              }

              RowLayout {
                width: parent.width
                spacing: Style.space(8)

                ActionButton {
                  Layout.fillWidth: true
                  Layout.preferredWidth: 1
                  verb: "pull"
                  idleIcon: "󰓂"
                  text: strings.t("action.pull")
                  available: !!cz.git && String(cz.git.upstream || "") !== ""
                  reason: strings.t("why.pull")
                  onActivated: cz.run("pull")
                }
                ActionButton {
                  Layout.fillWidth: true
                  Layout.preferredWidth: 1
                  verb: "commit-push"
                  idleIcon: "󰜘"
                  text: strings.t("action.commit-push")
                  available: cz.gitDirty > 0 || (cz.canPush && cz.pushAhead > 0)
                  reason: strings.t("why.commitPush")
                  onActivated: root.commitPush()
                }
              }
            }
          }
        }

        Item { Layout.fillWidth: true; implicitHeight: Style.space(10) }

        // ------------------------------------------------ status / key hints
        // Always on screen, whatever the scroll: what is running (and for
        // how long), what just happened, or what failed. With nothing to
        // say, the key hints.
        Item {
          id: statusArea
          Layout.fillWidth: true
          readonly property var info: root.statusInfo()
          // Kept while the box fades out, so its text doesn't blank first.
          property var shown: null
          onInfoChanged: if (info) shown = info
          Component.onCompleted: shown = info
          readonly property string tone: shown ? shown.tone : ""
          readonly property color tint: tone === "busy" || tone === "wait" || tone === "info" ? root.accent
            : (tone === "ok" ? root.addColor : root.urgent)
          implicitHeight: Math.max(footer.implicitHeight, info ? statusBox.implicitHeight : 0)

          Text {
            id: footer
            width: parent.width
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: strings.t("footer.keys")
            color: root.dim
            opacity: statusArea.info ? 0 : 0.8
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: Style.duration(120) } }
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignHCenter
          }

          Rectangle {
            id: statusBox
            width: parent.width
            anchors.verticalCenter: parent.verticalCenter
            implicitHeight: statusRow.implicitHeight + Style.space(8)
            radius: Style.cornerRadius
            color: Util.alpha(statusArea.tint, 0.10)
            border.width: 1
            border.color: Util.alpha(statusArea.tint, 0.35)
            opacity: statusArea.info ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: Style.duration(statusArea.info ? 180 : 120); easing.type: Easing.OutCubic } }
            transform: Translate { id: nudge }

            RowLayout {
              id: statusRow
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              anchors.leftMargin: Style.space(10)
              anchors.rightMargin: Style.space(4)
              spacing: Style.space(8)

              Text {
                id: statusIcon
                textFormat: Text.PlainText
                text: statusArea.tone === "busy" ? "󰝲" : (statusArea.tone === "wait" ? "󰆍"
                  : (statusArea.tone === "ok" ? "󰗠" : (statusArea.tone === "info" ? "󰋽" : "󰀨")))
                color: statusArea.tint
                font.family: root.fontFamily
                font.pixelSize: Style.font.icon
                Layout.alignment: Qt.AlignVCenter
                RotationAnimation on rotation {
                  running: statusArea.tone === "busy" && !Style.reduceMotion
                  from: 0; to: 360; duration: Style.duration(900); loops: Animation.Infinite
                  // The result icon that replaces the spinner stands upright.
                  onRunningChanged: if (!running) statusIcon.rotation = 0
                }
              }

              ColumnLayout {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                Layout.topMargin: Style.space(4)
                Layout.bottomMargin: Style.space(4)
                spacing: Style.space(2)

                Text {
                  textFormat: Text.PlainText
                  Layout.fillWidth: true
                  text: statusArea.shown ? statusArea.shown.text : ""
                  color: statusArea.tone === "busy" || statusArea.tone === "wait" ? root.foreground : statusArea.tint
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  wrapMode: statusArea.tone === "busy" ? Text.NoWrap : Text.WordWrap
                  elide: Text.ElideMiddle
                  maximumLineCount: 4
                }

                // Where a long action is: "2/4 · Pushing to origin/main".
                Text {
                  textFormat: Text.PlainText
                  Layout.fillWidth: true
                  visible: text !== ""
                  text: statusArea.tone === "busy" && statusArea.shown && statusArea.shown.detail ? statusArea.shown.detail : ""
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  elide: Text.ElideRight
                }
              }

              // Proof that a long action is still going.
              Text {
                textFormat: Text.PlainText
                visible: statusArea.tone === "busy" && cz.elapsed >= 3
                text: strings.t("status.elapsed").arg(Commons.I18n.formatNumber(cz.elapsed))
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                font.features: { "tnum": 1 }
                Layout.alignment: Qt.AlignVCenter
              }

              Button {
                visible: statusArea.tone === "error" && !!statusArea.shown && statusArea.shown.retry === true
                iconText: "󰑓"
                text: strings.t("status.retry")
                foreground: root.foreground
                fontFamily: root.fontFamily
                fontSize: Style.font.bodySmall
                Layout.alignment: Qt.AlignVCenter
                onClicked: root.retry()
              }

              // Puts back what the last action changed, from its backup.
              Button {
                visible: statusArea.tone === "ok" && cz.undoToken !== "" && !cz.busy
                iconText: "󰕌"
                text: strings.t("status.undo")
                tooltipText: strings.t("status.undoTip")
                foreground: root.foreground
                fontFamily: root.fontFamily
                fontSize: Style.font.bodySmall
                Layout.alignment: Qt.AlignVCenter
                onClicked: cz.undo()
              }

              // Brings the Merge/Edit terminal back to the front.
              Button {
                visible: statusArea.tone === "wait"
                iconText: "󰆍"
                text: strings.t("status.show")
                foreground: root.foreground
                fontFamily: root.fontFamily
                fontSize: Style.font.bodySmall
                Layout.alignment: Qt.AlignVCenter
                onClicked: cz.showTerminal()
              }

              PanelActionButton {
                visible: statusArea.tone === "ok" || statusArea.tone === "info" || (statusArea.tone === "error" && !!cz.lastResult)
                iconText: "󰅖"
                tooltipText: strings.t("status.dismiss")
                foreground: root.foreground
                fontFamily: root.fontFamily
                Layout.alignment: Qt.AlignVCenter
                onClicked: cz.dismissResult()
              }
            }

            // A key or click that came while another action runs: a small
            // shake says "wait for this one".
            SequentialAnimation {
              id: shake
              NumberAnimation { target: nudge; property: "x"; to: 5; duration: Style.duration(50); easing.type: Easing.OutCubic }
              NumberAnimation { target: nudge; property: "x"; to: -5; duration: Style.duration(70); easing.type: Easing.OutCubic }
              NumberAnimation { target: nudge; property: "x"; to: 3; duration: Style.duration(60); easing.type: Easing.OutCubic }
              NumberAnimation { target: nudge; property: "x"; to: 0; duration: Style.duration(60); easing.type: Easing.OutCubic }
            }

            Connections {
              target: cz
              function onRefused() { shake.restart() }
            }
          }
        }
      }
    }
  }

  // ================================================================ rows

  // A button for one helper action. While that action runs, its icon turns
  // into a spinner and it stays lit; while another one runs, or when there
  // is nothing for it to do, it fades back. It stays clickable while busy so
  // a click is answered (the status bar shakes) instead of ignored.
  //
  // With nothing to do it stays hoverable, so its tooltip can say why
  // (`reason`), and a click does nothing: handlers use `activated`.
  component ActionButton: Button {
    id: actionButton
    property string verb: ""
    property string target: ""
    property string idleIcon: ""
    property bool available: true
    property string reason: ""
    property string tip: ""
    signal activated()
    readonly property bool working: cz.busy && cz.runningAction === verb
      && (!root.isFileVerb(verb) || cz.runningTarget === target)
    // Its Merge/Edit terminal is open.
    readonly property bool waiting: !!cz.terminal && cz.terminal.verb === verb && cz.terminal.path === target

    iconText: working ? "󰝲" : (waiting ? "󰆍" : idleIcon)
    iconSpinning: working
    active: working || waiting
    bordered: true
    foreground: root.foreground
    fontFamily: root.fontFamily
    tooltipText: !available && reason !== "" ? reason : tip
    onClicked: if (available) actionButton.activated()
    onHovered: function(isHovered) {
      if (verb !== "readd" && verb !== "apply") return
      if (isHovered) { root.previewVerb = verb; root.previewPath = target }
      else if (root.previewVerb === verb && root.previewPath === target) { root.previewVerb = ""; root.previewPath = "" }
    }
    opacity: working ? 1 : (!available ? 0.4 : (cz.busy ? 0.55 : 1))
    Behavior on opacity { NumberAnimation { duration: Style.duration(150); easing.type: Easing.OutCubic } }
  }

  component Badge: Rectangle {
    property string label: ""
    property color tint: root.accent
    implicitWidth: badgeText.implicitWidth + Style.space(10)
    implicitHeight: badgeText.implicitHeight + Style.space(2)
    radius: height / 2
    color: Util.alpha(tint, 0.16)
    border.width: 1
    border.color: Util.alpha(tint, 0.45)
    Text {
      id: badgeText
      anchors.centerIn: parent
      textFormat: Text.PlainText
      text: parent.label
      color: parent.tint
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
    }
  }

  component FileRow: CursorSurface {
    id: row
    property var file: null
    property int rowIndex: 0
    property bool showDir: true
    readonly property bool isOpen: file && root.openPath === file.path
    readonly property bool isBusy: file && cz.busy && cz.runningTarget === file.path
    readonly property bool inTerminal: !!file && !!cz.terminal && cz.terminal.path === file.path
    readonly property var parts: Model.splitPath(file ? file.path : "")
    readonly property color kindColor: !file ? root.foreground
      : (file.kind === "missing" ? root.addColor : (file.kind === "removed" ? root.delColor : root.accent))

    hasCursor: root.cursorActive && root.cursorIndex === rowIndex
    current: isOpen && !hasCursor
    foreground: root.foreground
    implicitHeight: body.implicitHeight + Style.space(14)

    ColumnLayout {
      id: body
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.margins: Style.space(10)
      anchors.topMargin: Style.space(7)
      spacing: Style.space(8)

      // -------- header line
      Item {
        Layout.fillWidth: true
        implicitHeight: headerRow.implicitHeight

        MouseArea {
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onEntered: { root.cursorActive = true; root.setCursor(row.rowIndex, false) }
          onClicked: { root.setCursor(row.rowIndex, false); root.toggleOpen(row.file.path) }
        }

        RowLayout {
          id: headerRow
          anchors.left: parent.left
          anchors.right: parent.right
          spacing: Style.space(8)

          Text {
            textFormat: Text.PlainText
            text: row.isBusy ? "󰝲" : (row.inTerminal ? "󰆍" : Model.statusGlyph(row.file ? row.file.kind : ""))
            color: row.kindColor
            font.family: root.fontFamily
            font.pixelSize: Style.font.icon
            Layout.alignment: Qt.AlignVCenter
            RotationAnimation on rotation { running: row.isBusy; from: 0; to: 360; duration: 1200; loops: Animation.Infinite }
          }

          Text {
            textFormat: Text.PlainText
            visible: row.showDir
            text: Model.shortDir(row.parts.dir, 44)
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            Layout.alignment: Qt.AlignVCenter
            Layout.maximumWidth: implicitWidth
          }
          Text {
            textFormat: Text.PlainText
            text: row.parts.name
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
            font.bold: true
            elide: Text.ElideRight
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            Layout.leftMargin: row.showDir ? -Style.space(8) : 0
          }

          Badge { visible: row.file && row.file.template; label: "tmpl"; tint: root.accent }
          Badge { visible: row.file && row.file.encrypted; label: "age"; tint: root.accent }
          Badge {
            visible: row.file && row.file.kind !== "modified"
            label: row.file ? strings.t("kind." + row.file.kind) : ""
            tint: row.kindColor
          }

          Text {
            textFormat: Text.PlainText
            visible: row.file && row.file.removed > 0
            text: "−" + Commons.I18n.formatNumber(row.file ? row.file.removed : 0)
            color: root.delColor
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
          }
          Text {
            textFormat: Text.PlainText
            visible: row.file && row.file.added > 0
            text: "+" + Commons.I18n.formatNumber(row.file ? row.file.added : 0)
            color: root.addColor
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
          }
          Text {
            text: row.isOpen ? "󰅀" : (LayoutMirroring.enabled ? "󰅁" : "󰅂")
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.icon
          }
        }
      }

      // -------- diff
      Rectangle {
        visible: row.isOpen
        Layout.fillWidth: true
        implicitHeight: diffColumn.implicitHeight + Style.space(12)
        radius: Style.cornerRadius
        color: Util.alpha(root.foreground, 0.035)
        border.width: 1
        border.color: Util.alpha(root.foreground, 0.08)

        Column {
          id: diffColumn
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          anchors.margins: Style.space(6)
          spacing: 0

          Text {
            textFormat: Text.PlainText
            visible: !!row.file && !row.file.cut && (row.file.binary || row.file.diff.length === 0)
            width: parent.width
            padding: Style.space(6)
            text: row.file && row.file.encrypted ? strings.t("diff.encrypted")
              : row.file && row.file.binary ? strings.t("diff.binary")
              : (row.file && row.file.kind === "script" ? strings.t("diff.script") : strings.t("diff.none"))
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
          }

          Repeater {
            // Built only for the open file.
            model: row.isOpen && row.file ? row.file.diff : []
            Rectangle {
              id: diffLine
              required property var modelData
              // Hovering Keep mine strikes chezmoi's lines (−), Take
              // chezmoi's strikes this machine's (+): what the click drops.
              readonly property bool losing: !!row.file && root.previewPath === row.file.path
                && ((root.previewVerb === "readd" && modelData.t === "d") || (root.previewVerb === "apply" && modelData.t === "a"))
              opacity: losing ? 0.35 : 1
              Behavior on opacity { NumberAnimation { duration: Style.duration(120) } }
              width: diffColumn.width
              implicitHeight: lineText.implicitHeight + Style.space(modelData.t === "h" ? 6 : 1)
              radius: 2
              color: modelData.t === "a" ? Util.alpha(root.addColor, 0.14)
                : (modelData.t === "d" ? Util.alpha(root.delColor, 0.14) : "transparent")

              Text {
                id: sign
                x: Style.space(4)
                width: Style.space(14)
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: diffLine.modelData.t === "a" ? "+" : (diffLine.modelData.t === "d" ? "−" : "")
                color: diffLine.modelData.t === "a" ? root.addColor : root.delColor
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }
              Text {
                id: lineText
                anchors.left: sign.right
                anchors.right: parent.right
                anchors.rightMargin: Style.space(4)
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: diffLine.modelData.t === "h" ? String(diffLine.modelData.s).replace(/^(@@[^@]*@@).*$/, "$1") : String(diffLine.modelData.s)
                color: diffLine.modelData.t === "h" ? root.accent
                  : (diffLine.modelData.t === "a" ? Qt.lighter(root.addColor, 1.25)
                  : (diffLine.modelData.t === "d" ? Qt.lighter(root.delColor, 1.25)
                  : (diffLine.modelData.t === "m" ? root.dim : Qt.darker(root.foreground, 1.15))))
                opacity: diffLine.modelData.t === "h" ? 0.75 : 1
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.strikeout: diffLine.losing
                wrapMode: Text.WrapAnywhere
              }
            }
          }

          Text {
            textFormat: Text.PlainText
            visible: !!row.file && row.file.truncated && row.file.hiddenLines > 0
            width: parent.width
            padding: Style.space(6)
            text: strings.tn("diff.hidden", row.file ? row.file.hiddenLines : 0).arg(Commons.I18n.formatNumber(row.file ? row.file.hiddenLines : 0))
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            font.italic: true
          }

          // The whole diff was too large to read in full (memory budget).
          Text {
            textFormat: Text.PlainText
            visible: !!row.file && row.file.cut === true
            width: parent.width
            padding: Style.space(6)
            text: strings.t("diff.cut")
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            font.italic: true
            wrapMode: Text.WordWrap
          }
        }
      }

      // -------- explanation for special cases
      Text {
        textFormat: Text.PlainText
        visible: row.isOpen && text !== ""
        Layout.fillWidth: true
        text: !row.file ? ""
          : (row.file.kind === "script" ? strings.t("hint.script")
          : (row.file.kind === "missing" ? strings.t("hint.missing")
          : (row.file.kind === "removed" ? strings.t("hint.removed")
          : (row.file.template ? strings.t("hint.template") : ""))))
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        wrapMode: Text.WordWrap
      }

      // -------- per-file decisions
      Flow {
        visible: row.isOpen && Model.actionsFor(row.file).length > 0
        Layout.fillWidth: true
        Layout.bottomMargin: Style.space(4)
        spacing: Style.space(8)

        Repeater {
          model: row.isOpen ? Model.actionsFor(row.file) : []
          ActionButton {
            required property string modelData
            verb: modelData
            target: row.file ? row.file.path : ""
            idleIcon: modelData === "readd" ? "󰕒" : (modelData === "apply" ? (row.file.kind === "removed" ? "󰆴" : "󰇚")
              : (modelData === "merge" ? "" : (modelData === "forget" ? "󰛌" : "󰏫")))
            text: strings.t("file." + modelData + (modelData === "apply" && row.file.kind !== "modified" ? "." + row.file.kind : "")) + "  " + strings.t("key." + modelData)
            tip: strings.t("file." + modelData + "Tip")
            bordered: true
            selected: modelData === "readd" || (modelData === "apply" && !Model.canDo(row.file, "readd"))
            onActivated: root.fileAction(modelData, row.file)
          }
        }
      }
    }
  }
}
