// Static scanner for SwiftUI interaction sites. Pure functions: no I/O, no git, no network.
//   scanSwift(source, relPath) -> control rows (see ControlRow in README.md)
// It is a heuristic, not a Swift parser: it masks comments and string literals, finds the call sites of
// controls and presenters, measures each site's argument/closure region with bracket matching, and reads role
// and style from that region (buttonStyle, glassEffect, SF Symbol, label text, toolbar placement, what encloses it).
// Every classification is a guess the registry stores with its evidence (label, symbol, placement, context), so a
// wrong guess is visible in the row and fixable in one place here.

// ---- masking -------------------------------------------------------------------------------------------------
// Returns `code`: same length as the source, comments blanked, string-literal contents blanked (quotes kept).
export function maskSwift(src) {
  const out = src.split('');
  const n = src.length;
  let i = 0;
  const blank = (a, b) => { for (let k = a; k < b; k++) if (out[k] !== '\n') out[k] = ' '; };
  while (i < n) {
    const c = src[i], d = src[i + 1];
    if (c === '/' && d === '/') { let j = i; while (j < n && src[j] !== '\n') j++; blank(i, j); i = j; continue; }
    if (c === '/' && d === '*') {
      let depth = 1, j = i + 2;
      while (j < n && depth > 0) { if (src[j] === '/' && src[j + 1] === '*') { depth++; j += 2; } else if (src[j] === '*' && src[j + 1] === '/') { depth--; j += 2; } else j++; }
      blank(i, j); i = j; continue;
    }
    if (c === '"' || (c === '#' && /^#+"/.test(src.slice(i, i + 12)))) {
      let hashes = 0; let j = i;
      while (src[j] === '#') { hashes++; j++; }
      const triple = src.startsWith('"""', j);
      const open = triple ? 3 : 1;
      const close = '"'.repeat(open) + '#'.repeat(hashes);
      j += open;
      const start = j;
      while (j < n) {
        if (hashes === 0 && src[j] === '\\') {
          if (src[j + 1] === '(') { // interpolation: skip balanced parens, blank them
            let depth = 1; j += 2;
            while (j < n && depth > 0) { if (src[j] === '(') depth++; else if (src[j] === ')') depth--; j++; }
            continue;
          }
          j += 2; continue;
        }
        if (src.startsWith(close, j)) break;
        if (!triple && src[j] === '\n') break; // unterminated
        j++;
      }
      blank(start, j); i = j + close.length; continue;
    }
    i++;
  }
  return out.join('');
}

// ---- region measurement ----------------------------------------------------------------------------------------
const OPEN = { '(': ')', '[': ']', '{': '}' };
function matchClose(code, i) { // code[i] is an opener; returns index just past its closer, or -1
  let depth = 0;
  for (let j = i; j < code.length; j++) {
    const ch = code[j];
    if (ch === '(' || ch === '[' || ch === '{') depth++;
    else if (ch === ')' || ch === ']' || ch === '}') { depth--; if (depth === 0) return j + 1; if (depth < 0) return -1; }
  }
  return -1;
}
function skipWs(code, i) { while (i < code.length && /\s/.test(code[i])) i++; return i; }
// From the start of a call (at its name), return { core, chain }: core = end of arguments and trailing closures,
// chain = end of the `.modifier(...)` chain that follows. Context (what encloses what) uses core only.
export function measure(code, start) {
  let i = start;
  // skip the callee token(s): identifier, dots, generics
  while (i < code.length && /[\w.<>?!]/.test(code[i])) i++;
  let core = i;
  for (;;) {
    let j = skipWs(code, core);
    if (code[j] === '(' && j - core < 3 && !/\n\s*\n/.test(code.slice(core, j))) { const e = matchClose(code, j); if (e < 0) break; core = e; continue; }
    if (code[j] === '{') { const e = matchClose(code, j); if (e < 0) break; core = e; continue; }
    const lab = /^[A-Za-z_]\w*\s*:\s*\{/.exec(code.slice(j, j + 60)); // `label: {`
    if (lab && /[}]/.test(code[core - 1] || '')) { const b = j + lab[0].length - 1; const e = matchClose(code, b); if (e < 0) break; core = e; continue; }
    break;
  }
  let chain = core;
  for (;;) {
    let j = skipWs(code, chain);
    const m = /^\.[A-Za-z_]\w*/.exec(code.slice(j, j + 80));
    if (!m) break;
    let e = j + m[0].length;
    const k = skipWs(code, e);
    if (code[k] === '(' && k - e < 2) { const c = matchClose(code, k); if (c < 0) break; e = c; }
    // trailing closure on a modifier, e.g. .sheet(...) { }, .overlay { }
    for (;;) { const k2 = skipWs(code, e); if (code[k2] === '{') { const c = matchClose(code, k2); if (c < 0) break; e = c; } else break; }
    chain = e;
    if (chain - start > 20000) break;
  }
  return { core, chain };
}

// ---- helpers -----------------------------------------------------------------------------------------------------
function lineIndex(src) { const a = [0]; for (let i = 0; i < src.length; i++) if (src[i] === '\n') a.push(i + 1); return a; }
function lineOf(idx, off) { let lo = 0, hi = idx.length - 1; while (lo < hi) { const m = (lo + hi + 1) >> 1; if (idx[m] <= off) lo = m; else hi = m - 1; } return lo + 1; }
const lit = (src, code, from, to) => { // first string literal in [from,to) read from the original source
  const seg = code.slice(from, to); const m = /"/.exec(seg); if (!m) return null;
  const a = from + m.index; const b = code.indexOf('"', a + 1); if (b < 0 || b > to) return null;
  const s = src.slice(a + 1, b); return s.length ? s : null;
};

export function screenOf(rel) {
  const p = rel.replace(/^.*Sources\/NukeCapture\//, '').replace(/\.swift$/, '');
  return p;
}

// ---- site finders ----------------------------------------------------------------------------------------------
// kind -> regex on masked code. `\b` + lookbehind keeps `.Button`, `MyButton` out.
const SITES = [
  ['Button', /(?<![\w.])Button\s*[({]/g],
  ['Menu', /(?<![\w.])Menu\s*[({]/g],
  ['NavigationLink', /(?<![\w.])NavigationLink\s*[({]/g],
  ['ShareLink', /(?<![\w.])ShareLink\s*\(/g],
  ['Link', /(?<![\w.])Link\s*\(/g],
  ['Picker', /(?<![\w.])Picker\s*\(/g],
  ['Toggle', /(?<![\w.])Toggle\s*[({]/g],
  ['Stepper', /(?<![\w.])Stepper\s*[({]/g],
  ['Slider', /(?<![\w.])Slider\s*\(/g],
  ['DatePicker', /(?<![\w.])DatePicker\s*\(/g],
  ['ToolbarItem', /(?<![\w.])ToolbarItem(?:Group)?\s*[({]/g],
  ['sheet', /\.sheet\s*\(/g],
  ['fullScreenCover', /\.fullScreenCover\s*\(/g],
  ['popover', /\.popover\s*\(/g],
  ['alert', /\.alert\s*\(/g],
  ['confirmationDialog', /\.confirmationDialog\s*\(/g],
  ['contextMenu', /\.contextMenu\b/g],
  ['inspector', /\.inspector\s*\(/g],
  ['navigationDestination', /\.navigationDestination\s*\(/g],
  ['swipeActions', /\.swipeActions\b/g],
  ['DragGesture', /(?<![\w.])(?:DragGesture|MagnifyGesture|MagnificationGesture)\s*\(/g],
  ['onTapGesture', /\.onTapGesture\b/g],
  ['onLongPressGesture', /\.onLongPressGesture\b/g],
  ['refreshable', /\.refreshable\b/g],
  ['searchable', /\.searchable\s*\(/g],
  ['tabViewPage', /\.tabViewStyle\s*\(\s*\.page\b/g],
  ['backHidden', /\.navigationBarBackButtonHidden\b/g],
  ['UIActivityViewController', /(?<![\w.])UIActivityViewController\s*\(/g],
  ['NukeLoadFailed', /(?<![\w.])NukeLoadFailed\s*[({]/g],
  ['VehicleDetailView', /(?<![\w.])VehicleDetailView\s*\(/g],
];
const PRESENTERS = new Set(['sheet', 'fullScreenCover', 'popover', 'inspector']);

function findSites(code) {
  const sites = [];
  for (const [kind, re] of SITES) {
    re.lastIndex = 0; let m;
    while ((m = re.exec(code))) {
      if (kind === 'VehicleDetailView' && /\bstruct\s+$/.test(code.slice(Math.max(0, m.index - 12), m.index))) continue;
      const nameAt = kind.startsWith('.') ? m.index : m.index;
      const { core, chain } = measure(code, kind === 'tabViewPage' ? m.index : nameAt);
      sites.push({ kind, start: m.index, core, chain });
    }
  }
  sites.sort((a, b) => a.start - b.start || a.core - b.core);
  return sites;
}

const TRAILING = new Set(['topBarTrailing', 'confirmationAction', 'primaryAction', 'navigationBarTrailing', 'automatic', 'trailing']);
const LEADING = new Set(['topBarLeading', 'cancellationAction', 'navigationBarLeading', 'leading']);

function placementOf(codeSeg) {
  const m = /placement\s*:\s*\.(\w+)/.exec(codeSeg); return m ? m[1] : null;
}
const FILTER_SYMBOLS = /^(slider\.horizontal\.3|line\.3\.horizontal\.decrease(\.circle(\.fill)?)?|line\.horizontal\.3\.decrease(\.circle(\.fill)?)?|slider\.horizontal\.below\.rectangle)$/;
const FILTER_HINT = /(filter|lens|sort|scope|range|window|period|segment|mode|tune|facet|group by|color by)/i;
const BACK_ACTION = /(dismiss\s*\(|stepBack|goBack|popLevel|\bback\b|\.removeLast|path\.)/i;
const CLOSE_ACTION = /(dismiss\s*\(|\bclose\w*\s*\(|isPresented\s*=\s*false|\bshow\w*\s*=\s*false|onClose|onDismiss)/;

// ---- classification --------------------------------------------------------------------------------------------
function buttonStyleOf(seg) {
  const m = /\.buttonStyle\s*\(\s*([^)]*?)\s*\)/.exec(seg); if (!m) return null;
  let s = m[1].replace(/^\./, '').replace(/\(\)$/, ''); return s || null;
}

function classifyButtonish({ kind, src, code, site, ctx, label, symbol, core, chain, placement, swap }) {
  const seg = code.slice(site.start, chain);
  const coreSeg = code.slice(site.start, core);
  const bstyle = buttonStyleOf(code.slice(core, chain)) || buttonStyleOf(coreSeg);
  const glass = /\.glassEffect\s*\(|\.buttonStyle\s*\(\s*\.glass/.test(seg);
  const lc = (label || '').trim();
  const roleCancel = /role\s*:\s*\.cancel/.test(coreSeg);
  const roleDestructive = /role\s*:\s*\.destructive/.test(coreSeg);
  const meta = { swap: swap || undefined, buttonStyle: bstyle, glass, destructive: roleDestructive || undefined, inMenu: ctx.menu || undefined };
  let role = 'action', style = bstyle || 'default';

  if (kind === 'Button' || kind === 'Menu') {
    if (/(^|\.\s+)(retry|try again)\.?$/i.test(lc)) role = 'retry';
    else if (meta.swap) role = 'close';
    else if (/\bshare\b/i.test(lc) || symbol === 'square.and.arrow.up') role = 'share';
    else if (/^(refresh|reload)\b/i.test(lc) || symbol === 'arrow.clockwise' || symbol === 'arrow.triangle.2.circlepath') role = 'refresh';
    else if (/^(sign in|log in|sign in with)/i.test(lc)) role = 'sign_in';
    else if (/^done$|^close$/i.test(lc) || (symbol && /^xmark(\.circle(\.fill)?)?$/.test(symbol) && CLOSE_ACTION.test(coreSeg))) role = 'close';
    else if (/^cancel$/i.test(lc) || roleCancel) role = 'cancel';
    else if (/^back$/i.test(lc) || (symbol && /^(chevron\.(left|backward)|arrow\.left)$/.test(symbol) && BACK_ACTION.test(coreSeg))) role = 'back';
    else if ((symbol && FILTER_SYMBOLS.test(symbol) && !(ctx.menu && lc)) || /^(filter|filters|sort|tune)\b/i.test(lc)) role = 'filter';
    else if (symbol && /^person\.circle(\.fill)?$/.test(symbol)) role = 'sign_in';
    else if (bstyle && /(NukePrimaryButtonStyle|borderedProminent|glassProminent)/.test(bstyle)) role = 'primary';
    else if (bstyle && /(NukeSecondaryButtonStyle|^bordered$|^glass$)/.test(bstyle)) role = 'secondary';
  }

  // style tokens per role (the registry compares these to ui_rules.allowed_styles)
  if (role === 'close' && swap) style = 'cancel_done_swap';
  else if (role === 'close') {
    const trailing = !placement || TRAILING.has(placement) ? ctx.toolbar : false;
    const leading = placement && LEADING.has(placement);
    if (/^done$/i.test(lc)) style = ctx.toolbar ? (leading ? 'done_leading' : 'done_trailing') : 'done_inline';
    else if (/^close$/i.test(lc)) style = 'close_text';
    else if (symbol === 'xmark') style = (glass || (ctx.toolbar && trailing)) ? 'xmark_glass' : 'xmark_custom';
    else if (symbol && /^xmark\.circle/.test(symbol)) style = 'xmark_circle_fill';
  } else if (role === 'filter') {
    if (kind === 'Menu') style = 'menu';
    else if (symbol && !lc) style = 'filter_sheet';
    else style = lc && !symbol ? 'text_button' : 'text_icon_button';
    if (glass && style === 'text_button') style = 'chips';
  } else if (role === 'primary') style = bstyle ? bstyle.replace(/\(.*$/, '') : 'default';
  else if (role === 'retry') style = bstyle ? bstyle.replace(/\(.*$/, '') : 'plain';
  else if (role === 'sign_in') style = symbol && !lc ? 'icon_person' : (bstyle ? bstyle.replace(/\(.*$/, '') : 'plain');
  else if (role === 'refresh') style = 'button';
  else if (role === 'share') style = 'button';
  else if (role === 'back') style = 'custom_back';
  else if (bstyle) style = bstyle.replace(/\(.*$/, '');
  return { role, style, meta };
}

export function scanSwift(src, relPath) {
  const code = maskSwift(src);
  const idx = lineIndex(src);
  const sites = findSites(code);
  const rows = [];
  const screen = screenOf(relPath);

  const enclosing = (s) => sites.filter(o => o !== s && o.start < s.start && s.start < o.core);
  const ctxOf = (s) => {
    const enc = enclosing(s);
    const c = { toolbar: false, menu: false, sheet: false, cover: false, push: false, contextMenu: false, dialog: false, placement: null, nearestPresenter: null };
    let best = null;
    for (const e of enc) {
      if (e.kind === 'ToolbarItem') { c.toolbar = true; c.placement = placementOf(code.slice(e.start, e.core)) || c.placement; }
      if (e.kind === 'Menu') c.menu = true;
      if (e.kind === 'contextMenu') { c.contextMenu = true; c.menu = true; }
      if (e.kind === 'alert' || e.kind === 'confirmationDialog') c.dialog = true;
      if (['sheet', 'fullScreenCover', 'NavigationLink', 'navigationDestination', 'popover', 'inspector'].includes(e.kind)) { if (!best || e.start > best.start) best = e; }
    }
    if (best) {
      c.nearestPresenter = best.kind;
      if (best.kind === 'sheet' || best.kind === 'popover' || best.kind === 'inspector') c.sheet = true;
      else if (best.kind === 'fullScreenCover') c.cover = true;
      else c.push = true;
    }
    return c;
  };

  const counter = new Map();
  for (const s of sites) {
    if (s.kind === 'ToolbarItem') continue; // a container, not a control; its Buttons are rows
    const ctx = ctxOf(s);
    const seg = code.slice(s.start, s.core);
    const line = lineOf(idx, s.start), end_line = lineOf(idx, Math.max(s.start, s.core - 1));
    let label = null, symbol = null, swap = false;
    const firstArg = /^[\w.]+\s*\(\s*"/.test(seg);
    if (['Button', 'Menu', 'NavigationLink', 'Link', 'ShareLink', 'Toggle', 'Picker', 'Stepper', 'DatePicker', 'Slider'].includes(s.kind)) {
      if (firstArg) label = lit(src, code, s.start, s.core);
      if (!label && (s.kind === 'Button' || s.kind === 'Menu')) { // Button(cond ? "A" : "B")
        const t = /^[\w.]+\s*\(([^{]{0,160}?)\?\s*"[^"\n]*"\s*:\s*"[^"\n]*"/.exec(seg);
        if (t) { const q = [...src.slice(s.start, s.start + t[0].length).matchAll(/"([^"\n]*)"/g)].map(x => x[1]); label = q.join(' / '); if (q.some(x => /^done$/i.test(x)) && q.some(x => /^cancel$/i.test(x))) swap = true; }
      }
      if (!label) { const t = /Text\s*\(\s*"/.exec(seg); if (t) label = lit(src, code, s.start + t.index, s.core); }
      if (!label) { const t = /Label\s*\(\s*"/.exec(seg); if (t) label = lit(src, code, s.start + t.index, s.core); }
      const sm = /(?:systemName|systemImage)\s*:\s*"/.exec(seg);
      if (sm) symbol = lit(src, code, s.start + sm.index, s.core);
      else { const im = /\bImage\s*\(\s*systemName\s*:\s*"/.exec(seg); if (im) symbol = lit(src, code, s.start + im.index, s.core); }
    }
    let role = 'other', style = 'default', component = s.kind, meta = {};
    let placement = ctx.placement;
    const emit = () => {
      const key0 = [relPath, s.kind, role, label || symbol || '', style].join('|');
      const n = (counter.get(key0) || 0) + 1; counter.set(key0, n);
      rows.push({
        control_key: `${key0}|${n}`, screen, role, kind: s.kind, component, style, label, symbol, placement,
        context: Object.entries({ toolbar: ctx.toolbar, menu: ctx.menu, sheet: ctx.sheet, fullScreenCover: ctx.cover, push: ctx.push, contextMenu: ctx.contextMenu, dialog: ctx.dialog }).filter(([, v]) => v).map(([k]) => k),
        file: relPath, line, end_line, meta: Object.fromEntries(Object.entries(meta).filter(([, v]) => v !== undefined && v !== null && v !== false)),
      });
    };

    switch (s.kind) {
      case 'Button': case 'Menu': {
        const r = classifyButtonish({ kind: s.kind, src, code, site: s, ctx, label, symbol, core: s.core, chain: s.chain, placement, swap });
        role = r.role; style = r.style; meta = r.meta;
        if (s.kind === 'Menu') { component = 'Menu'; if (role === 'action') role = 'menu'; }
        break;
      }
      case 'NavigationLink': role = 'navigate'; style = buttonStyleOf(code.slice(s.core, s.chain)) || 'default'; break;
      case 'ShareLink': role = 'share'; style = 'ShareLink'; component = 'ShareLink'; break;
      case 'UIActivityViewController': role = 'share'; style = 'UIActivityViewController'; component = 'UIActivityViewController'; break;
      case 'Link': role = 'link'; break;
      case 'Picker': {
        const ps = /\.pickerStyle\s*\(\s*\.(\w+)/.exec(code.slice(s.core, s.chain));
        const pstyle = ps ? ps[1] : 'automatic';
        const sel = /selection\s*:\s*\$?([\w.]+)/.exec(seg);
        const hinted = FILTER_HINT.test(label || '') || FILTER_HINT.test(sel ? sel[1] : '');
        if (pstyle === 'segmented' || hinted) { role = 'filter'; style = pstyle === 'segmented' ? 'segmented' : (pstyle === 'menu' ? 'menu_picker' : 'picker_' + pstyle); }
        else { role = 'form'; style = 'picker_' + pstyle; }
        meta = { pickerStyle: pstyle, selection: sel ? sel[1] : undefined };
        break;
      }
      case 'Toggle': case 'Stepper': case 'Slider': case 'DatePicker': role = 'form'; break;
      case 'sheet': role = 'present'; style = 'sheet'; break;
      case 'fullScreenCover': role = 'present'; style = 'fullScreenCover'; break;
      case 'popover': role = 'present'; style = 'popover'; break;
      case 'inspector': role = 'present'; style = 'inspector'; break;
      case 'alert': role = 'confirm'; style = 'alert'; break;
      case 'confirmationDialog': role = 'confirm'; style = 'confirmationDialog'; break;
      case 'contextMenu': role = 'menu'; style = 'contextMenu'; break;
      case 'navigationDestination': role = 'navigate'; style = 'navigationDestination'; break;
      case 'swipeActions': role = 'swipe'; style = (/edge\s*:\s*\.(leading|trailing)/.exec(seg) || [])[0]?.replace(/.*\./, '') || 'trailing'; break;
      case 'DragGesture': role = 'gesture'; style = /Drag/.test(seg) ? 'drag' : 'pinch'; break;
      case 'onTapGesture': role = 'gesture'; style = 'tap'; break;
      case 'onLongPressGesture': role = 'gesture'; style = 'longPress'; break;
      case 'refreshable': role = 'refresh'; style = 'pull'; break;
      case 'searchable': role = 'search'; style = 'searchable'; break;
      case 'tabViewPage': {
        const m = /indexDisplayMode\s*:\s*\.(\w+)/.exec(code.slice(s.start, s.chain).slice(0, 200));
        role = 'page_indicator'; style = m && m[1] === 'never' ? 'hidden' : 'system_dots'; component = 'TabView'; meta = { indexDisplayMode: m ? m[1] : 'automatic' };
        break;
      }
      case 'backHidden': {
        const off = /\(\s*false\s*\)/.test(code.slice(s.start, s.core));
        if (off) continue;
        role = 'back'; style = 'hidden_system_back'; component = 'NavigationStack'; break;
      }
      case 'NukeLoadFailed': role = 'retry'; style = 'NukePrimaryButtonStyle'; label = 'Try again'; component = 'NukeLoadFailed'; break;
      case 'VehicleDetailView': {
        role = 'open_vehicle'; component = 'VehicleDetailView';
        const embedFalse = /embedInNavigationStack\s*:\s*false/.test(code.slice(s.start, s.core));
        if (ctx.sheet) style = 'sheet'; else if (ctx.cover) style = 'fullScreenCover';
        else if (ctx.push) style = embedFalse ? 'push' : 'push_embedded';
        else style = embedFalse ? 'push' : 'embedded_root';
        meta = { embedInNavigationStack: embedFalse ? false : 'default_or_true', presenter: ctx.nearestPresenter || undefined };
        break;
      }
      default: break;
    }
    emit();
  }
  return rows;
}
