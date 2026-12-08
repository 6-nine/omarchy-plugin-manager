import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Plugin Manager: a plug in the bar that opens a keyboard-driven panel for
// turning shell plugins on and off, and adding, updating and removing your
// own. Everything runs through the stock `omarchy plugin` commands, with
// arguments passed as argv (never through a shell). Adding and updating open
// a terminal, so you see the URL prompt and review the git diff first.
BarWidget {
  id: root
  moduleName: "io.github.6-nine.plugin-manager"

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  readonly property string selfId: "io.github.6-nine.plugin-manager"
  readonly property string catalogScript: decodeURIComponent(String(Qt.resolvedUrl("catalog.sh")).replace(/^file:\/\//, ""))
  readonly property string terminalLauncher: "omarchy-launch-floating-terminal-with-presentation"

  readonly property color foreground: Commons.Color.popups.text
  readonly property color dim: Commons.Util.alpha(foreground, 0.6)
  readonly property color faint: Commons.Util.alpha(foreground, 0.35)
  readonly property color accent: Commons.Color.accent
  readonly property color urgent: Commons.Color.urgent
  readonly property string fontFamily: Style.font.family
  readonly property int rowHeight: Style.space(50)
  readonly property int maxRows: 7

  property bool opened: false
  property bool loaded: false
  property var plugins: []
  property string tab: "yours"
  property string query: ""
  property int cursor: 0
  property string confirmId: ""
  property var busyIds: ({})
  property string errorText: ""
  property bool reloadQueued: false
  property var actionQueue: []

  // Bar location editor: the bar layout as section -> [widget ids], and the
  // plugin whose place on the bar is being edited ("" when the list shows).
  readonly property var barSections: ["left", "centerBegin", "center", "centerEnd", "right", "tray"]
  property var layout: ({})
  property string placeId: ""
  readonly property var placePlugin: findPlugin(placeId)
  readonly property var placeEntries: placePlugin && Array.isArray(layout[placePlugin.section]) ? layout[placePlugin.section] : []

  readonly property var yours: sortByName(plugins.filter(function(p) { return !p.firstParty }))
  readonly property var builtin: sortByName(plugins.filter(function(p) { return p.firstParty && p.canDisable }))
  readonly property var rows: filterRows(tab === "yours" ? yours : builtin, query)
  readonly property int enabledCount: plugins.filter(function(p) { return p.enabled && p.canDisable }).length
  readonly property bool anyGit: yours.some(function(p) { return p.git })

  onRowsChanged: cursor = Math.max(0, Math.min(cursor, rows.length - 1))
  onTabChanged: { cursor = 0; confirmId = "" }
  onQueryChanged: { cursor = 0; confirmId = "" }

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  // ---- panel lifecycle -----------------------------------------------------

  function open() {
    root.confirmId = ""
    root.errorText = ""
    root.opened = true
    root.reload()
  }

  function close() {
    root.opened = false
    root.confirmId = ""
    root.placeId = ""
    root.query = ""
  }

  function toggle() {
    if (root.opened) root.close()
    else root.open()
  }

  // ---- data ----------------------------------------------------------------

  function sortByName(list) {
    return list.slice().sort(function(a, b) {
      return String(a.name).toLowerCase().localeCompare(String(b.name).toLowerCase())
    })
  }

  function filterRows(list, q) {
    var needle = String(q || "").trim().toLowerCase()
    if (needle === "") return list
    return list.filter(function(p) {
      return String(p.name).toLowerCase().indexOf(needle) >= 0
        || String(p.id).toLowerCase().indexOf(needle) >= 0
        || String(p.description).toLowerCase().indexOf(needle) >= 0
    })
  }

  function validId(s) {
    s = String(s || "")
    return s.length > 0 && s.length <= 120 && /^[A-Za-z0-9][A-Za-z0-9._-]*$/.test(s) && s.indexOf("..") < 0
  }

  function reload() {
    if (loaderProc.running) { root.reloadQueued = true; return }
    loaderProc.running = true
  }

  function applyCatalog(raw) {
    var data
    try { data = JSON.parse(String(raw || "")) } catch (e) { return }
    // Older catalogs printed the bare plugin array; this one adds the layout.
    var list = Array.isArray(data) ? data : (data && Array.isArray(data.plugins) ? data.plugins : null)
    if (!list) return
    var lay = {}
    var src = data && !Array.isArray(data) && data.layout && typeof data.layout === "object" ? data.layout : {}
    root.barSections.forEach(function(sec) {
      lay[sec] = Array.isArray(src[sec]) ? src[sec].map(function(x) { return String(x) }) : []
    })
    root.layout = lay
    root.plugins = list.filter(function(p) { return p && validId(p.id) })
    if (root.placeId !== "" && !root.canPlace(root.findPlugin(root.placeId))) root.placeId = ""
    root.loaded = true
    // Default to Built-in when you have nothing of your own yet.
    if (root.tab === "yours" && root.yours.length === 0 && root.query === "") root.tab = "builtin"
  }

  function kindLabel(p) {
    var kinds = p.kinds || []
    if (kinds.length === 0) return ""
    var k = String(kinds[kinds.indexOf("bar-widget") >= 0 ? kinds.indexOf("bar-widget") : 0])
    var label = strings.t("kind." + k)
    return label === "kind." + k ? k : label
  }

  function tags(p) {
    var out = [kindLabel(p)]
    if (p.cloned) out.push(strings.t("tag.clone"))
    if (p.git) out.push(strings.t("tag.git"))
    if (p.linked) out.push(strings.t("tag.linked"))
    return out.filter(function(s) { return s !== "" }).join(" · ")
  }

  function isBusy(id) { return root.busyIds[id] === true }

  function setBusy(id, on) {
    var next = {}
    for (var k in root.busyIds) if (root.busyIds[k]) next[k] = true
    if (on) next[id] = true
    else delete next[id]
    root.busyIds = next
  }

  // ---- actions -------------------------------------------------------------

  function queueAction(id, command) {
    root.setBusy(id, true)
    root.actionQueue = root.actionQueue.concat([{ id: id, command: command }])
    root.runNextAction()
  }

  function runNextAction() {
    if (actionProc.running || root.actionQueue.length === 0) return
    var next = root.actionQueue[0]
    root.actionQueue = root.actionQueue.slice(1)
    actionProc.currentId = next.id
    actionProc.command = next.command
    actionProc.running = true
  }

  function canToggle(p) {
    return p && p.canDisable && p.id !== root.selfId && !root.isBusy(p.id)
  }

  function toggleRow(p) {
    if (!canToggle(p) || !validId(p.id)) return
    root.errorText = ""
    var turnOn = !p.enabled
    // Flip it at once; the reload after the command confirms or reverts it.
    root.plugins = root.plugins.map(function(q) {
      if (q.id !== p.id) return q
      var c = {}
      for (var k in q) c[k] = q[k]
      c.enabled = turnOn
      return c
    })
    queueAction(p.id, [turnOn ? "omarchy-plugin-enable" : "omarchy-plugin-disable", p.id])
  }

  function canRemove(p) {
    return p && !p.firstParty && validId(p.dir) && p.id !== root.selfId && !root.isBusy(p.id)
  }

  function askRemove(p) {
    if (canRemove(p)) root.confirmId = p.id
  }

  function confirmRemove(p) {
    if (!canRemove(p) || root.confirmId !== p.id) return
    root.confirmId = ""
    root.errorText = ""
    queueAction(p.id, ["omarchy-plugin-remove", p.dir, "--yes"])
  }

  // Add and update run in a terminal: add asks for the URL, and update shows
  // the incoming diff for you to accept before anything changes.
  function addPlugin() {
    Quickshell.execDetached([root.terminalLauncher, "omarchy-plugin-add"])
    root.close()
  }

  function updatePlugin(p) {
    if (p && !(p.git && validId(p.dir))) return
    Quickshell.execDetached(p ? [root.terminalLauncher, "omarchy-plugin-update", p.dir]
                              : [root.terminalLauncher, "omarchy-plugin-update"])
    root.close()
  }

  // ---- bar location --------------------------------------------------------

  function findPlugin(id) {
    if (!id) return null
    for (var i = 0; i < root.plugins.length; i++) if (root.plugins[i].id === id) return root.plugins[i]
    return null
  }

  function widgetName(id) {
    var p = findPlugin(id)
    return p ? String(p.name) : String(id)
  }

  function sectionLabel(sec) {
    return strings.t("section." + sec)
  }

  // Only a widget that is on the bar has a place to edit; turning a widget
  // on puts it where its manifest says, and it can be moved from there.
  function canPlace(p) {
    return !!p && p.enabled && (p.kinds || []).indexOf("bar-widget") >= 0
      && root.barSections.indexOf(String(p.section)) >= 0 && p.index >= 0
  }

  function openPlace(p) {
    if (!canPlace(p)) return
    root.confirmId = ""
    root.errorText = ""
    root.placeId = p.id
  }

  function closePlace() {
    root.placeId = ""
  }

  // Applies the move to the local copy at once, so the editor answers every
  // key without waiting on the shell; the reload after the command confirms.
  function applyLocalMove(id, toSection, toIndex) {
    var p = findPlugin(id)
    if (!p) return
    var lay = {}
    root.barSections.forEach(function(sec) { lay[sec] = (root.layout[sec] || []).slice() })
    lay[p.section].splice(p.index, 1)
    toIndex = Math.max(0, Math.min(toIndex, lay[toSection].length))
    lay[toSection].splice(toIndex, 0, id)
    root.layout = lay
    root.plugins = root.plugins.map(function(q) {
      var c = {}
      for (var k in q) c[k] = q[k]
      c.section = ""
      c.index = -1
      for (var s = 0; s < root.barSections.length; s++) {
        var at = lay[root.barSections[s]].indexOf(q.id)
        if (at >= 0) { c.section = root.barSections[s]; c.index = at; break }
      }
      return c
    })
  }

  function placeAt(toSection, toIndex) {
    var p = root.placePlugin
    if (!canPlace(p) || root.isBusy(p.id) || !validId(p.id)) return
    if (root.barSections.indexOf(toSection) < 0) return
    // The tray section is drawn inside the tray itself.
    if (p.id === "omarchy.tray" && toSection === "tray") return
    if (toSection === p.section && toIndex === p.index) return
    var fromSection = p.section
    root.errorText = ""
    root.applyLocalMove(p.id, toSection, toIndex)
    var moved = root.findPlugin(p.id)
    queueAction(p.id, ["omarchy-bar", "move", p.id,
                       "--section", toSection, "--index", String(moved.index),
                       "--from-section", fromSection])
  }

  // Earlier/later within the widget's section.
  function placeStep(d) {
    var p = root.placePlugin
    if (!p) return
    var next = p.index + d
    if (next < 0 || next >= root.placeEntries.length) return
    root.placeAt(p.section, next)
  }

  // Into another section, at its end.
  function placeSection(sec) {
    var p = root.placePlugin
    if (!p || sec === p.section) return
    root.placeAt(sec, (root.layout[sec] || []).length)
  }

  function placeSectionStep(d) {
    var p = root.placePlugin
    if (!p) return
    var i = root.barSections.indexOf(p.section) + d
    if (i >= 0 && i < root.barSections.length && p.id === "omarchy.tray" && root.barSections[i] === "tray") i += d
    if (i < 0 || i >= root.barSections.length) return
    root.placeSection(root.barSections[i])
  }

  // ---- keyboard ------------------------------------------------------------

  function moveCursor(dy) {
    if (root.rows.length === 0) return
    root.confirmId = ""
    root.cursor = Math.max(0, Math.min(root.rows.length - 1, root.cursor + dy))
  }

  function switchTab() {
    root.tab = root.tab === "yours" ? "builtin" : "yours"
  }

  function cursorRow() {
    return root.rows.length > 0 ? root.rows[root.cursor] : null
  }

  function activateCursor() {
    var p = cursorRow()
    if (!p) return
    if (root.confirmId === p.id) root.confirmRemove(p)
    else root.toggleRow(p)
  }

  function handleEscape() {
    if (root.placeId !== "") root.closePlace()
    else if (root.confirmId !== "") root.confirmId = ""
    else if (root.query !== "") root.query = ""
    else root.close()
  }

  // ---- processes -----------------------------------------------------------

  Process {
    id: loaderProc
    command: ["bash", root.catalogScript]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyCatalog(text)
    }
    onExited: {
      if (root.reloadQueued) {
        root.reloadQueued = false
        Qt.callLater(root.reload)
      }
    }
  }

  Process {
    id: actionProc
    property string currentId: ""
    property string stderrText: ""
    stderr: StdioCollector {
      waitForEnd: true
      onStreamFinished: actionProc.stderrText = String(text || "").trim()
    }
    onExited: function(code) {
      var id = actionProc.currentId
      if (code !== 0) {
        var detail = actionProc.stderrText.split("\n")[0].slice(0, 200)
        root.errorText = detail !== "" ? detail : strings.t("failed").arg(id)
      }
      root.setBusy(id, false)
      actionProc.currentId = ""
      actionProc.stderrText = ""
      root.reload()
      root.runNextAction()
    }
  }

  Connections {
    target: root.bar
    ignoreUnknownSignals: true
    function onActivePopoutChanged() {
      if (root.opened && root.bar && root.bar.activePopout !== root) root.close()
    }
  }

  // ---- bar icon ------------------------------------------------------------

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "\u{F06A5}"
    slotSize: Style.bar.statusSlot
    tooltipText: root.opened ? "" : strings.t("tooltip")
    onPressed: function(b) {
      if (b === Qt.LeftButton) root.toggle()
    }
  }

  // ---- panel ---------------------------------------------------------------

  component PlainText: Text {
    textFormat: Text.PlainText
    color: root.foreground
    font.family: root.fontFamily
    font.pixelSize: Style.font.body
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    centerOnBar: false
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(560))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight)

    content: PanelKeyCatcher {
      id: keys
      anchors.fill: parent
      implicitHeight: body.implicitHeight
      blocked: searchInput.activeFocus

      onMoveRequested: function(dx, dy) {
        if (root.placeId !== "") {
          if (dx !== 0) root.placeStep(dx)
          else if (dy !== 0) root.placeSectionStep(dy)
          return
        }
        if (dy !== 0) root.moveCursor(dy)
        else if (dx !== 0) root.tab = dx > 0 ? "builtin" : "yours"
      }
      onActivateRequested: {
        if (root.placeId !== "") root.closePlace()
        else root.activateCursor()
      }
      onDeleteRequested: {
        if (root.placeId !== "") return
        var p = root.cursorRow()
        if (!p) return
        if (root.confirmId === p.id) root.confirmRemove(p)
        else root.askRemove(p)
      }
      onCloseRequested: root.handleEscape()
      onTabRequested: function(direction) {
        if (root.placeId !== "") root.placeSectionStep(direction)
        else root.switchTab()
      }
      onTextKey: function(t, modifiers) {
        if (t === "@") {
          if (root.placeId !== "") root.closePlace()
          else root.openPlace(root.cursorRow())
          return
        }
        if (root.placeId !== "") return
        if (t === "+") { root.addPlugin(); return }
        if (t === "/") { searchInput.forceActiveFocus(); return }
        if (/^[A-Za-z0-9.\- ]$/.test(t)) {
          root.query = root.query + t
          searchInput.forceActiveFocus()
        }
      }

      Connections {
        target: root
        function onOpenedChanged() { if (root.opened) keys.forceActiveFocus() }
      }

      Column {
        id: body
        width: parent.width
        spacing: Style.space(12)

        PanelHero {
          width: parent.width
          title: strings.t("title")
          meta: strings.t("meta").arg(Commons.I18n.formatNumber(root.enabledCount)).arg(Commons.I18n.formatNumber(root.yours.length))
          foreground: root.foreground
          fontFamily: root.fontFamily

          iconComponent: Component {
            Text {
              textFormat: Text.PlainText
              text: "\u{F06A5}"
              color: root.accent
              font.family: root.fontFamily
              font.pixelSize: Style.font.display
            }
          }

          trailingControl: Component {
            Row {
              spacing: Style.space(6)
              PanelActionButton {
                visible: root.anyGit
                iconText: "\u{F06B0}"
                tooltipText: strings.t("updateAll")
                foreground: root.foreground
                fontFamily: root.fontFamily
                bordered: true
                onClicked: root.updatePlugin(null)
              }
              PanelActionButton {
                iconText: "\u{F0415}"
                tooltipText: strings.t("add")
                foreground: root.foreground
                fontFamily: root.fontFamily
                bordered: true
                onClicked: root.addPlugin()
              }
            }
          }
        }

        // Tabs and search
        Item {
          visible: root.placeId === ""
          width: parent.width
          height: Math.max(tabs.implicitHeight, searchBox.height)

          ButtonGroup {
            id: tabs
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            foreground: root.foreground
            fontFamily: root.fontFamily
            focusable: false
            value: root.tab
            options: [
              { value: "yours", label: strings.t("tab.yours") + "  " + Commons.I18n.formatNumber(root.yours.length) },
              { value: "builtin", label: strings.t("tab.builtin") + "  " + Commons.I18n.formatNumber(root.builtin.length) }
            ]
            onChanged: function(v) { root.tab = v }
          }

          Rectangle {
            id: searchBox
            anchors.right: parent.right
            anchors.left: tabs.right
            anchors.leftMargin: Style.space(10)
            anchors.verticalCenter: parent.verticalCenter
            height: Style.spacing.controlHeight
            radius: Style.cornerRadius
            color: Commons.Util.alpha(root.foreground, searchInput.activeFocus ? 0.10 : 0.05)
            border.width: Math.max(1, Style.space(1))
            border.color: searchInput.activeFocus ? root.accent : Commons.Util.alpha(root.foreground, 0.12)
            Behavior on color { ColorAnimation { duration: Style.duration(120) } }

            Text {
              id: searchGlyph
              textFormat: Text.PlainText
              anchors.left: parent.left
              anchors.leftMargin: Style.space(8)
              anchors.verticalCenter: parent.verticalCenter
              text: "\u{F0349}"
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.icon
            }

            TextInput {
              id: searchInput
              anchors.left: searchGlyph.right
              anchors.leftMargin: Style.space(6)
              anchors.right: parent.right
              anchors.rightMargin: Style.space(8)
              anchors.verticalCenter: parent.verticalCenter
              clip: true
              text: root.query
              color: root.foreground
              selectionColor: root.accent
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              maximumLength: 64
              onTextEdited: root.query = text

              Keys.onPressed: function(event) {
                if (event.key === Qt.Key_Escape) {
                  if (root.query !== "") root.query = ""
                  else keys.forceActiveFocus()
                  event.accepted = true
                } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Up
                           || event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                           || event.key === Qt.Key_Tab) {
                  keys.forceActiveFocus()
                  if (event.key === Qt.Key_Up) root.moveCursor(-1)
                  if (event.key === Qt.Key_Tab) root.switchTab()
                  event.accepted = true
                }
              }

              Text {
                textFormat: Text.PlainText
                anchors.fill: parent
                verticalAlignment: Text.AlignVCenter
                visible: searchInput.text === ""
                text: strings.t("search")
                color: root.faint
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                elide: Text.ElideRight
              }
            }
          }
        }

        // Error banner
        Rectangle {
          width: parent.width
          visible: root.errorText !== ""
          height: visible ? errorLabel.implicitHeight + Style.space(12) : 0
          radius: Style.cornerRadius
          color: Commons.Util.alpha(root.urgent, 0.15)

          Text {
            id: errorLabel
            textFormat: Text.PlainText
            anchors.fill: parent
            anchors.margins: Style.space(6)
            verticalAlignment: Text.AlignVCenter
            text: root.errorText
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            wrapMode: Text.Wrap
            maximumLineCount: 3
            elide: Text.ElideRight
          }
        }

        // List or empty state
        Item {
          visible: root.placeId === ""
          width: parent.width
          height: root.rows.length > 0
            ? Math.min(root.rows.length, root.maxRows) * root.rowHeight
            : root.rowHeight * 1.6

          Column {
            anchors.centerIn: parent
            spacing: Style.space(4)
            visible: root.rows.length === 0

            Text {
              textFormat: Text.PlainText
              anchors.horizontalCenter: parent.horizontalCenter
              text: !root.loaded ? strings.t("loading")
                : root.query !== "" ? strings.t("noMatch").arg(root.query)
                : root.tab === "yours" ? strings.t("emptyYours") : ""
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
            }
            Text {
              textFormat: Text.PlainText
              anchors.horizontalCenter: parent.horizontalCenter
              visible: root.loaded && root.query === "" && root.tab === "yours"
              text: strings.t("emptyYoursHint")
              color: root.faint
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }
          }

          ListView {
            id: list
            anchors.fill: parent
            visible: root.rows.length > 0
            clip: true
            model: root.rows
            currentIndex: root.cursor
            boundsBehavior: Flickable.StopAtBounds
            highlightFollowsCurrentItem: false
            interactive: contentHeight > height
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
            onCurrentIndexChanged: positionViewAtIndex(currentIndex, ListView.Contain)

            delegate: Item {
              id: row
              required property var modelData
              required property int index
              readonly property var p: modelData
              readonly property bool current: index === root.cursor
              readonly property bool confirming: root.confirmId === p.id
              readonly property bool busy: root.isBusy(p.id)
              readonly property bool isSelf: p.id === root.selfId

              width: list.width
              height: root.rowHeight

              Rectangle {
                anchors.fill: parent
                anchors.topMargin: Style.space(1)
                anchors.bottomMargin: Style.space(1)
                radius: Style.cornerRadius
                color: row.confirming ? Commons.Util.alpha(root.urgent, 0.12)
                  : row.current ? Commons.Util.alpha(root.foreground, 0.08)
                  : "transparent"
                Behavior on color { ColorAnimation { duration: Style.duration(120) } }
              }

              MouseArea {
                id: rowMouse
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton
                onEntered: if (root.cursor !== row.index) { root.cursor = row.index; if (!row.confirming) root.confirmId = "" }
                onClicked: root.cursor = row.index
              }

              Text {
                id: glyph
                textFormat: Text.PlainText
                anchors.left: parent.left
                anchors.leftMargin: Style.space(10)
                anchors.verticalCenter: parent.verticalCenter
                width: Style.space(20)
                horizontalAlignment: Text.AlignHCenter
                text: row.p.enabled ? "\u{F0431}" : "\u{F0A66}"
                color: row.p.enabled ? root.accent : root.faint
                font.family: root.fontFamily
                font.pixelSize: Style.font.iconLarge
                Behavior on color { ColorAnimation { duration: Style.duration(150) } }
              }

              Column {
                anchors.left: glyph.right
                anchors.leftMargin: Style.space(10)
                anchors.right: trailing.left
                anchors.rightMargin: Style.space(10)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(2)

                Row {
                  width: parent.width
                  spacing: Style.space(8)

                  Text {
                    id: nameText
                    textFormat: Text.PlainText
                    width: Math.min(implicitWidth, parent.width - tagText.implicitWidth - parent.spacing)
                    text: row.p.name
                    color: row.p.enabled ? root.foreground : root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.body
                    font.bold: true
                    elide: Text.ElideRight
                  }
                  Text {
                    id: tagText
                    textFormat: Text.PlainText
                    anchors.baseline: nameText.baseline
                    text: row.isSelf ? strings.t("thisPanel") : root.tags(row.p)
                    color: root.faint
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                  }
                }

                Text {
                  textFormat: Text.PlainText
                  width: parent.width
                  visible: text !== ""
                  text: row.p.description
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  elide: Text.ElideRight
                  maximumLineCount: 1
                }
              }

              Row {
                id: trailing
                anchors.right: parent.right
                anchors.rightMargin: Style.space(8)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(6)

                // Inline remove confirmation
                Text {
                  textFormat: Text.PlainText
                  visible: row.confirming
                  anchors.verticalCenter: parent.verticalCenter
                  text: strings.t("removeConfirm")
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  font.bold: true
                }
                Button {
                  visible: row.confirming
                  anchors.verticalCenter: parent.verticalCenter
                  text: strings.t("cancel")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  fontSize: Style.font.bodySmall
                  bordered: true
                  onClicked: root.confirmId = ""
                }
                Button {
                  visible: row.confirming
                  anchors.verticalCenter: parent.verticalCenter
                  text: strings.t("remove")
                  active: true
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  fontSize: Style.font.bodySmall
                  bordered: true
                  onClicked: root.confirmRemove(row.p)
                }

                // Row actions, shown for the row under the cursor
                PanelActionButton {
                  visible: !row.confirming && root.canPlace(row.p)
                  opacity: row.current ? 1 : 0
                  enabled: row.current && !row.busy
                  anchors.verticalCenter: parent.verticalCenter
                  iconText: "\u{F01BE}"
                  tooltipText: strings.t("place.open")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  onClicked: root.openPlace(row.p)
                  Behavior on opacity { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
                }
                PanelActionButton {
                  visible: !row.confirming && row.p.git && root.canRemove(row.p)
                  opacity: row.current ? 1 : 0
                  enabled: row.current
                  anchors.verticalCenter: parent.verticalCenter
                  iconText: "\u{F06B0}"
                  tooltipText: strings.t("update")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  onClicked: root.updatePlugin(row.p)
                  Behavior on opacity { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
                }
                PanelActionButton {
                  visible: !row.confirming && root.canRemove(row.p)
                  opacity: row.current ? 1 : 0
                  enabled: row.current
                  anchors.verticalCenter: parent.verticalCenter
                  iconText: "\u{F01B4}"
                  tooltipText: strings.t("remove")
                  foreground: root.foreground
                  hoverColor: root.urgent
                  fontFamily: root.fontFamily
                  onClicked: root.askRemove(row.p)
                  Behavior on opacity { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
                }

                ToggleSwitch {
                  visible: !row.confirming
                  anchors.verticalCenter: parent.verticalCenter
                  checked: row.p.enabled
                  busy: row.busy
                  interactive: root.canToggle(row.p)
                  opacity: row.isSelf ? 0.4 : 1
                  cursorRing: false
                  foreground: root.foreground
                  onToggled: root.toggleRow(row.p)
                }
              }
            }
          }
        }

        // Bar location editor
        Column {
          id: placeView
          visible: root.placeId !== "" && root.placePlugin !== null
          width: parent.width
          spacing: Style.space(10)

          Item {
            width: parent.width
            height: Math.max(backButton.implicitHeight, placeTitle.implicitHeight)

            PanelActionButton {
              id: backButton
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              iconText: Commons.I18n.rightToLeft ? "\u{F0142}" : "\u{F0141}"
              tooltipText: strings.t("place.back")
              foreground: root.foreground
              fontFamily: root.fontFamily
              onClicked: root.closePlace()
            }
            Column {
              id: placeTitle
              anchors.left: backButton.right
              anchors.leftMargin: Style.space(8)
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(2)
              PlainText {
                width: parent.width
                text: root.placePlugin ? root.placePlugin.name : ""
                font.bold: true
                elide: Text.ElideRight
              }
              PlainText {
                width: parent.width
                text: root.placePlugin
                  ? strings.t("place.where").arg(root.sectionLabel(root.placePlugin.section))
                      .arg(Commons.I18n.formatNumber(root.placePlugin.index + 1))
                      .arg(Commons.I18n.formatNumber(root.placeEntries.length))
                  : ""
                color: root.dim
                font.pixelSize: Style.font.bodySmall
                elide: Text.ElideRight
              }
            }
          }

          PlainText {
            text: strings.t("place.section")
            color: root.faint
            font.pixelSize: Style.font.caption
          }

          Flow {
            width: parent.width
            spacing: Style.space(6)
            Repeater {
              model: root.barSections
              delegate: Button {
                required property var modelData
                visible: !(root.placeId === "omarchy.tray" && modelData === "tray")
                text: root.sectionLabel(modelData)
                selected: root.placePlugin !== null && root.placePlugin.section === modelData
                foreground: root.foreground
                fontFamily: root.fontFamily
                fontSize: Style.font.bodySmall
                bordered: true
                onClicked: root.placeSection(modelData)
              }
            }
          }

          PlainText {
            text: strings.t("place.order")
            color: root.faint
            font.pixelSize: Style.font.caption
          }

          // The section as the bar draws it, with this widget marked.
          Flow {
            width: parent.width
            spacing: Style.space(4)
            Repeater {
              model: root.placeEntries
              delegate: Rectangle {
                required property var modelData
                required property int index
                readonly property bool mine: root.placePlugin !== null && index === root.placePlugin.index
                width: chipText.implicitWidth + Style.space(14)
                height: chipText.implicitHeight + Style.space(8)
                radius: Style.cornerRadius
                color: mine ? Commons.Util.alpha(root.accent, 0.22) : Commons.Util.alpha(root.foreground, 0.06)
                border.width: mine ? Math.max(1, Style.space(1)) : 0
                border.color: root.accent
                Behavior on color { ColorAnimation { duration: Style.duration(120) } }
                PlainText {
                  id: chipText
                  anchors.centerIn: parent
                  text: root.widgetName(modelData)
                  color: mine ? root.foreground : root.dim
                  font.pixelSize: Style.font.bodySmall
                  font.bold: mine
                }
              }
            }
          }

          Row {
            spacing: Style.space(6)
            Button {
              text: strings.t("place.earlier")
              iconText: Commons.I18n.rightToLeft ? "\u{F0142}" : "\u{F0141}"
              enabled: root.placePlugin !== null && root.placePlugin.index > 0
              opacity: enabled ? 1 : 0.35
              Behavior on opacity { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
              foreground: root.foreground
              fontFamily: root.fontFamily
              fontSize: Style.font.bodySmall
              bordered: true
              onClicked: root.placeStep(-1)
            }
            Button {
              text: strings.t("place.later")
              iconText: Commons.I18n.rightToLeft ? "\u{F0141}" : "\u{F0142}"
              enabled: root.placePlugin !== null && root.placePlugin.index < root.placeEntries.length - 1
              opacity: enabled ? 1 : 0.35
              Behavior on opacity { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
              foreground: root.foreground
              fontFamily: root.fontFamily
              fontSize: Style.font.bodySmall
              bordered: true
              onClicked: root.placeStep(1)
            }
          }
        }

        PanelSeparator { foreground: root.foreground }

        Text {
          textFormat: Text.PlainText
          width: parent.width
          horizontalAlignment: Text.AlignHCenter
          text: root.placeId !== "" ? strings.t("place.hint") : strings.t("hint")
          color: root.faint
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          elide: Text.ElideRight
        }
      }
    }
  }
}
