// "Weather" plugin (Open-Meteo, no key).
//
// In the config:
//   { "weather": "Berlin" }
//   { "weather": { "latitude": 52.52, "longitude": 13.41, "units": "fahrenheit" } }
//
// Tile: current temperature and conditions. A press opens a submenu with an 8-day forecast;
// a press on a day opens the Weather app.
// The tile is drawn at once from the latest forecast; a fresh one comes in the background and
// the tile is redrawn when it arrives (sm.menu.redraw).

const REFRESH = 10 * 60 * 1000;
// A forecast fetched this recently is not fetched again (weather changes slowly).
const FRESH_MS = 5 * 60 * 1000;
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

function view(o, f) {
  if (!f) {
    return { title: o.city || "Weather", subtitle: "no data", icon: { symbol: "cloud", color: "#A9A3D6" },
             folder: true, refresh: 60000, data: o };
  }
  const c = f.data.current;
  const d = describe(c.weather_code);
  const daily = f.data.daily;
  return {
    title: f.place.name,
    subtitle: `${d.text} · ${deg(daily.temperature_2m_min[0])}…${deg(daily.temperature_2m_max[0])}`,
    icon: { text: deg(c.temperature_2m) },
    folder: true,
    refresh: REFRESH,
    data: o,
  };
}

// Per tile: the latest forecast and when it came, whether the last fetch failed, the fetch in flight.
const last = {};
const lastAt = {};
const failed = {};
const inflight = {};
const keyOf = (o) => JSON.stringify(o);
const where = (o) => o.city || `${o.latitude}, ${o.longitude}`;

function fetchForecast(o) {
  const k = keyOf(o);
  if (!inflight[k]) {
    inflight[k] = forecast(o)
      .then((f) => { last[k] = f; lastAt[k] = Date.now(); failed[k] = false; },
            (e) => { failed[k] = true; sm.log(`${where(o)}: ${e.message || e}`); })
      .finally(() => { delete inflight[k]; });
  }
  return inflight[k];
}

// Fresh data: the running fetch, nothing if the forecast is recent enough, otherwise a new fetch.
function fresh(o) {
  const k = keyOf(o);
  if (inflight[k]) return inflight[k];
  if (last[k] && Date.now() - lastAt[k] < FRESH_MS) return Promise.resolve();
  return fetchForecast(o);
}

function loadingView(o) {
  return { title: o.city || "Weather", subtitle: "loading…", icon: { symbol: "cloud", color: "#A9A3D6" },
           folder: true, refresh: REFRESH, data: o };
}

// The tile from what is known now: the latest forecast (even if a newer fetch failed), "no data" or "loading…".
function current(o) {
  const k = keyOf(o);
  return last[k] ? view(o, last[k]) : failed[k] ? view(o, null) : loadingView(o);
}

// What the host drew last per tile, so a redraw is asked for only when the tile would change
// (a redraw calls update() again, which must not loop).
const shown = {};
const tileKey = (t) => JSON.stringify([t.title, t.subtitle, t.icon]);

function show(o) {
  const t = current(o);
  shown[keyOf(o)] = tileKey(t);
  return t;
}

function redrawIfChanged(o) {
  if (tileKey(current(o)) !== shown[keyOf(o)]) sm.menu.redraw();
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
    // Don't wait for the network: the tile comes right away (with the previous forecast or "loading…"),
    // the forecast in the background, then a redraw if it changed the tile.
    fresh(o).then(() => redrawIfChanged(o));
    return show(o);
  },

  async update(o) {
    await fresh(o);
    return show(o);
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
