// nuke_frontend/src/pages/market/MarketLine.tsx
import { useCallback, useEffect, useMemo, useRef, useState } from "react";

// stub:../../lib/supabase
var supabase = {};

// nuke_frontend/src/pages/market/MarketLine.tsx
import { Fragment, jsx, jsxs } from "react/jsx-runtime";
var MARKET_RANGES = [
  { key: "1w", label: "1W" },
  { key: "1m", label: "1M" },
  { key: "3m", label: "3M" },
  { key: "1y", label: "1Y" },
  { key: "5y", label: "5Y" },
  { key: "all", label: "ALL" }
];
var isMarketRange = (v) => MARKET_RANGES.some((r) => r.key === v);
var isShortRange = (r) => r === "1w" || r === "1m" || r === "3m";
var num = (x) => typeof x === "number" && Number.isFinite(x) ? x : typeof x === "string" && x.trim() !== "" && Number.isFinite(Number(x)) ? Number(x) : null;
var str = (x) => typeof x === "string" && x ? x : null;
function points(raw) {
  if (!Array.isArray(raw)) return [];
  return raw.flatMap((r) => {
    if (!Array.isArray(r) || typeof r[0] !== "string") return [];
    return [{ day: r[0], n: num(r[1]) ?? 0, usd: num(r[2]) ?? 0, paceN: num(r[3]), paceUsd: num(r[4]) }];
  });
}
function parsePaceSeries(value) {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  const v = value;
  const ranges = {};
  const rr = v.ranges && typeof v.ranges === "object" ? v.ranges : {};
  for (const { key } of MARKET_RANGES) {
    const r = rr[key];
    if (!r || typeof r !== "object" || !str(r.start)) continue;
    ranges[key] = {
      start: str(r.start),
      end: str(r.end) ?? str(r.start),
      paceNStart: num(r.pace_n_start),
      paceNEnd: num(r.pace_n_end),
      paceUsdStart: num(r.pace_usd_start),
      paceUsdEnd: num(r.pace_usd_end),
      changeN: num(r.change_n),
      changeUsd: num(r.change_usd),
      sold: num(r.sold) ?? 0,
      usd: num(r.usd) ?? 0,
      enough: r.enough === true
    };
  }
  return {
    houses: Array.isArray(v.houses) ? v.houses.filter((h) => typeof h === "string") : [],
    asOf: str(v.as_of),
    settlingFrom: str(v.settling_from),
    lastSettled: str(v.last_settled),
    windowDays: num(v.window_days) ?? 30,
    days: points(v.days),
    weeks: points(v.weeks),
    ranges
  };
}
var cache = /* @__PURE__ */ new Map();
function readPaceSeries(brand, familyKey) {
  const key = `${brand ?? ""}|${familyKey ?? ""}`;
  let read = cache.get(key);
  if (!read) {
    read = Promise.resolve().then(() => supabase.rpc("market_pace_series", { p_brand: brand, p_family_key: familyKey })).then(({ data, error }) => error ? null : parsePaceSeries(data), () => null);
    read.then((r) => {
      if (!r) cache.delete(key);
    });
    cache.set(key, read);
  }
  return read;
}
function useMarketPace(brand, familyKey) {
  const [state, setState] = useState({ key: "", data: null, done: false });
  const key = `${brand ?? ""}|${familyKey ?? ""}`;
  useEffect(() => {
    let live = true;
    readPaceSeries(brand, familyKey).then((data) => {
      if (live) setState({ key, data, done: true });
    });
    return () => {
      live = false;
    };
  }, [brand, familyKey, key]);
  return { data: state.data, loading: state.key !== key };
}
function visiblePoints(s, range) {
  const r = s.ranges[range];
  const start = r?.start ?? null;
  const src = range === "5y" || range === "all" ? s.weeks : s.days;
  const tail = range === "5y" || range === "all" ? s.days.filter((p) => s.settlingFrom != null && p.day >= s.settlingFrom) : [];
  return [...src, ...tail].filter((p) => start == null || p.day >= start);
}
var money = (n) => n >= 1e9 ? `$${(n / 1e9).toFixed(1)}B` : n >= 1e6 ? `$${(n / 1e6).toFixed(n >= 1e8 ? 0 : 1)}M` : n >= 1e3 ? `$${Math.round(n / 1e3)}K` : `$${Math.round(n)}`;
var paceText = (v, m) => v == null ? "\u2014" : m === "usd" ? `${money(v)}/day` : `${v >= 10 ? Math.round(v).toLocaleString("en-US") : v.toFixed(1)} sales/day`;
var changeText = (c) => c == null ? "" : Math.round(c * 1e3) === 0 ? "0.0%" : `${c > 0 ? "\u25B2" : "\u25BC"}${Math.abs(c * 100).toFixed(Math.abs(c) < 0.1 ? 1 : 0)}%`;
var dayLabel = (d, withYear = false) => {
  const t = /* @__PURE__ */ new Date(`${d}T00:00:00Z`);
  return t.toLocaleDateString("en-US", { month: "short", day: "numeric", ...withYear ? { year: "numeric" } : {}, timeZone: "UTC" });
};
var GAP = 6;
var heights = (width) => width < 520 ? { H_LINE: 96, H_VOL: 24 } : { H_LINE: 150, H_VOL: 36 };
function MarketLine({ brand, familyKey, scopeLabel, range, onRange }) {
  const { data, loading } = useMarketPace(brand, familyKey);
  const [measure, setMeasure] = useState("sales");
  const [pin, setPin] = useState(null);
  const boxRef = useRef(null);
  const [width, setWidth] = useState(640);
  useEffect(() => {
    const el = boxRef.current;
    if (!el || typeof ResizeObserver === "undefined") return;
    const ro = new ResizeObserver(([e]) => setWidth(Math.max(240, Math.round(e.contentRect.width))));
    ro.observe(el);
    return () => ro.disconnect();
  }, [data != null]);
  useEffect(() => setPin(null), [range, brand, familyKey, measure]);
  const pts = useMemo(() => data ? visiblePoints(data, range) : [], [data, range]);
  const { H_LINE, H_VOL } = heights(width);
  const val = useCallback((p) => measure === "usd" ? p.paceUsd : p.paceN, [measure]);
  const vol = useCallback((p) => measure === "usd" ? p.usd : p.n, [measure]);
  const geo = useMemo(() => {
    if (pts.length < 2) return null;
    const vals = pts.map(val).filter((v) => v != null);
    if (!vals.length) return null;
    let lo = Math.min(...vals), hi = Math.max(...vals);
    if (hi === lo) {
      hi += Math.max(1, hi * 0.05);
      lo = Math.max(0, lo - Math.max(1, lo * 0.05));
    }
    const pad = (hi - lo) * 0.08;
    lo = Math.max(0, lo - pad);
    hi += pad;
    const vmax = Math.max(1, ...pts.map(vol));
    const step = width / (pts.length - 1);
    const x = (i) => i * step;
    const y = (v) => H_LINE - (v - lo) / (hi - lo) * H_LINE;
    let path = "";
    pts.forEach((p, i) => {
      const v = val(p);
      if (v == null) return;
      path += `${path ? "L" : "M"}${x(i).toFixed(1)},${y(v).toFixed(1)}`;
    });
    const settleIdx = data?.settlingFrom ? pts.findIndex((p) => p.day >= data.settlingFrom) : -1;
    return { lo, hi, vmax, step, x, y, path, settleIdx };
  }, [pts, val, vol, width, data?.settlingFrom, H_LINE]);
  const indexAt = useCallback((clientX) => {
    const el = boxRef.current;
    if (!el || !geo) return null;
    const rect = el.getBoundingClientRect();
    return Math.max(0, Math.min(pts.length - 1, Math.round((clientX - rect.left) / geo.step)));
  }, [geo, pts.length]);
  const dragging = useRef(false);
  const onDown = (e) => {
    dragging.current = true;
    e.currentTarget.setPointerCapture?.(e.pointerId);
    setPin(indexAt(e.clientX));
  };
  const onMove = (e) => {
    if (dragging.current || e.pointerType === "mouse") setPin(indexAt(e.clientX));
  };
  const onUp = () => {
    dragging.current = false;
  };
  const onKey = (e) => {
    if (!pts.length) return;
    if (e.key === "ArrowLeft" || e.key === "ArrowRight") {
      e.preventDefault();
      const cur = pin ?? pts.length - 1;
      setPin(Math.max(0, Math.min(pts.length - 1, cur + (e.key === "ArrowLeft" ? -1 : 1))));
    } else if (e.key === "Escape") setPin(null);
  };
  if (!data && !loading) return null;
  const r = data?.ranges[range];
  const latest = r ? measure === "usd" ? r.paceUsdEnd : r.paceNEnd : null;
  const change = r ? measure === "usd" ? r.changeUsd : r.changeN : null;
  const pinned = pin != null ? pts[pin] : null;
  const pinnedSettling = !!(pinned && data?.settlingFrom && pinned.day >= data.settlingFrom);
  const weekly = range === "5y" || range === "all";
  const houses = data?.houses.join(", ") ?? "";
  return /* @__PURE__ */ jsxs("section", { className: "market-line", "aria-label": `${scopeLabel} market line`, children: [
    /* @__PURE__ */ jsxs("div", { className: "market-line__head", children: [
      /* @__PURE__ */ jsx("div", { className: "market-line__face", "aria-live": "polite", children: pinned ? /* @__PURE__ */ jsxs(Fragment, { children: [
        /* @__PURE__ */ jsx("span", { className: "market-line__value", children: pinnedSettling ? `${pinned.n} sold` : paceText(val(pinned), measure) }),
        /* @__PURE__ */ jsxs("span", { className: "market-line__sub", children: [
          dayLabel(pinned.day, true),
          " \xB7 ",
          pinnedSettling ? "settling: lots ended and not all landed" : `${measure === "usd" ? money(pinned.usd) : pinned.n.toLocaleString("en-US")} ${measure === "usd" ? "sold" : "sales"} ${weekly ? "that week" : "that day"}`
        ] })
      ] }) : /* @__PURE__ */ jsxs(Fragment, { children: [
        /* @__PURE__ */ jsx("span", { className: "market-line__value", children: paceText(latest, measure) }),
        /* @__PURE__ */ jsxs("span", { className: "market-line__sub", children: [
          r && !r.enough ? /* @__PURE__ */ jsx("span", { className: "market-line__few", children: "too few to tell" }) : change != null && /* @__PURE__ */ jsx("span", { className: "market-line__change", children: changeText(change) }),
          r ? ` ${MARKET_RANGES.find((x) => x.key === range)?.label} \xB7 ${data.windowDays}-day average to ${dayLabel(r.end)}` : ""
        ] })
      ] }) }),
      /* @__PURE__ */ jsxs("div", { className: "market-line__controls", children: [
        /* @__PURE__ */ jsx("div", { className: "market-line__seg", role: "group", "aria-label": "Measure", children: ["sales", "usd"].map((m) => /* @__PURE__ */ jsx("button", { type: "button", "aria-pressed": measure === m, onClick: () => setMeasure(m), children: m === "sales" ? "Sales" : "Dollars" }, m)) }),
        /* @__PURE__ */ jsx("div", { className: "market-line__seg", role: "group", "aria-label": "Range", children: MARKET_RANGES.map((x) => /* @__PURE__ */ jsx("button", { type: "button", "aria-pressed": range === x.key, onClick: () => onRange(x.key), children: x.label }, x.key)) })
      ] })
    ] }),
    /* @__PURE__ */ jsx(
      "div",
      {
        ref: boxRef,
        className: "market-line__plot",
        tabIndex: 0,
        role: "img",
        "aria-label": `${scopeLabel}: ${paceText(latest, measure)}${change != null && r?.enough ? `, ${changeText(change)} over ${range.toUpperCase()}` : ""}. Arrow keys read each day.`,
        onPointerDown: onDown,
        onPointerMove: onMove,
        onPointerUp: onUp,
        onPointerCancel: onUp,
        onPointerLeave: (e) => {
          if (e.pointerType === "mouse" && !dragging.current) setPin(null);
        },
        onKeyDown: onKey,
        children: geo ? /* @__PURE__ */ jsxs("svg", { width, height: H_LINE + GAP + H_VOL, viewBox: `0 0 ${width} ${H_LINE + GAP + H_VOL}`, "aria-hidden": "true", children: [
          geo.settleIdx >= 0 && /* @__PURE__ */ jsx(
            "rect",
            {
              className: "market-line__settling",
              x: Math.max(0, geo.x(geo.settleIdx) - geo.step / 2),
              y: 0,
              width: width - Math.max(0, geo.x(geo.settleIdx) - geo.step / 2),
              height: H_LINE + GAP + H_VOL
            }
          ),
          [geo.lo, (geo.lo + geo.hi) / 2, geo.hi].map((v, i) => /* @__PURE__ */ jsxs("g", { children: [
            /* @__PURE__ */ jsx("line", { className: "market-line__grid", x1: 0, x2: width, y1: geo.y(v), y2: geo.y(v) }),
            /* @__PURE__ */ jsx("text", { className: "market-line__tick", x: width - 2, y: Math.max(10, geo.y(v) - 3), textAnchor: "end", children: measure === "usd" ? money(v) : v >= 10 ? Math.round(v) : v.toFixed(1) })
          ] }, i)),
          /* @__PURE__ */ jsx("path", { className: "market-line__path", d: geo.path }),
          pts.map((p, i) => {
            const h = vol(p) / geo.vmax * H_VOL;
            const bw = Math.max(1, geo.step - (geo.step > 4 ? 1 : 0));
            return h > 0 ? /* @__PURE__ */ jsx("rect", { className: "market-line__bar", x: geo.x(i) - bw / 2, y: H_LINE + GAP + H_VOL - h, width: bw, height: h }, p.day) : null;
          }),
          pin != null && pts[pin] && /* @__PURE__ */ jsxs("g", { children: [
            /* @__PURE__ */ jsx("line", { className: "market-line__cross", x1: geo.x(pin), x2: geo.x(pin), y1: 0, y2: H_LINE + GAP + H_VOL }),
            val(pts[pin]) != null && /* @__PURE__ */ jsx("circle", { className: "market-line__dot", cx: geo.x(pin), cy: geo.y(val(pts[pin])), r: 4 })
          ] })
        ] }) : /* @__PURE__ */ jsx("div", { className: "market-line__empty", style: { height: H_LINE + GAP + H_VOL }, children: loading ? "reading\u2026" : "no measured sales in this range" })
      }
    ),
    /* @__PURE__ */ jsxs("div", { className: "market-line__foot", children: [
      /* @__PURE__ */ jsx("span", { children: pts[0] ? dayLabel(pts[0].day, true) : "" }),
      /* @__PURE__ */ jsxs("span", { children: [
        houses ? `measured at ${houses}` : "",
        data?.settlingFrom ? ` \xB7 settling from ${dayLabel(data.settlingFrom)}` : ""
      ] }),
      /* @__PURE__ */ jsx("span", { children: pts.length ? dayLabel(pts[pts.length - 1].day, true) : "" })
    ] })
  ] });
}
export {
  MARKET_RANGES,
  changeText,
  MarketLine as default,
  isMarketRange,
  isShortRange,
  paceText,
  parsePaceSeries,
  readPaceSeries,
  useMarketPace,
  visiblePoints
};
