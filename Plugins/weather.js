// "Weather" plugin (Open-Meteo, no key).
//
// In the config:
//   { "weather": "Berlin" }
//   { "weather": { "latitude": 52.52, "longitude": 13.41, "units": "fahrenheit" } }
//
// Tile: current temperature and conditions. A press opens a submenu with an 8-day forecast;
// a press on a day opens the Weather app.

const REFRESH = 10 * 60 * 1000;
const GRID = [7, 8, 9, 4, 6, 1, 2, 3];
const WEEKDAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];

// WMO weather codes → [text, SF Symbol by day, by night].
function describe(code) {
  const t = [
    [[0], "Clear", "sun.max.fill", "moon.stars.fill"],
    [[1], "Mostly clear", "cloud.sun.fill", "cloud.moon.fill"],
    [[2], "Partly cloudy", "cloud.sun.fill", "cloud.moon.fill"],
    [[3], "Overcast", "cloud.fill", "cloud.fill"],
    [[45, 48], "Fog", "cloud.fog.fill", "cloud.fog.fill"],
    [[51, 53, 55, 56, 57], "Drizzle", "cloud.drizzle.fill", "cloud.drizzle.fill"],
    [[61, 63, 66, 80, 81], "Rain", "cloud.rain.fill", "cloud.rain.fill"],
    [[65, 67, 82], "Heavy rain", "cloud.heavyrain.fill", "cloud.heavyrain.fill"],
    [[71, 73, 77, 85], "Snow", "cloud.snow.fill", "cloud.snow.fill"],
    [[75, 86], "Heavy snow", "cloud.snow.fill", "cloud.snow.fill"],
    [[95, 96, 99], "Thunderstorm", "cloud.bolt.rain.fill", "cloud.bolt.rain.fill"],
  ];
  const row = t.find((r) => r[0].includes(code));
  return row ? { text: row[1], day: row[2], night: row[3] } : { text: "—", day: "questionmark", night: "questionmark" };
}

const places = {}; // city → { name, latitude, longitude }

async function place(o) {
  if (o.latitude != null && o.longitude != null) {
    return { name: `${o.latitude}, ${o.longitude}`, latitude: o.latitude, longitude: o.longitude };
  }
  if (!o.city) throw new Error("city or latitude + longitude is required");
  if (places[o.city]) return places[o.city];
  const j = await sm.http.json(
    `https://geocoding-api.open-meteo.com/v1/search?name=${encodeURIComponent(o.city)}&count=1&language=en`);
  const r = j.results && j.results[0];
  if (!r) throw new Error(`city "${o.city}" not found`);
  return (places[o.city] = { name: r.name, latitude: r.latitude, longitude: r.longitude });
}

async function forecast(o) {
  const p = await place(o);
  const unit = o.units === "fahrenheit" ? "&temperature_unit=fahrenheit" : "";
  const j = await sm.http.json(
    `https://api.open-meteo.com/v1/forecast?latitude=${p.latitude}&longitude=${p.longitude}` +
    `&current=temperature_2m,weather_code,is_day&daily=weather_code,temperature_2m_max,temperature_2m_min` +
    `&forecast_days=8&timezone=auto${unit}`);
  return { place: p, data: j };
}

const deg = (v) => `${Math.round(v)}°`;

function view(o, f, error) {
  if (!f) {
    return { title: o.city || "Weather", subtitle: "no data", icon: { symbol: "cloud", color: "#A9A3D6" },
             folder: { layout: "grid" }, refresh: 60000, data: o };
  }
  const c = f.data.current;
  const d = describe(c.weather_code);
  const daily = f.data.daily;
  return {
    title: f.place.name,
    subtitle: `${d.text} · ${deg(daily.temperature_2m_min[0])}…${deg(daily.temperature_2m_max[0])}`,
    icon: { text: deg(c.temperature_2m) },
    folder: { layout: "grid" },
    refresh: REFRESH,
    data: o,
  };
}

// The latest forecast and the in-flight request per tile: tile() draws right away, data comes in the background.
const last = {};
const inflight = {};
const keyOf = (o) => JSON.stringify(o);

function fetchForecast(o) {
  const k = keyOf(o);
  if (!inflight[k]) {
    inflight[k] = forecast(o)
      .then((f) => { last[k] = f; return f; })
      .finally(() => { delete inflight[k]; });
  }
  return inflight[k];
}

function loadingView(o) {
  return { title: o.city || "Weather", subtitle: "loading…", icon: { symbol: "cloud", color: "#A9A3D6" },
           folder: { layout: "grid" }, refresh: 500, data: o };
}

async function load(o) {
  try {
    return view(o, await fetchForecast(o));
  } catch (e) {
    sm.log(`${o.city || `${o.latitude}, ${o.longitude}`}: ${e.message || e}`);
    return view(o, null);
  }
}

function opts(p) {
  return { city: p.city, latitude: p.latitude, longitude: p.longitude, units: p.units };
}

plugin({
  description: "Weather (Open-Meteo): current temperature, a press shows an 8-day forecast",
  params: { anyOf: [{ type: "string", description: "City" }, {
    type: "object",
    additionalProperties: false,
    properties: {
      city: { type: "string", description: "City (search by name)" },
      latitude: { type: "number", description: "Latitude (instead of city)" },
      longitude: { type: "number", description: "Longitude (instead of city)" },
      units: { enum: ["celsius", "fahrenheit"], default: "celsius" },
    },
  }] },

  tile(params) {
    if (typeof params === "string") params = { city: params };
    params = params || {};
    const o = opts(params);
    // Don't wait for the network: the tile comes right away (with previous data or "loading…"), the forecast in the background.
    fetchForecast(o).catch((e) => sm.log(`${o.city || `${o.latitude}, ${o.longitude}`}: ${e.message || e}`));
    const f = last[keyOf(o)];
    return f ? view(o, f) : loadingView(o);
  },

  update(o) {
    return load(o);
  },

  // 8-day forecast, a tile per day.
  async children(o) {
    const f = await forecast(o);
    const d = f.data.daily;
    return d.time.map((day, i) => {
      const w = describe(d.weather_code[i]);
      const date = new Date(day + "T12:00:00");
      return {
        title: i === 0 ? "Today" : `${WEEKDAYS[date.getDay()]} ${date.getDate()}`,
        subtitle: `${deg(d.temperature_2m_min[i])}…${deg(d.temperature_2m_max[i])} · ${w.text}`,
        icon: { symbol: w.day, color: "#F6C453" },
        slot: GRID[i],
        open: "Weather",
      };
    });
  },
});
