.pragma library
// The weather's rules, kept apart from the asking (Forecast.qml) and the
// menu (BarWidget.qml): the place, what Open-Meteo answers, the units and the
// glyphs.

function parsed(text) {
  try {
    return JSON.parse(String(text || "").trim())
  } catch (unreadable) {
    return null
  }
}

// --------------------------------------------------------------- the place

// A map pin, where there is no place to show the weather of.
var PIN = "\uf041"

// nova-nightlight-place's answer: { name, latitude, longitude, country, set },
// or null for no place.
function readPlace(text) {
  const place = parsed(text)
  return place && typeof place.latitude === "number" && typeof place.longitude === "number" ? place : null
}

// Open-Meteo's places for a search: { name, region, latitude, longitude },
// the region being what tells one Springfield from another.
function suggestions(text) {
  const answer = parsed(text)
  return Array.from((answer && answer.results) || [])
    .filter(one => one && one.name && typeof one.latitude === "number" && typeof one.longitude === "number")
    .map(one => ({
      name: String(one.name),
      region: [one.admin1, one.country].filter(Boolean).join(", "),
      latitude: one.latitude,
      longitude: one.longitude
    }))
}

// ------------------------------------------------------------- the requests

function searchUrl(typed) {
  return "https://geocoding-api.open-meteo.com/v1/search?name=" + encodeURIComponent(typed) + "&count=5&language=en&format=json"
}

// To two decimals, about a kilometre: no more of where somebody is than the
// weather needs. "" for no place, which asks nothing.
function weatherUrl(place) {
  if (!place) return ""
  return "https://api.open-meteo.com/v1/forecast"
    + "?latitude=" + place.latitude.toFixed(2)
    + "&longitude=" + place.longitude.toFixed(2)
    + "&daily=weather_code,temperature_2m_max,temperature_2m_min"
    + "&current=temperature_2m,apparent_temperature,relative_humidity_2m,wind_speed_10m,weather_code,is_day"
    + "&forecast_days=4"
    + "&timezone=auto"
}

// ------------------------------------------------------------- the weather

// The weather now, in Celsius and km/h: { temperature, feels, wind, humidity,
// code, night }; null for none.
function now(answer) {
  const current = answer && answer.current
  if (!current || typeof current.temperature_2m !== "number") return null
  return {
    temperature: current.temperature_2m,
    feels: current.apparent_temperature,
    wind: current.wind_speed_10m,
    humidity: current.relative_humidity_2m,
    code: current.weather_code,
    night: current.is_day === 0
  }
}

// The three days after <today>: { date, high, low, code, glyph }. Open-Meteo
// gives them in columns, one for the dates and one for each reading.
function daysAhead(answer, today) {
  const daily = (answer && answer.daily) || {}
  const column = (name, index) => (daily[name] || [])[index]
  return Array.from(daily.time || [], (date, index) => ({
    date: date,
    high: column("temperature_2m_max", index),
    low: column("temperature_2m_min", index),
    code: column("weather_code", index),
    glyph: glyph({ code: column("weather_code", index) })
  })).filter(day => day.date > today).slice(0, 3)
}

// A time zone as tzdata names it; "" for anything else, and for GMT, which is
// Open-Meteo's word for none.
function zone(name) {
  const text = String(name || "").trim()
  return text !== "GMT" && /^[A-Za-z0-9_+-]+(\/[A-Za-z0-9_+-]+)*$/.test(text) ? text : ""
}

// --------------------------------------------------------------- the units

// Fahrenheit and miles where the widget's unit says imperial, else where the
// computer's time zone is in a country that uses them, else where the locale
// is.
var FAHRENHEIT = ["US", "LR", "MM", "BS", "BZ", "KY", "PW", "FM", "MH", "PR", "GU", "VI", "AS", "MP"]

function imperial(unit, country, locale) {
  if (unit === "imperial" || unit === "metric") return unit === "imperial"
  return FAHRENHEIT.indexOf(country || String(locale || "").slice(3, 5)) >= 0
}

function degrees(celsius, imperial) {
  if (typeof celsius !== "number") return "–"
  return Math.round(imperial ? celsius * 9 / 5 + 32 : celsius) + "°"
}

function wind(kmh, imperial) {
  if (typeof kmh !== "number") return "–"
  return imperial ? Math.round(kmh * 0.621371) + " mph" : Math.round(kmh) + " km/h"
}

function percent(value) {
  return typeof value === "number" ? Math.round(value) + "%" : "–"
}

// -------------------------------------------------------------- the glyphs

// What the weather's codes (WMO 4677, as Open-Meteo sends them) look like, by
// day and by night, and are called. Each holds from its code to the next.
var KINDS = [
  [0, "\ue30d", "\ue32b", "Clear"],
  [1, "\ue302", "\ue32e", "Partly cloudy"],
  [3, "\ue33d", "\ue33d", "Cloudy"],
  [45, "\ue313", "\ue346", "Fog"],
  [51, "\ue308", "\ue333", "Drizzle"],
  [56, "\ue3ad", "\ue3ad", "Freezing drizzle"],
  [61, "\ue318", "\ue318", "Rain"],
  [66, "\ue3ad", "\ue3ad", "Freezing rain"],
  [71, "\ue31a", "\ue31a", "Snow"],
  [80, "\ue318", "\ue318", "Showers"],
  [85, "\ue31a", "\ue31a", "Snow showers"],
  [95, "\ue31d", "\ue31d", "Thunderstorm"]
]

function kindOf(code) {
  const number = Number(code)
  return KINDS.filter(kind => kind[0] <= number).pop() || KINDS[2]
}

function glyph(weather) {
  return weather ? kindOf(weather.code)[weather.night ? 2 : 1] : ""
}

function word(weather) {
  return weather ? kindOf(weather.code)[3] : ""
}
