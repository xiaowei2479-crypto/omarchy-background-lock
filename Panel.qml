import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui
import "Model.js" as Model

// Popup panel for the Background Lock plugin (self-contained).
// Reads/writes the plugin config directly, lists themes/wallpapers by scanning
// the theme directories, and applies manual day/night switches via omarchy —
// no external helper scripts.

Panel {
  id: root
  moduleName: "xiaowei2479.background-lock"
  ipcTarget: "xiaowei2479.background-lock"

  property var anchorItem: null
  property var hostWidget: null
  property bool openedFromHotkey: false
  property var scheduleSource: null

  readonly property var schedule: scheduleSource ? scheduleSource.schedule : ({})

  // Fresh install / seeded state: same theme for both periods, no wallpapers
  // — show the onboarding hint until the user picks distinct settings.
  readonly property bool isFreshSetup: config.day_theme === config.night_theme && !config.day_wallpaper && !config.night_wallpaper
  property string dayWallpaperPath: ""
  property string nightWallpaperPath: ""
  readonly property string home: Quickshell.env("HOME") || ""
  // Writable: the shell injects the authoritative OMARCHY_PATH here.
  property string omarchyPath: Quickshell.env("OMARCHY_PATH") || "/usr/share/omarchy"
  readonly property string configPath: home + "/.local/state/omarchy/settings/background-lock.json"

  readonly property var barIdentity: hostWidget || root

  // Config + catalog data
  property var config: Model.parseConfig("", home)
  property var themeCatalog: []      // [{slug, name}]
  property var dayWallpaperCatalog: []
  property var nightWallpaperCatalog: []

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  // Strip markup metacharacters from strings handed to Omarchy-owned
  // components (PanelHero, Dropdown, ...): their internal Text format is
  // outside this plugin's control, and theme/wallpaper names come from the
  // filesystem and the config file.
  function plain(s) {
    return String(s == null ? "" : s).replace(/[<>&]/g, "")
  }

  function open() {
    openedFromHotkey = false
    root.controller.show()
    Qt.callLater(refreshAll)
  }

  function openFromHotkey() {
    openedFromHotkey = true
    root.controller.show()
    Qt.callLater(refreshAll)
  }

  function close() {
    root.controller.hide()
  }

  function toggle() {
    if (root.opened) root.close()
    else root.openFromHotkey()
  }

  function switchPanel(direction) {
    if (root.bar && typeof root.bar.switchPanelFrom === "function")
      return root.bar.switchPanelFrom(root.barIdentity, direction)
    return false
  }

  // ---- config (watch so external edits and our own saves both refresh) ----

  FileView {
    id: configFile
    path: root.configPath
    watchChanges: true
    printErrors: false
    onLoaded: root.onConfigLoaded(configFile.text())
    onLoadFailed: root.onConfigLoaded("")
    onFileChanged: reload()
  }

  function onConfigLoaded(text) {
    var prevDaySlug = Model.nameToSlug(root.config.day_theme)
    var prevNightSlug = Model.nameToSlug(root.config.night_theme)
    root.config = Model.parseConfig(text, root.home)
    if (Model.nameToSlug(root.config.day_theme) !== prevDaySlug) loadDayWallpapers()
    if (Model.nameToSlug(root.config.night_theme) !== prevNightSlug) loadNightWallpapers()
  }

  // ---- data loading -------------------------------------------------------

  function refreshAll() {
    configFile.reload()
    loadThemes()
    loadDayWallpapers()
    loadNightWallpapers()
  }

  function loadThemes() {
    var dirs = root.home + "/.config/omarchy/themes " + root.omarchyPath + "/themes"
    themeProc.command = ["sh", "-c", 'find ' + dirs + ' -mindepth 1 -maxdepth 1 \\( -type d -o -type l \\) -printf "%f\\n" 2>/dev/null | sort -u']
    if (!themeProc.running) themeProc.running = true
  }

  function loadDayWallpapers() {
    dayWallProc.command = ["sh", "-c", wallpaperFindCmd(Model.nameToSlug(root.config.day_theme))]
    if (!dayWallProc.running) dayWallProc.running = true
  }

  function loadNightWallpapers() {
    nightWallProc.command = ["sh", "-c", wallpaperFindCmd(Model.nameToSlug(root.config.night_theme))]
    if (!nightWallProc.running) nightWallProc.running = true
  }

  function wallpaperFindCmd(slug) {
    var dirs = root.home + "/.config/omarchy/backgrounds/" + slug + " " + root.omarchyPath + "/themes/" + slug + "/backgrounds"
    return 'find ' + dirs + ' -maxdepth 1 -type f \\( -iname "*.jpg" -o -iname "*.jpeg" -o -iname "*.png" -o -iname "*.webp" -o -iname "*.gif" \\) 2>/dev/null | sort -u'
  }

  function onThemesLoaded(text) {
    root.themeCatalog = Model.parseThemeList(text)
  }

  function onDayWallpapersLoaded(text) {
    root.dayWallpaperCatalog = Model.parsePathList(text)
  }
  function onNightWallpapersLoaded(text) {
    root.nightWallpaperCatalog = Model.parsePathList(text)
  }

  // Wallpaper option list for a dropdown: empty string means "theme default"
  function wallpaperOptions(catalog) {
    var opts = [{ value: "", label: strings.t("wallpaper.themeDefault") }]
    for (var i = 0; i < (catalog || []).length; i++) {
      var p = catalog[i]
      opts.push({ value: p, label: plain(Model.wallpaperLabel(p)) })
    }
    return opts
  }

  // ---- config actions -----------------------------------------------------

  function updateConfig(mutator) {
    var c = {
      day_theme: root.config.day_theme,
      night_theme: root.config.night_theme,
      day_wallpaper: root.config.day_wallpaper,
      night_wallpaper: root.config.night_wallpaper,
      location: root.config.location
    }
    mutator(c)
    configWriter.content = Model.buildConfig(c)
    if (!configWriter.running) configWriter.running = true
    // FileView watchChanges reloads the config (and the service re-applies).
  }

  function saveDayTheme(name) {
    updateConfig(function(c) { c.day_theme = name })
  }
  function saveNightTheme(name) {
    updateConfig(function(c) { c.night_theme = name })
  }
  function saveDayWallpaper(path) {
    updateConfig(function(c) { c.day_wallpaper = path })
  }
  function saveNightWallpaper(path) {
    updateConfig(function(c) { c.night_wallpaper = path })
  }

  // ---- location ------------------------------------------------------------
  // The panel edits the shared weather-widget location through the canonical
  // omarchy-weather-location CLI (name only; the weather panel's picker owns
  // coordinates). The service watches weather.json and refetches sun times;
  // the state file then carries the effective label + source for display.
  // (Advanced: a "location" key in the plugin config overrides everything.)
  function saveLocation(place) {
    place = String(place || "").trim()
    locationWriter.command = place === ""
      ? ["omarchy-weather-location", "--clear"]
      : ["omarchy-weather-location", "--set", place]
    if (!locationWriter.running) locationWriter.running = true
  }

  function locationText() {
    var label = root.schedule.location_label || strings.t("location.auto")
    var src = root.schedule.location_source
    var key = src === "custom" ? "location.source.custom"
      : src === "weather" ? "location.source.weather"
      : src === "ip" ? "location.source.ip" : ""
    return key === "" ? label : label + " · " + strings.t(key)
  }

  // ---- manual switch --------------------------------------------------------
  // Hands a request to the service (via a small file), which applies it as a
  // temporary override — theme, wallpaper, and background lock all move
  // together — and resumes the schedule at the next sunrise/sunset boundary.
  readonly property string manualRequestPath: home + "/.local/state/omarchy/background-lock-manual.json"

  function manualDay() { applyManual("day") }
  function manualNight() { applyManual("night") }

  function applyManual(period) {
    manualReqWriter.content = '{"period":"' + period + '","ts":' + Math.floor(Date.now() / 1000) + '}'
    if (!manualReqWriter.running) manualReqWriter.running = true
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(320))
    // 高度自适应内容（fittedContentHeight = 内容高 + 边距，超屏才滚动）
    contentHeight: panel.fittedContentHeight(column.implicitHeight)

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      ScrollView {
        id: scrollArea
        anchors.fill: parent
        clip: true
        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
        ScrollBar.vertical.policy: column.implicitHeight > height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
        Binding {
          target: scrollArea.contentItem
          property: "interactive"
          value: column.implicitHeight > scrollArea.height
        }


        Column {
          id: column
          width: scrollArea.availableWidth

          leftPadding: 0
          rightPadding: 0
          topPadding: Style.space(12)
          bottomPadding: Style.space(12)
          spacing: Style.space(10)

          // ---- Hero: icon + title + status ----
          PanelHero {
            title: "Background Lock"
            meta: (root.schedule.period === "night" ? strings.t("hero.night") : strings.t("hero.day")) + " · " + plain(root.schedule.current_theme || "")
            detail: root.nextSwitchText()
            foreground: root.bar ? root.bar.foreground : Color.foreground
          }

          Text {
            visible: root.isFreshSetup
            width: parent.width
            wrapMode: Text.WordWrap
            textFormat: Text.PlainText
            text: strings.t("onboarding.hint")
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            color: root.bar ? Qt.darker(root.bar.foreground, 1.4) : Color.muted
          }

          PanelSeparator { foreground: root.bar ? root.bar.foreground : Color.foreground }

          // ---- Day config ----
          PanelSectionHeader {
            text: strings.t("section.day")
            foreground: root.bar ? root.bar.foreground : Color.foreground
            fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
          }

          Dropdown {
            width: parent.width
            label: strings.t("day.theme")
            fontFamily: Style.font.family
            options: root.themeCatalog.map(function(t) { return { value: t.slug, label: plain(t.name) } })
            value: root.config.day_theme ? slugOf(root.config.day_theme) : ""
            onChanged: function(v) {
              var name = nameOf(v)
              if (name) root.saveDayTheme(name)
            }
          }

          Dropdown {
            width: parent.width
            label: strings.t("day.wallpaper")
            fontFamily: Style.font.family
            options: root.wallpaperOptions(root.dayWallpaperCatalog)
            value: root.config.day_wallpaper || ""
            onChanged: function(v) { root.saveDayWallpaper(v) }
          }

          WallpaperPreview {
            source: root.config.day_wallpaper || root.dayWallpaperPath
            label: strings.t("day.wallpaper")
            placeholder: strings.t("preview.none")
            fg: root.bar ? root.bar.foreground : Color.foreground
            width: parent.width
          }

          PanelSeparator { foreground: root.bar ? root.bar.foreground : Color.foreground }

          // ---- Night config ----
          PanelSectionHeader {
            text: strings.t("section.night")
            foreground: root.bar ? root.bar.foreground : Color.foreground
            fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
          }

          Dropdown {
            width: parent.width
            label: strings.t("night.theme")
            fontFamily: Style.font.family
            options: root.themeCatalog.map(function(t) { return { value: t.slug, label: plain(t.name) } })
            value: root.config.night_theme ? slugOf(root.config.night_theme) : ""
            onChanged: function(v) {
              var name = nameOf(v)
              if (name) root.saveNightTheme(name)
            }
          }

          Dropdown {
            width: parent.width
            label: strings.t("night.wallpaper")
            fontFamily: Style.font.family
            options: root.wallpaperOptions(root.nightWallpaperCatalog)
            value: root.config.night_wallpaper || ""
            onChanged: function(v) { root.saveNightWallpaper(v) }
          }

          WallpaperPreview {
            source: root.config.night_wallpaper || root.nightWallpaperPath
            label: strings.t("night.wallpaper")
            placeholder: strings.t("preview.none")
            fg: root.bar ? root.bar.foreground : Color.foreground
            width: parent.width
          }

          PanelSeparator { foreground: root.bar ? root.bar.foreground : Color.foreground }

          // ---- Manual switch ----
          PanelSectionHeader {
            text: strings.t("section.manual")
            foreground: root.bar ? root.bar.foreground : Color.foreground
            fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
          }

          Row {
            spacing: Style.space(8)
            width: parent.width
            Button {
              text: strings.t("button.day")
              width: (parent.width - Style.space(8)) / 2
              onClicked: root.manualDay()
            }
            Button {
              text: strings.t("button.night")
              width: (parent.width - Style.space(8)) / 2
              onClicked: root.manualNight()
            }
          }

          Text {
            textFormat: Text.PlainText
            text: strings.t("manual.note")
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            color: root.bar ? Qt.darker(root.bar.foreground, 1.4) : Color.muted
          }

          PanelSeparator { foreground: root.bar ? root.bar.foreground : Color.foreground }

          // ---- Schedule info ----
          PanelSectionHeader {
            text: strings.t("section.schedule")
            foreground: root.bar ? root.bar.foreground : Color.foreground
            fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
          }

          Grid {
            columns: 2
            columnSpacing: Style.space(16)
            rowSpacing: Style.space(4)
            width: parent.width

            Text { textFormat: Text.PlainText; text: strings.t("schedule.sunrise"); font.family: Style.font.family; font.pixelSize: Style.font.caption; color: root.bar ? Qt.darker(root.bar.foreground, 1.4) : Color.muted }
            Text { textFormat: Text.PlainText; text: root.schedule.sunrise || ""; font.family: Style.font.family; font.pixelSize: Style.font.caption; color: root.bar ? root.bar.foreground : Color.foreground }

            Text { textFormat: Text.PlainText; text: strings.t("schedule.sunset"); font.family: Style.font.family; font.pixelSize: Style.font.caption; color: root.bar ? Qt.darker(root.bar.foreground, 1.4) : Color.muted }
            Text { textFormat: Text.PlainText; text: root.schedule.sunset || ""; font.family: Style.font.family; font.pixelSize: Style.font.caption; color: root.bar ? root.bar.foreground : Color.foreground }

            Text { textFormat: Text.PlainText; text: strings.t("schedule.tomorrowSunrise"); font.family: Style.font.family; font.pixelSize: Style.font.caption; color: root.bar ? Qt.darker(root.bar.foreground, 1.4) : Color.muted }
            Text { textFormat: Text.PlainText; text: root.schedule.tomorrow_sunrise || ""; font.family: Style.font.family; font.pixelSize: Style.font.caption; color: root.bar ? root.bar.foreground : Color.foreground }

            Text { textFormat: Text.PlainText; text: strings.t("location.label"); font.family: Style.font.family; font.pixelSize: Style.font.caption; color: root.bar ? Qt.darker(root.bar.foreground, 1.4) : Color.muted }
            Text { textFormat: Text.PlainText; text: root.locationText(); font.family: Style.font.family; font.pixelSize: Style.font.caption; color: root.bar ? root.bar.foreground : Color.foreground }
          }

          TextField {
            id: locationField
            width: parent.width
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            color: root.bar ? root.bar.foreground : Color.foreground
            placeholderTextColor: root.bar ? Qt.darker(root.bar.foreground, 1.4) : Color.muted
            placeholderText: strings.t("location.placeholder")
            background: Rectangle {
              radius: Style.space(6)
              color: Color.background
              border.color: locationField.activeFocus ? (root.bar ? root.bar.foreground : Color.foreground) : Qt.darker(root.bar ? root.bar.foreground : Color.foreground, 1.6)
              border.width: 1
            }
            onAccepted: {
              root.saveLocation(text)
              text = ""  // the placeholder shows the effective location again
              focus = false
            }
          }

          Text {
            textFormat: Text.PlainText
            text: root.schedule.updated ? strings.t("schedule.updated").arg(new Date(root.schedule.updated * 1000).toLocaleString()) : ""
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            color: root.bar ? Qt.darker(root.bar.foreground, 1.4) : Color.muted
          }
        }
      }
    }
  }



  // "Next switch HH:MM" plus the boundary name when the service provides a
  // structured next_boundary ("sunrise"/"sunset"); absent on older state.
  function nextSwitchText() {
    if (!root.schedule.next_epoch) return ""
    var text = strings.t("hero.nextSwitch").arg(Model.epochToTime(root.schedule.next_epoch))
    var b = root.schedule.next_boundary
    if (b === "sunrise" || b === "sunset") text += " · " + strings.t("schedule." + b)
    return text
  }

  // slug helpers
  function slugOf(displayName) {
    return Model.nameToSlug(displayName)
  }
  function nameOf(slug) {
    for (var i = 0; i < root.themeCatalog.length; i++) {
      if (root.themeCatalog[i].slug === slug) return root.themeCatalog[i].name
    }
    return ""
  }

  // ---- background processes ----------------------------------------------

  Process {
    id: themeProc
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.onThemesLoaded(text) }
  }
  Process {
    id: dayWallProc
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.onDayWallpapersLoaded(text) }
  }
  Process {
    id: nightWallProc
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.onNightWallpapersLoaded(text) }
  }

  // Writes the config file via argv (no stdin pipe to close), atomically
  // (temp file + rename: no partial writes, never writes through a symlink);
  // the FileView watch reloads it afterwards.
  Process {
    id: configWriter
    property string content: ""
    command: ["sh", "-c", "h=$(realpath -- \"$HOME\") && b=$(realpath -m -- \"$HOME/.local/state/omarchy\") && f=${2##*/} && d=$(dirname \"$2\") && r=$(realpath -m -- \"$d\") && case \"$b\" in \"$h/.local/state/omarchy\"|\"$h/.local/state/omarchy\"/*) ;; *) exit 1;; esac && case \"$r\" in \"$b\"|\"$b\"/*) ;; *) exit 1;; esac && mkdir -p \"$r\" && [ \"$(realpath -- \"$r\")\" = \"$r\" ] && t=$(mktemp \"$r/.cfg.XXXXXX\") && printf %s \"$1\" > \"$t\" && mv -fT \"$t\" \"$r/$f\"", "w", configWriter.content, root.configPath]
    onExited: function(code) { configFile.reload() }
  }

  // Writes the manual-switch request file (same atomic write); the service
  // watches it and applies.
  Process {
    id: manualReqWriter
    property string content: ""
    command: ["sh", "-c", "h=$(realpath -- \"$HOME\") && b=$(realpath -m -- \"$HOME/.local/state/omarchy\") && f=${2##*/} && d=$(dirname \"$2\") && r=$(realpath -m -- \"$d\") && case \"$b\" in \"$h/.local/state/omarchy\"|\"$h/.local/state/omarchy\"/*) ;; *) exit 1;; esac && case \"$r\" in \"$b\"|\"$b\"/*) ;; *) exit 1;; esac && mkdir -p \"$r\" && [ \"$(realpath -- \"$r\")\" = \"$r\" ] && t=$(mktemp \"$r/.req.XXXXXX\") && printf %s \"$1\" > \"$t\" && mv -fT \"$t\" \"$r/$f\"", "w", manualReqWriter.content, root.manualRequestPath]
  }

  // Applies a panel-entered location to the shared weather-widget setting.
  Process {
    id: locationWriter
  }
}
