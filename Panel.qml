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

  readonly property var files: cz.files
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

  function resultText() {
    var r = cz.lastResult
    if (cz.busy) {
      var what = cz.runningTarget !== "" ? Model.splitPath(cz.runningTarget).name : ""
      return strings.t("status.running").arg(verbLabel(cz.runningAction)).arg(what).trim()
    }
    if (!r) return ""
    var name = r.target ? Model.splitPath(r.target).name : ""
    var done = strings.t("done." + r.verb)
    if (done.indexOf("%1") !== -1) done = done.arg(name)
    if (r.ok) return ("✓ " + done + (r.message !== "" ? " — " + r.message : "")).trim()
    return "✗ " + strings.t("status.failed").arg(verbLabel(r.verb)) + (r.message !== "" ? " — " + r.message : "")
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
    if (!f || cz.busy || !Model.canDo(f, verb)) return
    if (verb === "merge") { cz.merge(f.path); return }
    if (verb === "edit") { cz.editSource(f.path); return }
    if (verb === "forget") { askConfirm("forget", f.path); return }
    cz.run(verb, f.path)
  }

  function askConfirm(verb, target) {
    if (cz.busy || !confirmDialog) return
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

  function confirmMessage() {
    if (pendingConfirm === "apply-all") return strings.tn("confirm.applyAll", cz.applyCount).arg(Commons.I18n.formatNumber(cz.applyCount))
    if (pendingConfirm === "readd-all") return strings.tn("confirm.readdAll", cz.keepCount).arg(Commons.I18n.formatNumber(cz.keepCount))
    if (pendingConfirm === "forget") return strings.t("confirm.forget")
    return ""
  }

  function commitPush() {
    if (cz.busy) return
    // The fingerprint of the change list on screen and the token of the
    // push destination on screen: the helper commits only that exact set
    // and pushes only there.
    cz.run("commit-push", cz.git ? String(cz.git.fingerprint || "") : "", commitMessage.trim(),
           String(cz.push.token || ""))
  }

  Connections {
    target: cz
    function onActionFinished(verb, target, ok, message) {
      if (verb === "commit-push" && ok) root.commitMessage = ""
    }
  }

  // ---------------------------------------------------------------- lifecycle

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onOpenedChanged: if (opened) {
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
    text: "󰋜"
    labelText: root.showCount && cz.count > 0 && !root.vertical ? Commons.I18n.formatNumber(cz.count) : ""
    slotSize: Style.bar.iconSlot * (labelText !== "" ? 1.8 : 1)
    opacity: cz.count > 0 || cz.gitDirty > 0 || cz.ahead > 0 ? 1.0 : 0.55
    tooltipText: ""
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

      anchors.fill: parent
      implicitHeight: topBlock.implicitHeight + Style.space(12) + column.implicitHeight + Style.space(10) + footer.implicitHeight
      blocked: commitInput.activeFocus || confirm.opened

      onMoveRequested: function(dx, dy) { if (dy !== 0) root.moveCursor(dy) }
      onActivateRequested: {
        if (!root.cursorActive) { root.cursorActive = true; if (root.cursorIndex < 0) root.setCursor(0); return }
        if (root.selectedFile) root.toggleOpen(root.selectedFile.path)
      }
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(t) {
        if (t === "a") root.fileAction("apply")
        else if (t === "s") root.fileAction("readd")
        else if (t === "m") root.fileAction("merge")
        else if (t === "e") root.fileAction("edit")
        else if (t === "f") root.fileAction("forget")
        else if (t === "A") root.askConfirm("apply-all")
        else if (t === "S") root.askConfirm("readd-all")
        else if (t === "r" || t === "R") cz.refresh()
        else if (t === "p") { if (!cz.busy) cz.run("pull") }
        else if (t === "c") commitInput.forceActiveFocus()
        else if (t === "L") cz.openLazygit()
        else if (t === "b") cz.openBackups()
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
            meta: root.heroMeta()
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

          // Running action / last result / error.
          Text {
            textFormat: Text.PlainText
            readonly property string body: root.resultText() !== "" ? root.resultText() : cz.lastError
            visible: body !== ""
            width: parent.width
            text: body
            color: cz.busy ? root.dim : ((cz.lastResult && !cz.lastResult.ok) || (!cz.lastResult && cz.lastError !== "") ? root.urgent : root.addColor)
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            wrapMode: Text.WordWrap
          }

          // Bulk actions, for when you're sure.
          RowLayout {
            visible: cz.count > 0
            width: parent.width
            spacing: Style.space(8)

            Button {
              Layout.fillWidth: true
              iconText: "󰕒"
              text: strings.t("bulk.readdAll")
              tooltipText: strings.t("bulk.readdAllTip")
              bordered: true
              foreground: root.foreground
              fontFamily: root.fontFamily
              enabled: !cz.busy
              onClicked: root.askConfirm("readd-all")
            }

            Button {
              Layout.fillWidth: true
              iconText: "󰇚"
              text: strings.t("bulk.applyAll")
              tooltipText: strings.t("bulk.applyAllTip")
              bordered: true
              foreground: root.foreground
              fontFamily: root.fontFamily
              enabled: !cz.busy
              onClicked: root.askConfirm("apply-all")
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
              Text {
                textFormat: Text.PlainText
                visible: cz.installed
                anchors.horizontalCenter: parent.horizontalCenter
                text: strings.t("empty.detail")
                color: root.dim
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

              Column {
                id: fileColumn
                width: parent.width
                spacing: Style.space(6)

                Repeater {
                  model: root.files
                  FileRow {
                    required property var modelData
                    required property int index
                    width: fileColumn.width
                    file: modelData
                    rowIndex: index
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

              TextField {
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

                Button {
                  Layout.fillWidth: true
                  iconText: "󰓂"
                  text: strings.t("action.pull")
                  bordered: true
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  enabled: !cz.busy && !!cz.git && String(cz.git.upstream || "") !== ""
                  onClicked: cz.run("pull")
                }
                Button {
                  Layout.fillWidth: true
                  iconText: "󰜘"
                  text: strings.t("action.commit-push")
                  bordered: true
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  enabled: !cz.busy && (cz.gitDirty > 0 || (cz.canPush && cz.pushAhead > 0))
                  onClicked: root.commitPush()
                }
              }
            }
          }
        }

        Item { Layout.fillWidth: true; implicitHeight: Style.space(10) }

        // ------------------------------------------------ key hints
        Text {
          id: footer
          Layout.fillWidth: true
          textFormat: Text.PlainText
          text: strings.t("footer.keys")
          color: root.dim
          opacity: 0.8
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
          horizontalAlignment: Text.AlignHCenter
        }
      }
    }
  }

  // ================================================================ rows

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
    readonly property bool isOpen: file && root.openPath === file.path
    readonly property bool isBusy: file && cz.busy && cz.runningTarget === file.path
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
            text: row.isBusy ? "󰔟" : Model.statusGlyph(row.file ? row.file.kind : "")
            color: row.kindColor
            font.family: root.fontFamily
            font.pixelSize: Style.font.icon
            Layout.alignment: Qt.AlignVCenter
            RotationAnimation on rotation { running: row.isBusy; from: 0; to: 360; duration: 1200; loops: Animation.Infinite }
          }

          Text {
            textFormat: Text.PlainText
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
            Layout.leftMargin: -Style.space(8)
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
          Button {
            required property string modelData
            iconText: modelData === "readd" ? "󰕒" : (modelData === "apply" ? (row.file.kind === "removed" ? "󰆴" : "󰇚")
              : (modelData === "merge" ? "" : (modelData === "forget" ? "󰛌" : "󰏫")))
            text: strings.t("file." + modelData + (modelData === "apply" && row.file.kind !== "modified" ? "." + row.file.kind : "")) + "  " + strings.t("key." + modelData)
            tooltipText: strings.t("file." + modelData + "Tip")
            bordered: true
            selected: modelData === "readd" || (modelData === "apply" && !Model.canDo(row.file, "readd"))
            foreground: root.foreground
            fontFamily: root.fontFamily
            enabled: !cz.busy
            onClicked: root.fileAction(modelData, row.file)
          }
        }
      }
    }
  }
}
