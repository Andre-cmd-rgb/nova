import QtQuick
import Quickshell
import "plugins/panels/weather/Model.js" as Model

// The weather's rules: the place, the searches' answers, Open-Meteo's weather
// now and days ahead, the units and the glyphs.
ShellRoot {
  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    const rome = { name: "Rome", latitude: 41.9, longitude: 12.4833, country: "IT", set: false }
    check("a place read", Model.readPlace(JSON.stringify(rome)), rome)
    check("no place: no answer, no coordinates, no JSON", ["", "{}", "null", '{"name":"Malibu"}', "garbage"].map(Model.readPlace), [null, null, null, null, null])

    const url = Model.weatherUrl(rome)
    check("asked about to two decimals, no more, and never by name",
      [/latitude=41\.90&longitude=12\.48&/.test(url), url.includes("Rome"), url.startsWith("https://api.open-meteo.com/")], [true, false, true])
    check("nothing asked for no place", Model.weatherUrl(null), "")
    check("a search is made safe for an address", Model.searchUrl("São Paulo & more").includes("name=S%C3%A3o%20Paulo%20%26%20more&"), true)
    check("the towns found", Model.suggestions(JSON.stringify({ results: [
      { name: "Springfield", admin1: "Illinois", country: "United States", latitude: 39.8, longitude: -89.64 },
      { name: "Nowhere" }, null, { name: "Atlantis", latitude: 0, longitude: 0 }] })), [
      { name: "Springfield", region: "Illinois, United States", latitude: 39.8, longitude: -89.64 },
      { name: "Atlantis", region: "", latitude: 0, longitude: 0 }])
    check("none found", ["", "{}", "garbage"].map(Model.suggestions), [[], [], []])

    const answer = {
      current: { temperature_2m: 11.6, apparent_temperature: 9.4, relative_humidity_2m: 81, wind_speed_10m: 14.2, weather_code: 61, is_day: 0 },
      daily: {
        time: ["2026-11-14", "2026-11-15", "2026-11-16", "2026-11-17", "2026-11-18"],
        temperature_2m_max: [13, 11.5, 9, -0.4, 8], temperature_2m_min: [8, 6, null, -4.5, 2], weather_code: [0, 3, 95, 71, 0]
      }
    }
    check("the weather now", Model.now(answer), { temperature: 11.6, feels: 9.4, wind: 14.2, humidity: 81, code: 61, night: true })
    check("no weather", [null, {}, { current: {} }, { error: true }].map(Model.now), [null, null, null, null])
    check("the three days after today", Model.daysAhead(answer, "2026-11-14").map(day => [day.date, day.high, day.low, day.code]),
      [["2026-11-15", 11.5, 6, 3], ["2026-11-16", 9, null, 95], ["2026-11-17", -0.4, -4.5, 71]])
    check("none without an answer", [Model.daysAhead(null, "2026-11-14"), Model.daysAhead({}, "2026-11-14")], [[], []])

    check("degrees, wind and humidity", [Model.degrees(11.6, false), Model.degrees(11.6, true), Model.degrees(-0.4, false), Model.degrees(null, false),
      Model.wind(14.2, false), Model.wind(14.2, true), Model.wind(undefined, true), Model.percent(80.6), Model.percent(null)],
      ["12°", "53°", "0°", "–", "14 km/h", "9 mph", "–", "81%", "–"])
    check("Fahrenheit: the unit set, else the time zone's country, else the locale's", [Model.imperial("imperial", "IT", "it_IT"), Model.imperial("metric", "US", "en_US"),
      Model.imperial("", "US", "it_IT"), Model.imperial("", "IT", "en_US"), Model.imperial("", "", "en_US"), Model.imperial("", "", "C")],
      [true, false, true, false, true, false])

    check("a time zone, and none", ["Europe/Rome", "America/Argentina/Buenos_Aires", "UTC", "GMT", "", null, "<html>", "../etc"].map(Model.zone),
      ["Europe/Rome", "America/Argentina/Buenos_Aires", "UTC", "", "", "", "", ""])

    check("the weather in words", [0, 2, 3, 48, 55, 57, 63, 67, 77, 82, 86, 99, undefined].map(code => Model.word({ code: code })),
      ["Clear", "Partly cloudy", "Cloudy", "Fog", "Drizzle", "Freezing drizzle", "Rain", "Freezing rain", "Snow", "Showers", "Snow showers", "Thunderstorm", "Cloudy"])
    check("a picture for each, its own by night where the sky shows", [Model.glyph({ code: 0, night: false }) !== Model.glyph({ code: 0, night: true }),
      Model.glyph({ code: 3, night: false }) === Model.glyph({ code: 3, night: true }), Model.glyph(null), Model.word(null)], [true, true, "", ""])

    console.log("DONE")
    Qt.quit()
  }
}
