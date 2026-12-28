import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "Model.js" as Model

// Background Lock scheduling engine (self-contained; no external scripts).
//
// Responsibilities:
//   - Read the plugin config (day/night theme + wallpaper) and re-apply when
//     it changes (the panel edits it).
//   - Query wttr.in for today's/tomorrow's sunrise & sunset.
//   - On a one-minute timer, compute the current period (day/night) and, when
//     the period flips (sunrise/sunset), apply the matching theme + wallpaper.
//   - Background lock: when the theme changes through any other path (manual
//     `omarchy theme set`, theme switcher, ...), re-apply the period wallpaper.
//   - Write a small state file the bar widget reads to render the pill.
//
// Config:  ~/.local/state/omarchy/settings/background-lock.json
// State:   ~/.local/state/omarchy/sun-theme-state.json
Item {
  id: root

  property var shell: null

  readonly property string home: Quickshell.env("HOME") || ""
  // Writable: the shell injects the authoritative OMARCHY_PATH here.
  property string omarchyPath: Quickshell.env("OMARCHY_PATH") || "/usr/share/omarchy"
  readonly property string configPath: home + "/.local/state/omarchy/settings/background-lock.json"
  readonly property string statePath: home + "/.local/state/omarchy/sun-theme-state.json"
  readonly property string themeNamePath: home + "/.local/state/omarchy/current/theme.name"
  readonly property string weatherSettingsPath: home + "/.local/state/omarchy/settings/weather.json"

  property var config: Model.parseConfig("", home)
  property bool seeded: false       // first run: config file missing -> seed it once

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }
  property var sunTimes: null        // { sunrise, sunset, tomorrowSunrise } in 24h "HH:MM"
  property var schedule: ({})
  property string locationQuery: ""  // wttr.in path segment ("" = IP auto-detect)
  property string locationLabel: ""  // human-readable location, for the panel
  property string locationSource: "" // "custom" | "weather" | "ip"
  property var weatherLoc: ({})      // parsed weather.json { name, latitude, longitude }
  property bool sunFetched: false    // first fetch waits for the weather location
  property string lastAppliedPeriod: ""
  property bool applyingOwn: false

  Component.onCompleted: {
    // Apply immediately with sane defaults; sun times are refined from wttr.in
    // once the weather location is known (see onWeather / onWeatherFailed).
    if (!root.sunTimes) root.sunTimes = { sunrise: "06:00", sunset: "18:00", tomorrowSunrise: "06:00" }
    tick(true)
    minuteTimer.start()
    rescanTimer.start()
  }

  function nowEpoch() { return Math.floor(Date.now() / 1000) }

  // ---- config -------------------------------------------------------------
  FileView {
    id: configFile
    path: root.configPath
    watchChanges: true
    printErrors: false
    onLoaded: root.onConfig(configFile.text())
    // Seed only when the config is genuinely absent. Any other read failure
    // (permissions, transient I/O) must not lead to a seed write, which
    // could clobber settings saved or restored during startup.
    onLoadFailed: function(error) { if (error === FileViewError.FileNotFound) root.onConfig("") }
    onFileChanged: reload()
  }

  function onConfig(text) {
    // First run (no config yet): seed one from the *current* theme so the
    // plugin starts inert-but-consistent instead of firing theme/wallpaper
    // changes at defaults the user may not even have installed, and welcome
    // the user once with a hint to open the panel.
    if (String(text || "").trim() === "") {
      if (!root.seeded) {
        root.seeded = true
        seedConfig()
      }
      return
    }
    root.config = Model.parseConfig(text, root.home)
    recomputeLocation()  // a config location override takes precedence
    tick(true)  // config changed: re-apply the current period
  }

  // Resolve the effective location: the config's own override wins, then the
  // shared weather-widget location (coordinates preferred), then IP
  // auto-detect. Refetch sun times whenever the effective query changes.
  function recomputeLocation() {
    var custom = String(root.config.location || "").trim()
    var query, label, source
    if (custom) {
      query = Model.wttrLocationQuery(custom)
      label = custom
      source = "custom"
    } else {
      var w = root.weatherLoc
      query = Model.wttrLocationQuery(w.name, w.latitude, w.longitude)
      label = String(w.name || "").trim()
      source = query === "" ? "ip" : "weather"
      if (source === "ip") label = ""
    }
    var changed = query !== root.locationQuery
    root.locationQuery = query
    root.locationLabel = label
    root.locationSource = source
    if (changed || !root.sunFetched) {
      root.sunFetched = true
      fetchSun()
    }
  }

  function seedConfig() {
    var slug = String(themeNameFile.text() || "").trim()
    var name = slug ? Model.slugToName(slug) : ""
    seedWriter.content = Model.buildConfig({
      day_theme: name,
      night_theme: name,
      day_wallpaper: "",
      night_wallpaper: ""
    })
    if (!seedWriter.running) seedWriter.running = true
    // The config FileView watch picks the seed up and applies normally.
    if (!notifyProc.running) notifyProc.running = true
  }

  // Create-if-absent: the final link(2) fails when the config already
  // exists (saved/restored between our failed read and now), leaving the
  // user's file untouched; mv -fT would silently replace it.
  Process {
    id: seedWriter
    property string content: ""
    command: ["sh", "-c", "h=$(realpath -- \"$HOME\") && b=$(realpath -m -- \"$HOME/.local/state/omarchy\") && f=${2##*/} && d=$(dirname \"$2\") && r=$(realpath -m -- \"$d\") && case \"$b\" in \"$h/.local/state/omarchy\"|\"$h/.local/state/omarchy\"/*) ;; *) exit 1;; esac && case \"$r\" in \"$b\"|\"$b\"/*) ;; *) exit 1;; esac && mkdir -p \"$r\" && [ \"$(realpath -- \"$r\")\" = \"$r\" ] && t=$(mktemp \"$r/.cfg.XXXXXX\") && printf %s \"$1\" > \"$t\" && if ln \"$t\" \"$r/$f\" 2>/dev/null; then rm -f \"$t\"; else rm -f \"$t\"; [ -e \"$r/$f\" -o -L \"$r/$f\" ]; fi", "w", seedWriter.content, root.configPath]
  }

  Process {
    id: notifyProc
    command: ["omarchy-notification-send", "--app-name", "Background Lock", strings.t("notify.title"), strings.t("notify.body")]
  }

  // ---- optional location (shared with the weather widget) ------------------
  FileView {
    id: weatherFile
    path: root.weatherSettingsPath
    watchChanges: true
    printErrors: false
    onLoaded: root.onWeather(weatherFile.text())
    onLoadFailed: root.onWeather("")
    onFileChanged: reload()
  }

  function onWeather(text) {
    root.weatherLoc = Model.parseState(text)
    recomputeLocation()
  }

  // ---- sun times (wttr.in) -------------------------------------------------
  // If a fetch is requested while one is in flight (e.g. the configured
  // location arrives right after startup's IP-based fetch), queue a refetch
  // with the latest location instead of dropping it.
  property bool sunFetchPending: false

  function fetchSun() {
    if (sunProc.running) { root.sunFetchPending = true; return }
    // --max-filesize caps the buffered response (marketplace review: the shell
    // buffers the whole reply before parsing, so an oversized response would
    // consume desktop shell memory; wttr.in j1 is ~100 KB, cap at 1 MB).
    // The second lookup resolves the location's UTC offset: wttr.in's %Z
    // gives the IANA zone name and date(1) converts it (j1 carries no usable
    // timezone field; without this, cross-timezone locations schedule
    // against the system timezone). Its response is buffered into a shell
    // variable, so it gets its own small --max-filesize (a zone name is
    // tens of bytes; 256 is generous). The %Z value must contain a slash
    // (Area/City) so a garbage response cannot poison TZ.
    sunProc.command = ["sh", "-c", "curl -fsS --max-time 8 --max-filesize 1048576 \"https://wttr.in/$1?format=j1\"; echo; echo ---TZ---; z=$(curl -fsS --max-time 8 --max-filesize 256 \"https://wttr.in/$1?format=%25Z\") && case \"$z\" in */*) TZ=\"$z\" date +%z ;; esac", "w", root.locationQuery]
    sunProc.running = true
  }

  Process {
    id: sunProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var parsed = Model.parseWttr(text)
        if (parsed) {
          root.sunTimes = parsed
          root.sunRetries = 0
        } else if (!root.sunTimes) {
          root.sunTimes = { sunrise: "06:00", sunset: "18:00", tomorrowSunrise: "06:00" }
        }
        root.tick(false)
        // A newer location arrived mid-flight — refetch with it.
        if (root.sunFetchPending) {
          root.sunFetchPending = false
          root.fetchSun()
          return
        }
        // Keep stale defaults only briefly: retry failed fetches a few times.
        if (!parsed) root.scheduleSunRetry()
      }
    }
  }

  property int sunRetries: 0

  function scheduleSunRetry() {
    if (root.sunRetries >= 4) return
    root.sunRetries++
    sunRetryTimer.restart()
  }

  Timer {
    id: sunRetryTimer
    interval: 10000
    onTriggered: root.fetchSun()
  }

  // ---- manual override ------------------------------------------------------
  // The panel's manual day/night switch writes a small request file; we apply
  // it as a temporary override that auto-clears at the next sunrise/sunset
  // boundary, so the schedule always resumes on its own.
  property string overridePeriod: ""
  property int overrideUntil: 0
  readonly property string manualRequestPath: home + "/.local/state/omarchy/background-lock-manual.json"

  FileView {
    id: manualFile
    path: root.manualRequestPath
    watchChanges: true
    printErrors: false
    // Reload on change so onLoaded reads the fresh contents (text() inside
    // onFileChanged can still be empty for a just-created file).
    onFileChanged: reload()
    onLoaded: root.onManualRequest(manualFile.text())
  }

  function onManualRequest(text) {
    var r = Model.parseState(text)
    var period = String(r.period || "")
    var ts = parseInt(r.ts) || 0
    // Ignore stale requests (e.g. a leftover file read back at startup).
    if (period !== "day" && period !== "night") return
    if (Math.abs(nowEpoch() - ts) > 60) return
    root.overridePeriod = period
    root.overrideUntil = nextBoundaryFor(period)
    tick(true)  // apply the override right away
  }

  // The moment an override should lapse: switching to day holds until the next
  // sunset, switching to night until the next sunrise. Sun times are wall
  // time at the location, so the same tz offset as the schedule applies.
  function nextBoundaryFor(period) {
    if (!root.sunTimes) return 0
    var tz = root.sunTimes.tz
    var now = nowEpoch()
    if (period === "day") {
      var ss = Model.epochToday(root.sunTimes.sunset, tz)
      return now < ss ? ss : Model.epochTomorrow(root.sunTimes.sunset, tz)
    }
    var sr = Model.epochToday(root.sunTimes.sunrise, tz)
    return now < sr ? sr : Model.epochTomorrow(root.sunTimes.tomorrowSunrise, tz)
  }

  // ---- scheduling tick ------------------------------------------------------
  // forceApply re-applies the current period even when it did not change
  // (used after a config edit or a manual override). Otherwise we only apply
  // on an effective-period flip.
  function tick(forceApply) {
    if (!root.sunTimes) return
    var now = nowEpoch()
    // Lapse an expired override.
    if (root.overridePeriod !== "" && now >= root.overrideUntil) {
      root.overridePeriod = ""
      root.overrideUntil = 0
    }
    var s = Model.computeSchedule(root.sunTimes, root.config, now)
    s.location_label = root.locationLabel
    s.location_source = root.locationSource
    // Apply the override on top of the time-based period.
    if (root.overridePeriod !== "" && root.overridePeriod !== s.period) {
      s.period = root.overridePeriod
      s.current_theme = root.overridePeriod === "night" ? root.config.night_theme : root.config.day_theme
    }
    var changed = s.period !== root.lastAppliedPeriod
    root.schedule = s
    writeState(s)
    if (forceApply || changed) {
      root.lastAppliedPeriod = s.period
      applyPeriod(s)
    }
  }

  Timer {
    id: minuteTimer
    interval: 60000
    repeat: true
    onTriggered: root.tick(false)
  }

  // Refresh sun times every few hours (and across day rollovers).
  Timer {
    id: rescanTimer
    interval: 6 * 3600 * 1000
    repeat: true
    onTriggered: root.fetchSun()
  }

  // ---- apply theme + wallpaper ----------------------------------------------
  property string pendingTheme: ""
  property string pendingWallpaper: ""

  function applyPeriod(s) {
    if (!s || !s.current_theme) return
    root.pendingTheme = s.current_theme
    root.pendingWallpaper = s.period === "night" ? s.night_wallpaper : s.day_wallpaper
    if (!currentThemeProc.running) currentThemeProc.running = true
  }

  Process {
    id: currentThemeProc
    command: ["omarchy", "theme", "current"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var cur = String(text || "").trim()
        if (root.pendingTheme !== "" && cur !== root.pendingTheme) {
          root.applyingOwn = true
          themeSetProc.command = ["omarchy", "theme", "set", root.pendingTheme]
          themeSetProc.running = true
        } else {
          root.applyWallpaper()
        }
      }
    }
  }

  Process {
    id: themeSetProc
    onExited: function(code) { root.applyWallpaper() }
  }

  function applyWallpaper() {
    if (root.pendingWallpaper === "") { root.applyingOwn = false; return }
    // If a bg-set is already in flight (e.g. the lock debounce fired first),
    // retry shortly instead of returning — returning here would leave
    // applyingOwn stuck true and permanently disable the background lock.
    if (bgSetProc.running) { bgRetryTimer.restart(); return }
    // Skip files that no longer exist (e.g. a picked wallpaper was deleted).
    bgSetProc.command = ["sh", "-c", "test -f \"$1\" || exit 0; exec omarchy theme bg set \"$1\"", "bg", root.pendingWallpaper]
    bgSetProc.running = true
  }

  Timer {
    id: bgRetryTimer
    interval: 500
    onTriggered: root.applyWallpaper()
  }

  Process {
    id: bgSetProc
    onExited: function(code) {
      root.applyingOwn = false
      root.tick(false)  // refresh state after applying
    }
  }

  // ---- background lock -------------------------------------------------------
  // Re-apply the period wallpaper when the theme changes outside the scheduler.
  FileView {
    id: themeNameFile
    path: root.themeNamePath
    watchChanges: true
    printErrors: false
    onFileChanged: root.onExternalThemeSwitch()
  }

  function onExternalThemeSwitch() {
    if (root.applyingOwn) return
    lockDebounce.restart()
  }

  Timer {
    id: lockDebounce
    interval: 1200
    onTriggered: {
      var wallpaper = root.schedule.period === "night" ? root.schedule.night_wallpaper : root.schedule.day_wallpaper
      if (wallpaper === "") return
      // Re-arm instead of dropping the lock when a bg-set is still running.
      if (bgSetProc.running) { lockDebounce.restart(); return }
      bgSetProc.command = ["sh", "-c", "test -f \"$1\" || exit 0; exec omarchy theme bg set \"$1\"", "bg", wallpaper]
      bgSetProc.running = true
    }
  }

  // ---- state file for the bar widget ----------------------------------------
  // Debounced + queued: rapid successive updates collapse to the newest value,
  // and a busy writer re-runs once it exits so the latest state always lands.
  property string pendingStateJson: ""

  function writeState(s) {
    root.pendingStateJson = Model.buildState(s)
    stateWriteTimer.restart()
  }

  Timer {
    id: stateWriteTimer
    interval: 250
    onTriggered: root.flushState()
  }

  function flushState() {
    if (stateWriter.running) { stateWriteTimer.restart(); return }
    stateWriter.content = root.pendingStateJson
    stateWriter.running = true
  }

  // Writes `content` to the state file, passing it via argv (not stdin — a
  // stdin pipe would need closing and can leave the process stuck running).
  // mktemp + rename: the temp file is created exclusively (no symlink
  // redirection), rename is atomic and replaces a symlink at the
  // destination instead of writing through it, and the realpath prefix
  // check refuses a destination directory that resolves outside the
  // Omarchy state tree (e.g. a symlinked settings directory).
  Process {
    id: stateWriter
    property string content: ""
    command: ["sh", "-c", "h=$(realpath -- \"$HOME\") && b=$(realpath -m -- \"$HOME/.local/state/omarchy\") && f=${2##*/} && d=$(dirname \"$2\") && r=$(realpath -m -- \"$d\") && case \"$b\" in \"$h/.local/state/omarchy\"|\"$h/.local/state/omarchy\"/*) ;; *) exit 1;; esac && case \"$r\" in \"$b\"|\"$b\"/*) ;; *) exit 1;; esac && mkdir -p \"$r\" && [ \"$(realpath -- \"$r\")\" = \"$r\" ] && t=$(mktemp \"$r/.state.XXXXXX\") && printf %s \"$1\" > \"$t\" && mv -fT \"$t\" \"$r/$f\"", "w", stateWriter.content, root.statePath]
    onExited: function(code) {
      if (stateWriter.content !== root.pendingStateJson) root.stateWriteTimer.restart()
    }
  }
}
