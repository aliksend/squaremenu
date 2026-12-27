// "Crypto" plugin: price, 24-hour change and a chart (CoinGecko data, no key).
//
// In the config:
//   { "crypto": "bitcoin" }
//   { "crypto": { "coin": "ethereum", "currency": "eur", "days": 7, "chart": true } }
//
// coin is the CoinGecko coin id (bitcoin, ethereum, solana, the-open-network…).
// A press opens the coin page on coingecko.com.
// The free CoinGecko API strictly limits the request rate: prices of all tiles
// are requested in one request once a minute, charts once every 15 minutes.
// The chart appears with the next tile refresh (via refresh).

const API = "https://api.coingecko.com/api/v3";
const PRICE_REFRESH = 60 * 1000;
const CHART_REFRESH = 15 * 60 * 1000;

const SYMBOLS = { bitcoin: "BTC", ethereum: "ETH", solana: "SOL", tether: "USDT", "the-open-network": "TON",
  ripple: "XRP", dogecoin: "DOGE", cardano: "ADA", litecoin: "LTC", tron: "TRX", monero: "XMR" };
const CURRENCY = { usd: "$", eur: "€", gbp: "£", rub: "₽", jpy: "¥", cny: "¥" };

// Latest data per coin: { price, change, chart: [numbers], chartAt, error }.
const state = {};

function opts(p) {
  if (p.apiKey) apiKey = p.apiKey;
  return {
    coin: String(p.coin || "").toLowerCase(),
    currency: String(p.currency || "usd").toLowerCase(),
    days: p.days || 1,
    chart: p.chart !== false,
  };
}

function formatPrice(v, currency) {
  if (v == null) return "…";
  const digits = v >= 1000 ? 0 : v >= 1 ? 2 : 4;
  const s = v.toLocaleString("en-US", { minimumFractionDigits: digits, maximumFractionDigits: digits }).replace(/,/g, " ");
  const sym = CURRENCY[currency];
  return sym ? sym + s : s + " " + currency.toUpperCase();
}

// Chart line in the lower part of the tile (viewBox 100×100, stretched to the tile).
function sparkline(values, up) {
  if (!values || values.length < 2) return null;
  const min = Math.min(...values), max = Math.max(...values);
  const span = max - min || 1;
  const top = 80, bottom = 98;
  const pts = values.map((v, i) => {
    const x = (i / (values.length - 1)) * 100;
    const y = bottom - ((v - min) / span) * (bottom - top);
    return `${x.toFixed(2)},${y.toFixed(2)}`;
  });
  const color = up ? "#4FD8B8" : "#FF8F80";
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100" preserveAspectRatio="none" width="152" height="152">` +
    `<polygon points="0,100 ${pts.join(" ")} 100,100" fill="${color}" fill-opacity="0.12"/>` +
    `<polyline points="${pts.join(" ")}" fill="none" stroke="${color}" stroke-width="1.6" stroke-opacity="0.9" ` +
    `vector-effect="non-scaling-stroke" stroke-linejoin="round"/></svg>`;
}

// No more than ~48 points: the chart is small.
function downsample(values, n) {
  if (values.length <= n) return values;
  const out = [];
  for (let i = 0; i < n; i++) out.push(values[Math.round((i * (values.length - 1)) / (n - 1))]);
  return out;
}

// --- CoinGecko requests within the free API limits -----------------------------------
// Prices of all tiles are merged into one request; charts go one by one with a pause
// and are cached; after a 429 response requests are paused for a minute.

let apiKey = null;               // demo key (optional): the apiKey parameter of any tile
let blockedUntil = 0;
const CHART_GAP = 3000;
let chartChain = Promise.resolve();

async function cg(path) {
  if (Date.now() < blockedUntil) throw new Error("CoinGecko rate limit, pausing");
  const headers = apiKey ? { "x-cg-demo-api-key": apiKey } : {};
  const r = await sm.http.request({ url: API + path, headers });
  if (r.status === 429) {
    blockedUntil = Date.now() + 60000;
    throw new Error("CoinGecko rate limit (429), pausing for 60 s");
  }
  if (r.status < 200 || r.status >= 300) throw new Error(`HTTP ${r.status}`);
  return JSON.parse(r.body);
}

let batch = null;
function price(coin, currency) {
  if (!batch) {
    const b = { coins: new Set(), currencies: new Set() };
    b.promise = sm.sleep(150).then(() => {
      batch = null;
      return cg(`/simple/price?ids=${[...b.coins].map(encodeURIComponent).join(",")}` +
        `&vs_currencies=${[...b.currencies].join(",")}&include_24hr_change=true`);
    });
    batch = b;
  }
  batch.coins.add(coin);
  batch.currencies.add(currency);
  return batch.promise.then((j) => j[coin]);
}

function chart(o) {
  const run = chartChain.then(async () => {
    const c = await cg(`/coins/${encodeURIComponent(o.coin)}/market_chart?vs_currency=${o.currency}&days=${o.days}`);
    return downsample((c.prices || []).map((p) => p[1]), 48);
  });
  // The pause comes before the next chart request, not before returning the result.
  chartChain = run.catch(() => {}).then(() => sm.sleep(CHART_GAP));
  return run;
}

async function load(o) {
  const s = (state[o.coin + o.currency + o.days] ||= {});
  try {
    const row = await price(o.coin, o.currency);
    if (!row) throw new Error(`coin "${o.coin}" not found on CoinGecko`);
    s.price = row[o.currency];
    s.change = row[`${o.currency}_24h_change`];
    s.error = null;
  } catch (e) {
    s.error = String(e.message || e);
    sm.log(`${o.coin}: ${s.error}`);
  }
  if (o.chart && !s.error && (!s.chartAt || Date.now() - s.chartAt > CHART_REFRESH)) {
    s.chartAt = Date.now();
    chart(o).then((v) => { s.chart = v; }).catch((e) => {
      s.chartAt = Date.now() - CHART_REFRESH + 60000; // retry in a minute
      sm.log(`${o.coin}: chart: ${e.message || e}`);
    });
  }
  return s;
}

function view(o, s) {
  const up = (s.change ?? 0) >= 0;
  const title = SYMBOLS[o.coin] || o.coin;
  let subtitle;
  if (s.error && s.price == null) subtitle = "no data";
  else if (s.price == null) subtitle = "loading…";
  else if (s.change != null) subtitle = `${up ? "▲" : "▼"} ${Math.abs(s.change).toFixed(2)}% · ${o.days === 1 ? "24h" : o.days + "d"}`;
  const chart = o.chart ? sparkline(s.chart, up) : null;
  return {
    title,
    subtitle,
    subtitleColor: s.change == null ? undefined : up ? "#4FD8B8" : "#FF8F80",
    icon: { text: s.price == null ? "—" : formatPrice(s.price, o.currency) },
    background: chart ? { svg: chart } : undefined,
    refresh: s.price == null && !s.error ? 500 : s.error ? 15000 : o.chart && !s.chart ? 5000 : PRICE_REFRESH,
    data: o,
  };
}

plugin({
  description: "Crypto price and chart (CoinGecko)",
  params: { anyOf: [{ type: "string", description: "CoinGecko coin id" }, {
    type: "object",
    additionalProperties: false,
    properties: {
      coin: { type: "string", description: "CoinGecko coin id: bitcoin, ethereum, solana…" },
      currency: { type: "string", default: "usd", description: "Currency: usd, eur, gbp…" },
      days: { type: "number", default: 1, description: "Chart period in days" },
      chart: { type: "boolean", default: true, description: "Show the chart" },
      apiKey: { type: "string", description: "CoinGecko demo key (optional; raises the rate limit)" },
    },
    required: ["coin"],
  }] },

  async tile(params) {
    if (typeof params === "string") params = { coin: params };
    params = params || {};
    const o = opts(params);
    if (!o.coin) throw new Error("the coin parameter is required");
    // Don't wait for the network: the tile comes right away, the price in the background (updated via refresh).
    load(o);
    return view(o, state[o.coin + o.currency + o.days] || {});
  },

  async update(o) {
    return view(o, await load(o));
  },

  activate(o) {
    sm.open(`https://www.coingecko.com/en/coins/${encodeURIComponent(o.coin)}`);
  },
});
