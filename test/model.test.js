// Unit tests for Model.js — plain Node, no dependencies:
//   node test/model.test.js
const fs = require("fs")
const path = require("path")
// Indirect eval: Model.js declares its helpers in the global scope.
;(0, eval)(fs.readFileSync(path.join(__dirname, "..", "Model.js"), "utf8"))

let failures = 0
function eq(actual, expected, label) {
  const a = JSON.stringify(actual)
  const e = JSON.stringify(expected)
  if (a === e) {
    console.log("ok   " + label)
  } else {
    failures++
    console.log("FAIL " + label + "\n     expected: " + e + "\n     actual:   " + a)
  }
}

// ---- slug helpers ---------------------------------------------------------
eq(nameToSlug("Rose Pine"), "rose-pine", "nameToSlug basic")
eq(nameToSlug("a`touch /tmp/pwned`"), "atouch-tmppwned", "nameToSlug strips backticks")
eq(nameToSlug("x;rm -rf ~ $(id)"), "xrm--rf--id", "nameToSlug strips shell metachars")
eq(nameToSlug(""), "", "nameToSlug empty")
eq(nameToSlug(".."), "", "nameToSlug rejects dot traversal")
eq(nameToSlug("."), "", "nameToSlug rejects single dot")
eq(nameToSlug(".hidden"), "hidden", "nameToSlug strips leading dots")
eq(slugToName("tokyo-night"), "Tokyo Night", "slugToName basic")

// ---- config ----------------------------------------------------------------
{
  const c = parseConfig("", "/home/u")
  eq(c, { day_theme: "", night_theme: "", day_wallpaper: "", night_wallpaper: "", location: "" },
    "parseConfig of empty text yields inert defaults (no fake wallpaper paths)")
}
{
  const c = parseConfig('{"day_theme":"Flexoki Light"}', "/home/u")
  eq(c.day_theme, "Flexoki Light", "parseConfig keeps given day_theme")
  eq(c.night_theme, "", "parseConfig leaves missing night_theme empty")
}
{
  const round = parseConfig(buildConfig({ day_theme: "A", night_theme: "B", day_wallpaper: "/x.png", night_wallpaper: "", location: "Beijing" }), "/h")
  eq(round, { day_theme: "A", night_theme: "B", day_wallpaper: "/x.png", night_wallpaper: "", location: "Beijing" }, "config round-trip (incl. location)")
}

// ---- time helpers -----------------------------------------------------------
eq(hour12("05:42 AM"), "05:42", "hour12 AM")
eq(hour12("05:42 PM"), "17:42", "hour12 PM")
eq(hour12("12:00 AM"), "00:00", "hour12 midnight")
eq(hour12("12:00 PM"), "12:00", "hour12 noon")
eq(hour12("06:30"), "06:30", "hour12 passes 24h through")

{
  const t = epochTomorrow("06:30")
  const d = new Date(t * 1000)
  const now = new Date()
  eq(d.getHours(), 6, "epochTomorrow hour")
  eq(d.getMinutes(), 30, "epochTomorrow minute")
  eq(d.getDate() === now.getDate() + 1 || d.getDate() === 1, true, "epochTomorrow is tomorrow")
}

// ---- wttr.in parsing ---------------------------------------------------------
{
  const payload = JSON.stringify({ weather: [
    { astronomy: [{ sunrise: "06:12 AM", sunset: "06:03 PM" }] },
    { astronomy: [{ sunrise: "06:13 AM", sunset: "06:02 PM" }] }
  ]})
  eq(parseWttr(payload), { sunrise: "06:12", sunset: "18:03", tomorrowSunrise: "06:13", tz: null }, "parseWttr two days")
  eq(parseWttr("{}"), null, "parseWttr empty")
  eq(parseWttr("not json"), null, "parseWttr garbage")
}

// ---- schedule ---------------------------------------------------------------
{
  const sun = { sunrise: "06:00", sunset: "18:00", tomorrowSunrise: "06:05" }
  const cfg = { day_theme: "Day", night_theme: "Night", day_wallpaper: "", night_wallpaper: "" }
  const noon = computeSchedule(sun, cfg, epochToday("12:00"))
  eq(noon.period, "day", "noon is day")
  eq(noon.next_boundary, "sunset", "day ends at sunset")
  const night = computeSchedule(sun, cfg, epochToday("23:00"))
  eq(night.period, "night", "23:00 is night")
  eq(night.next_boundary, "sunrise", "night ends at sunrise")
  eq(night.next_epoch > epochToday("23:00"), true, "night next switch is in the future")
  const early = computeSchedule(sun, cfg, epochToday("03:00"))
  eq(early.period, "night", "03:00 is night")
  eq(early.next_epoch, epochToday("06:00"), "03:00 switches at today's sunrise")
}

// ---- cross-timezone locations --------------------------------------------------
// wttr.in returns sunrise/sunset as wall time at the location; the tz offset
// must drive the epoch conversion, not the system timezone.
{
  const tzSec = 13 * 3600 // Auckland in NZDT
  const t = epochToday("06:04", tzSec)
  eq((t + tzSec) % 86400, 6 * 3600 + 4 * 60, "epochToday honors location tz")
  eq(epochTomorrow("06:04", tzSec) - t, 86400, "tomorrow is one day later")
  const sun = { sunrise: "06:00", sunset: "20:00", tomorrowSunrise: "06:00", tz: tzSec }
  const cfg = { day_theme: "Day", night_theme: "Night", day_wallpaper: "", night_wallpaper: "" }
  eq(computeSchedule(sun, cfg, epochToday("12:00", tzSec)).period, "day", "location-local noon is day")
  eq(computeSchedule(sun, cfg, epochToday("23:00", tzSec)).period, "night", "location-local 23:00 is night")
  const withTz = JSON.stringify({
    nearest_area: [{ timezone: [{ utcoffset: "+13.0" }] }],
    weather: [{ astronomy: [{ sunrise: "06:00 AM", sunset: "08:00 PM" }] }]
  })
  eq(parseWttr(withTz).tz, 13 * 3600, "parseWttr reads utcoffset")
  const neg = JSON.stringify({
    nearest_area: [{ timezone: [{ utcoffset: "-5.5" }] }],
    weather: [{ astronomy: [{ sunrise: "06:00 AM", sunset: "08:00 PM" }] }]
  })
  eq(parseWttr(neg).tz, -19800, "parseWttr handles negative/fractional offset")
}

// ---- location query (mirrors the weather widget) ----------------------------
eq(wttrLocationQuery("Beijing", 39.9042, 116.4074), "39.9042,116.4074", "wttrLocationQuery prefers coordinates")
eq(wttrLocationQuery("São Paulo", "", ""), encodeURIComponent("São Paulo"), "wttrLocationQuery encodes name")
eq(wttrLocationQuery("", null, null), "", "wttrLocationQuery empty = IP auto")

// ---- list parsers -------------------------------------------------------------
eq(parseThemeList("b-theme\na-theme\na-theme\n"), [{ slug: "a-theme", name: "A Theme" }, { slug: "b-theme", name: "B Theme" }], "parseThemeList sorts + dedupes")
eq(parsePathList("/z.png\n/a.png\n"), ["/a.png", "/z.png"], "parsePathList sorts")
eq(wallpaperLabel("3-omarchy-plants.png"), "3. omarchy plants", "wallpaperLabel humanizes")

if (failures) {
  console.log("\n" + failures + " failure(s)")
  process.exit(1)
}
console.log("\nall tests passed")
