// Finds database function calls in source text: supabase-js and supabase-swift `rpc("name", args)` and /rpc/name URLs.
// Used by rpc-name-check.mjs. It reads text, it does not run or type-check anything.

// Blanks comments, keeping offsets and line breaks, and returns the string literals with their positions.
// `code` has comments and string contents blanked, so a bracket or `rpc(` inside either is never taken for code.
export function lex(src, lang) {
  const code = src.split(''), strings = [];
  const blank = (a, b) => { for (let k = a; k < b; k++) if (code[k] !== '\n') code[k] = ' '; };
  let i = 0;
  // Reads code until `close` at depth 0 (the end of an interpolation) or the end of the file.
  const run = (close) => {
    let depth = 0, last = '';
    while (i < src.length) {
      const c = src[i], d = src[i + 1];
      if (c === '/' && d === '/') { const a = i; while (i < src.length && src[i] !== '\n') i++; blank(a, i); continue; }
      if (c === '/' && d === '*') {
        const a = i; let n = 1; i += 2;
        while (i < src.length && n) {
          if (src.startsWith('*/', i)) { n--; i += 2; } else if (lang === 'swift' && src.startsWith('/*', i)) { n++; i += 2; } else i++;
        }
        blank(a, i); continue;
      }
      if (c === '"' || (lang === 'ts' && (c === "'" || c === '`')) || (lang === 'swift' && c === '#' && /^#+"/.test(src.slice(i, i + 9)))) { str(); last = '"'; continue; }
      if (lang === 'ts' && c === '/' && (last === '' || /[(,=:[!&|?{};+\-*%<>~^]/.test(last) || /\b(return|typeof|case|in|of)\s*$/.test(src.slice(Math.max(0, i - 12), i)))) {
        const m = /^\/(?:\\.|\[(?:\\.|[^\]\\\n])*\]|[^/\\\n[])+\/[a-z]*/.exec(src.slice(i, i + 2000));
        if (m) { blank(i, i + m[0].length); i += m[0].length; last = '"'; continue; }
      }
      if (close) {
        if (c === (close === '}' ? '{' : '(')) depth++;
        else if (c === close) { if (!depth) return; depth--; }
      }
      if (/\S/.test(c)) last = c;
      i++;
    }
  };
  const str = () => {
    const at = i, hashes = lang === 'swift' ? /^#*/.exec(src.slice(i, i + 9))[0] : '';
    i += hashes.length;
    const q = lang === 'swift' && src.startsWith('"""', i) ? '"""' : src[i];
    i += q.length;
    const multi = q === '"""' || q === '`', open = lang === 'swift' ? `\\${hashes}(` : q === '`' ? '${' : null;
    let from = i, text = '', dynamic = false;
    while (i < src.length && !src.startsWith(q + hashes, i)) {
      if (!multi && src[i] === '\n') break;
      if (open && src.startsWith(open, i)) {
        text += src.slice(from, i) + '\u0000'; dynamic = true; blank(from, i); i += open.length; run(lang === 'swift' ? ')' : '}'); i++; from = i;
      } else i += src[i] === '\\' && !hashes ? 2 : 1;
    }
    text += src.slice(from, i); blank(from, i); i += q.length + hashes.length;
    strings.push({ at, end: i, text, dynamic });
  };
  run(null);
  return { code: code.join(''), strings: strings.sort((a, b) => a.at - b.at) };
}

// Splits the bracket that opens at `open` into its top-level comma-separated parts: [start, end] offsets.
export function parts(code, open) {
  const out = []; let depth = 0, from = open + 1;
  for (let k = open; k < code.length; k++) {
    const c = code[k];
    if (c === '(' || c === '[' || c === '{') depth++;
    else if (c === ')' || c === ']' || c === '}') { if (!--depth) { if (code.slice(from, k).trim()) out.push([from, k]); return { parts: out, end: k }; } }
    else if (c === ',' && depth === 1) { out.push([from, k]); from = k + 1; }
  }
  return null;
}

const NAME = /^[a-z_][a-z0-9_]*$/i;

// Argument names of an object or dictionary literal, or null when they are not all written out.
function argNames({ code, strings }, lang, from, to) {
  let a = from; while (a < to && /\s/.test(code[a])) a++;
  if (code[a] !== (lang === 'ts' ? '{' : '[')) return null;
  const p = parts(code, a);
  if (!p || code.slice(p.end + 1, to).replace(/^\s*as\s+(any|never|const|unknown)\s*/, '').trim()) return null;
  if (lang === 'swift' && p.parts.length === 1 && code.slice(...p.parts[0]).trim() === ':') return [];
  const names = [];
  for (const [s, e] of p.parts) {
    const t = code.slice(s, e), lead = s + (t.length - t.trimStart().length);
    if (!t.trim()) continue;
    const lit = strings.find((x) => x.at === lead);
    const word = /^\s*([A-Za-z_$][\w$]*)\s*(?=:|$)/.exec(t)?.[1];
    if (lit && !lit.dynamic && /^\s*:/.test(code.slice(lit.end, e))) names.push(lit.text);
    else if (lang === 'ts' && word && !lit) names.push(word);
    else return null; // a spread, a computed key or a method
  }
  return names;
}

// Every name an expression can evaluate to when it is written out: a literal, a ternary or ?? of literals, or a
// constant of the same file. Null when any branch is something else.
function resolve(f, from, to, seen = new Set()) {
  const inside = f.strings.filter((s) => s.at >= from && s.end <= to);
  const t = f.code.slice(from, to).replace(/\bas\s+(any|never|string|const|unknown)\b/g, '').trim();
  if (inside.length && inside.every((s) => !s.dynamic && NAME.test(s.text))) {
    // Drop the condition, then only quotes and ternary punctuation may be left.
    const q = f.code.slice(from, to).indexOf('?'), base = q < 0 ? from : from + q;
    const rest = f.code.slice(base, to).replace(/\bas\s+(any|never|string|const|unknown)\b/g, '');
    const names = inside.filter((s) => s.at >= base).map((s) => s.text);
    if (names.length && /^[\s'"`?:()]*$/.test(rest)) return names;
  }
  const id = /^(?:Self\.|self\.|this\.)?([A-Za-z_$][\w$]*)$/.exec(t)?.[1];
  if (!id || seen.has(id)) return null;
  seen.add(id);
  const names = [], w = id.replace(/[\\^$.*+?()[\]{}|]/g, '\\$&');
  // Also a parameter somewhere in the file: which one the call means is not decided here.
  if (new RegExp(`[(,]\\s*(?:_\\s+)?${w}\\??\\s*:|\\([^()]*(?<![\\w$.])${w}(?![\\w$])[^()]*\\)\\s*=>`).test(f.code)) return null;
  const defs = [...f.code.matchAll(new RegExp(`\\b(?:const|let|var)\\s+${w}\\b\\s*(?::[^=\\n]*)?=(?!=)`, 'g'))];
  for (const m of defs) {
    const s = m.index + m[0].length;
    let e = s, depth = 0;
    for (; e < f.code.length; e++) {
      const c = f.code[e];
      if ('([{'.includes(c)) depth++; else if (')]}'.includes(c)) { if (!depth) break; depth--; }
      else if (!depth && (c === ';' || c === ',')) break;
      else if (!depth && c === '\n' && f.code.slice(s, e).trim() && !/^\s*[?:]/.test(f.code.slice(e))) break;
    }
    const got = resolve(f, s, e, seen);
    if (!got) return null;
    names.push(...got);
  }
  return names.length ? names : null;
}

// -> { calls: [{name, line, args: string[]|null, url: bool}], runtime: [{expr, line}] }
export function scan(src, lang) {
  const f = lex(src, lang), calls = [], runtime = [];
  const lineAt = (o) => src.slice(0, o).split('\n').length;
  for (const m of f.code.matchAll(/\brpc\s*/g)) {
    let k = m.index + m[0].length;
    const before = f.code.slice(Math.max(0, m.index - 40), m.index);
    if (/\bfunc(tion)?\s+$/.test(before)) continue;
    if (f.code[k] === '<') { // rpc<Row[]>( ... )
      let d = 0;
      for (; k < f.code.length; k++) { if (f.code[k] === '<') d++; else if (f.code[k] === '>' && f.code[k - 1] !== '=' && !--d) { k++; break; } }
      while (/\s/.test(f.code[k] ?? '')) k++;
    }
    if (f.code[k] !== '(') continue;
    const p = parts(f.code, k);
    if (!p?.parts.length) continue;
    const [a0, a1] = p.parts[0], first = f.code.slice(a0, a1).trim();
    // A declaration: `rpc(name: string, ...)`, `rpc(_ name: String, ...)`, `async rpc(name, args) {`.
    if (/^(_\s+)?[A-Za-z_$][\w$]*\??\s*:/.test(first) && !f.strings.some((s) => s.at >= a0 && s.end <= a1)) continue;
    if (!/\.\s*$/.test(before) && /^\s*(:[^;={]*)?\{/.test(f.code.slice(p.end + 1))) continue;
    const line = lineAt(m.index), names = resolve(f, a0, a1);
    if (!names) { runtime.push({ expr: src.slice(a0, a1).trim().replace(/\s+/g, ' ').slice(0, 80), line }); continue; }
    let args = p.parts.length === 1 ? [] : null;
    if (p.parts.length > 1) {
      let [s, e] = p.parts[1];
      if (lang === 'swift') {
        const l = /^\s*params\s*:/.exec(f.code.slice(s, e));
        if (l) args = argNames(f, lang, s + l[0].length, e);
        else args = /^\s*(get|head|count)\s*:/.test(f.code.slice(s, e)) ? [] : null;
      } else args = argNames(f, lang, s, e);
    }
    // supabase-js's own client only: a wrapper with the same method name may add arguments of its own.
    if (!/\.\s*$/.test(before)) args = null;
    for (const name of names) calls.push({ name, line, args, url: false });
  }
  for (const s of f.strings) {
    for (const m of s.text.matchAll(/(?:^|\/)rpc\/([A-Za-z_]\w*)?(\u0000|\$\{)?/g)) {
      const line = lineAt(s.at) + (s.text.slice(0, m.index).match(/\n/g)?.length ?? 0);
      if (m[1] && !m[2]) calls.push({ name: m[1], line, args: null, url: true });
      else if (m[2] || (!m[1] && s.text.endsWith('rpc/'))) runtime.push({ expr: src.slice(s.at, s.end).replace(/\s+/g, ' ').slice(0, 80), line });
    }
  }
  return { calls, runtime };
}
