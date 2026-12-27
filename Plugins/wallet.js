// "Wallet" plugin: address balance in BTC, SOL, ETH and any EVM network (L2 etc.), plus tokens.
//
// In the config:
//   { "wallet": { "chain": "btc", "address": "bc1…" } }
//   { "wallet": { "chain": "sol", "address": "…" } }
//   { "wallet": { "chain": "base", "address": "0x…" } }               — EVM network preset
//   { "wallet": { "chain": "ethereum", "address": "0x…",
//     "token": "0xA0b8…eB48", "ticker": "USDC" } }                            — ERC-20 token
//   { "wallet": { "chain": "sol", "address": "…", "token": "<mint>" } }  — SPL token
//   { "wallet": { "chain": "evm", "rpc": "https://…", "address": "0x…",
//     "ticker": "ETH", "explorer": "https://…/address/" } }                     — any EVM network
//
// The balance is converted to fiat (usd by default) at the CoinGecko rate if priceId is known.
// The address goes to public APIs (mempool.space, the network RPC node; CoinGecko gets only the coin id).
// A press opens the address in a block explorer.

const REFRESH = 5 * 60 * 1000;

const EVM = {
  ethereum: { name: "Ethereum", rpc: "https://ethereum-rpc.publicnode.com", symbol: "ETH", priceId: "ethereum", explorer: "https://etherscan.io/address/" },
  arbitrum: { name: "Arbitrum", rpc: "https://arbitrum-one-rpc.publicnode.com", symbol: "ETH", priceId: "ethereum", explorer: "https://arbiscan.io/address/" },
  optimism: { name: "Optimism", rpc: "https://optimism-rpc.publicnode.com", symbol: "ETH", priceId: "ethereum", explorer: "https://optimistic.etherscan.io/address/" },
  base: { name: "Base", rpc: "https://base-rpc.publicnode.com", symbol: "ETH", priceId: "ethereum", explorer: "https://basescan.org/address/" },
  linea: { name: "Linea", rpc: "https://linea-rpc.publicnode.com", symbol: "ETH", priceId: "ethereum", explorer: "https://lineascan.build/address/" },
  scroll: { name: "Scroll", rpc: "https://scroll-rpc.publicnode.com", symbol: "ETH", priceId: "ethereum", explorer: "https://scrollscan.com/address/" },
  zksync: { name: "zkSync", rpc: "https://mainnet.era.zksync.io", symbol: "ETH", priceId: "ethereum", explorer: "https://explorer.zksync.io/address/" },
  polygon: { name: "Polygon", rpc: "https://polygon-bor-rpc.publicnode.com", symbol: "POL", priceId: "polygon-ecosystem-token", explorer: "https://polygonscan.com/address/" },
  bsc: { name: "BNB Chain", rpc: "https://bsc-rpc.publicnode.com", symbol: "BNB", priceId: "binancecoin", explorer: "https://bscscan.com/address/" },
  avalanche: { name: "Avalanche", rpc: "https://avalanche-c-chain-rpc.publicnode.com", symbol: "AVAX", priceId: "avalanche-2", explorer: "https://snowtrace.io/address/" },
};
const SOL_RPC = "https://api.mainnet-beta.solana.com";
const CURRENCY = { usd: "$", eur: "€", gbp: "£", rub: "₽" };

// --- formatting ----------------------------------------------------------------------

/** BigInt in minimal units → a number taking decimals into account. */
function units(raw, decimals) {
  const neg = raw < 0n;
  const s = (neg ? -raw : raw).toString().padStart(decimals + 1, "0");
  const v = Number(s.slice(0, s.length - decimals) + "." + s.slice(s.length - decimals));
  return neg ? -v : v;
}

function amount(v) {
  if (v == null) return "—";
  const digits = v === 0 ? 0 : v >= 1000 ? 0 : v >= 1 ? 4 : 6;
  return v.toLocaleString("en-US", { maximumFractionDigits: digits }).replace(/,/g, " ");
}

function fiatText(v, fiat) {
  const s = v.toLocaleString("en-US", { maximumFractionDigits: v >= 100 ? 0 : 2 }).replace(/,/g, " ");
  return CURRENCY[fiat] ? CURRENCY[fiat] + s : `${s} ${fiat.toUpperCase()}`;
}

const short = (a) => (a.length > 14 ? `${a.slice(0, 6)}…${a.slice(-4)}` : a);

// --- networks ------------------------------------------------------------------------

async function rpc(url, method, params) {
  const j = await sm.http.json({ url, method: "POST", body: { jsonrpc: "2.0", id: 1, method, params } });
  if (j.error) throw new Error(`${method}: ${j.error.message || JSON.stringify(j.error)}`);
  return j.result;
}

function pad32(hexAddr) {
  return hexAddr.toLowerCase().replace(/^0x/, "").padStart(64, "0");
}

async function evmBalance(o) {
  if (!o.token) return units(BigInt(await rpc(o.rpc, "eth_getBalance", [o.address, "latest"])), 18);
  // ERC-20: balanceOf(address) and decimals()
  const call = (data) => rpc(o.rpc, "eth_call", [{ to: o.token, data }, "latest"]);
  const [bal, dec] = await Promise.all([
    call("0x70a08231" + pad32(o.address)),
    o.decimals != null ? Promise.resolve(null) : call("0x313ce567"),
  ]);
  const decimals = o.decimals != null ? o.decimals : Number(BigInt(dec));
  return units(BigInt(bal === "0x" ? "0x0" : bal), decimals);
}

async function solBalance(o) {
  if (!o.token) {
    const r = await rpc(SOL_RPC, "getBalance", [o.address]);
    return units(BigInt(r.value), 9);
  }
  // SPL: sum over all token accounts of the owner with this mint
  const r = await rpc(SOL_RPC, "getTokenAccountsByOwner", [o.address, { mint: o.token }, { encoding: "jsonParsed" }]);
  return r.value.reduce((sum, a) => sum + Number(a.account.data.parsed.info.tokenAmount.uiAmountString || 0), 0);
}

async function btcBalance(o) {
  const j = await sm.http.json(`https://mempool.space/api/address/${encodeURIComponent(o.address)}`);
  const c = j.chain_stats, m = j.mempool_stats;
  const sats = c.funded_txo_sum - c.spent_txo_sum + (m.funded_txo_sum - m.spent_txo_sum);
  return sats / 1e8;
}

async function fiatPrice(o) {
  if (!o.priceId || !o.fiat) return null;
  try {
    const j = await sm.http.json(
      `https://api.coingecko.com/api/v3/simple/price?ids=${encodeURIComponent(o.priceId)}&vs_currencies=${o.fiat}`);
    return j[o.priceId] ? j[o.priceId][o.fiat] : null;
  } catch (e) {
    sm.log(`rate ${o.priceId}: ${e.message || e}`);
    return null;
  }
}

// --- parameters ----------------------------------------------------------------------

function opts(p) {
  const chain = String(p.chain || "").toLowerCase();
  if (!p.address) throw new Error("address is required");
  const o = {
    chain, address: String(p.address), token: p.token, decimals: p.decimals,
    fiat: p.fiat === false ? null : String(p.fiat || "usd").toLowerCase(),
  };
  if (chain === "btc" || chain === "bitcoin") {
    Object.assign(o, { kind: "btc", name: "Bitcoin", symbol: "BTC", priceId: "bitcoin", explorer: "https://mempool.space/address/" });
  } else if (chain === "sol" || chain === "solana") {
    Object.assign(o, { kind: "sol", name: "Solana", symbol: p.token ? "SPL" : "SOL", priceId: p.token ? null : "solana",
      explorer: "https://solscan.io/account/" });
  } else if (EVM[chain] || chain === "evm") {
    const preset = EVM[chain] || { name: "EVM", symbol: "ETH" };
    Object.assign(o, { kind: "evm", ...preset });
    if (p.rpc) o.rpc = p.rpc;
    if (p.explorer) o.explorer = p.explorer;
    if (!o.rpc) throw new Error('chain "evm" requires rpc');
    if (p.token) Object.assign(o, { symbol: "TOKEN", priceId: null });
  } else {
    throw new Error(`unknown network "${p.chain}" (btc, sol, evm, ${Object.keys(EVM).join(", ")})`);
  }
  if (p.ticker) o.symbol = p.ticker;
  if (p.priceId !== undefined) o.priceId = p.priceId;
  return o;
}

// --- tile ----------------------------------------------------------------------------

async function load(o) {
  let balance = null, price = null, error = null;
  try {
    const get = o.kind === "btc" ? btcBalance : o.kind === "sol" ? solBalance : evmBalance;
    [balance, price] = await Promise.all([get(o), fiatPrice(o)]);
  } catch (e) {
    error = String(e.message || e);
    sm.log(`${o.name} ${short(o.address)}: ${error}`);
  }
  const subtitle = error ? "error, see log"
    : price != null ? `${fiatText(balance * price, o.fiat)} · ${short(o.address)}`
    : `${o.name} · ${short(o.address)}`;
  return {
    title: `${o.symbol} · ${o.name}`,
    subtitle,
    subtitleColor: error ? "#FF8F80" : undefined,
    icon: { text: amount(balance) },
    refresh: error ? 60000 : REFRESH,
    data: o,
  };
}

plugin({
  description: "Wallet balance: BTC, SOL, ETH and EVM networks (L2), ERC-20 and SPL tokens",
  params: {
    type: "object",
    additionalProperties: false,
    properties: {
      chain: {
        type: "string",
        description: `Network: btc, sol, evm (with rpc) or a preset: ${Object.keys(EVM).join(", ")}`,
        examples: ["btc", "sol", "evm", ...Object.keys(EVM)],
      },
      address: { type: "string", description: "Wallet address" },
      token: { type: "string", description: "ERC-20 contract or SPL token mint (optional)" },
      decimals: { type: "number", description: "Token decimals (default: from the contract)" },
      ticker: { type: "string", description: "Coin or token ticker (ETH, USDC…)" },
      rpc: { type: "string", description: "Custom RPC node (required for chain: evm)" },
      explorer: { type: "string", description: "Explorer link the address is appended to" },
      priceId: { type: ["string", "null"], description: "CoinGecko coin id for fiat conversion" },
      fiat: { type: ["string", "boolean"], default: "usd", description: "Conversion currency; false disables conversion" },
    },
    required: ["chain", "address"],
  },

  tile(params) {
    if (!params || typeof params !== "object") throw new Error("wallet: an object { chain, address } is required");
    return load(opts(params));
  },

  update(o) {
    return load(o);
  },

  activate(o) {
    if (o.explorer) sm.open(o.explorer + o.address);
  },
});
