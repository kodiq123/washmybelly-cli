// Gera data/privacy/scripts.json a partir de data/privacy-sexy/windows.yaml (privacy.sexy, AGPL-3.0).
// O compilador e um port de omniget-core/src/core/washmybelly/privacy/compiler.rs (GPL-3.0):
// funcoes com parametros, {{ $x }}, {{ with $x }}...{{ . }}...{{ end }} e os pipes inlinePowerShell/escapeDoubleQuotes.
// Uso (so para manutencao):  node tools/build-privacy-catalog.mjs
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const src = path.join(root, 'data', 'privacy-sexy', 'windows.yaml');

// ------------------------------------------------------------------ YAML (subconjunto de blocos)
function parseYaml(text) {
  const lines = text.replace(/\r\n?/g, '\n').split('\n');
  let i = 0;
  const indentOf = l => l.length - l.trimStart().length;
  const blank = l => !l.trim() || l.trimStart().startsWith('#');
  const skip = () => { while (i < lines.length && blank(lines[i])) i++; };
  const scalar = s => {
    s = s.trim();
    if (s.startsWith("'")) return s.slice(1, s.lastIndexOf("'")).replace(/''/g, "'");
    if (s.startsWith('"')) {
      const body = s.slice(1, s.lastIndexOf('"'));
      const simple = { n: '\n', t: '\t', r: '\r', '"': '"', '\\': '\\', '/': '/', '0': '\0', ' ': ' ', e: '\x1b', a: '\x07', b: '\b' };
      return body.replace(/\\(U[0-9A-Fa-f]{8}|u[0-9A-Fa-f]{4}|x[0-9A-Fa-f]{2}|.)/g, (m, c) => {
        if (c.length > 1) return String.fromCodePoint(parseInt(c.slice(1), 16));
        return c in simple ? simple[c] : c;
      });
    }
    const c = s.search(/\s#/); if (c >= 0) s = s.slice(0, c).trim();
    if (s === 'true') return true; if (s === 'false') return false;
    if (s === '~' || s === 'null') return null;
    if (/^-?\d+(\.\d+)?$/.test(s)) return Number(s);
    return s;
  };
  const block = (style, ind) => {
    const out = [];
    let bi = -1;
    while (i < lines.length) {
      const l = lines[i];
      if (!l.trim()) { out.push(''); i++; continue; }
      const li = indentOf(l);
      if (li <= ind) break;
      if (bi < 0) bi = li;
      if (li < bi) break;
      out.push(l.slice(bi)); i++;
    }
    while (out.length && out[out.length - 1] === '') out.pop();
    let s = out.join('\n');
    if (style === '|') s += '\n';
    return s;
  };
  const node = ind => { skip(); if (i >= lines.length) return null; return lines[i].trimStart().startsWith('- ') || lines[i].trim() === '-' ? seq(indentOf(lines[i])) : map(indentOf(lines[i])); };
  const value = (rest, ind) => {
    const r = rest.trim();
    const bm = /^\|(?:([1-9])?([+-])?|([+-])([1-9]))$/.exec(r);
    if (bm) { i++; const chomp = bm[2] || bm[3] || ''; return block(chomp === '-' ? '|-' : '|', ind); }
    if (r === '') {
      i++; skip();
      if (i >= lines.length) return null;
      const li = indentOf(lines[i]);
      if (li > ind) return node(li);
      if (li === ind && lines[i].trimStart().startsWith('- ')) return seq(li);
      return null;
    }
    i++;
    return scalar(r);
  };
  function map(ind) {
    const o = {};
    while (true) {
      skip();
      if (i >= lines.length) break;
      const l = lines[i];
      if (indentOf(l) !== ind || l.trimStart().startsWith('- ')) break;
      const t = l.trim();
      const m = /^([^:'"]+|'[^']*'|"[^"]*"):(?:\s+|$)(.*)$/.exec(t);
      if (!m) throw new Error(`yaml linha ${i + 1}: ${t}`);
      o[String(scalar(m[1]))] = value(m[2], ind);
    }
    return o;
  }
  function seq(ind) {
    const a = [];
    while (true) {
      skip();
      if (i >= lines.length) break;
      const l = lines[i];
      if (indentOf(l) !== ind || !(l.trimStart().startsWith('- ') || l.trim() === '-')) break;
      const content = l.trim() === '-' ? '' : l.trimStart().slice(2);
      if (!content.trim()) { i++; a.push(node(ind + 1)); continue; }
      if (/^([^:'"]+|'[^']*'|"[^"]*"):(\s|$)/.test(content.trim()) && !/^["']/.test(content.trim())) {
        lines[i] = ' '.repeat(ind + 2) + content.trimStart();
        a.push(map(ind + 2));
      } else { i++; a.push(scalar(content)); }
    }
    return a;
  }
  return node(0);
}

// ------------------------------------------------------------------ compilador (compiler.rs)
const PIPELINE = String.raw`((?:\|\s*\b[a-zA-Z]+\b\s*)*)`;
const SUBST = new RegExp(String.raw`\{\{\s*\$([^|\s]+)\s*${PIPELINE}\s*\}\}`, 'g');
const WITH_START = /\{\{\s*with\s+\$([^|\s]+)\s*\}\}\s*/g;
const WITH_END = /\s*\{\{\s*end\s*\}\}/g;
const CONTEXT_VAR = new RegExp(String.raw`\{\{\s*\.\s*${PIPELINE}\s*\}\}`, 'g');

const findWith = code => {
  const toks = [];
  for (const m of code.matchAll(WITH_START)) toks.push([m.index, m.index + m[0].length, 'start', m[1]]);
  for (const m of code.matchAll(WITH_END)) toks.push([m.index, m.index + m[0].length, 'end']);
  for (const m of code.matchAll(CONTEXT_VAR)) toks.push([m.index, m.index + m[0].length, 'var', m[1] || '']);
  toks.sort((a, b) => a[0] - b[0]);
  const open = [], out = [];
  for (const [s, e, k, x] of toks) {
    if (k === 'start') open.push([s, e, x, []]);
    else if (k === 'var') { if (!open.length) throw new Error('Context variable before `with` statement.'); open[open.length - 1][3].push([s, e, x]); }
    else { const o = open.pop(); if (!o) throw new Error('Redundant `end`'); out.push({ start: o[0], end: e, kind: 'with', name: o[2], scope: [o[1], s], vars: o[3] }); }
  }
  if (open.length) throw new Error('Missing `end`');
  return out;
};
const findExpr = code => [...[...code.matchAll(SUBST)].map(m => ({ start: m.index, end: m.index + m[0].length, kind: 'subst', name: m[1], pipeline: m[2] || '' })), ...findWith(code)];
const insideOf = (a, b) => !(a.start === b.start && a.end === b.end) && b.start <= a.start && b.end >= a.end;

const splitLines = t => t.split(/\r\n|\r|\n/);
const escapeDQ = s => s.replace(/"/g, '"^""');
const isSpace = c => /\s/.test(c) || c === '﻿';
function inlinePowerShell(code) {
  if (!code || !/[\r\n]/.test(code)) return code;
  let s = code.replace(/<#[^\n\r\u2028\u2029]*?#>|#([^\n\r\u2028\u2029]*)/g, (all, c) => c === undefined ? all : (c.trim() ? `<# ${c.trim()} #>` : '<##>'));
  s = s.replace(/@'\s*(?:\r\n|\r|\n)([^\u2028\u2029]+?)(?:\r\n|\r|\n)'@|@"\s*(?:\r\n|\r|\n)([^\u2028\u2029]+?)(?:\r\n|\r|\n)"@/g, (all, a, b) => {
    if (a !== undefined) return "'" + splitLines(a.replace(/'/g, "''")).join("'+\"`r`n\"+'") + "'";
    if (b !== undefined) return '"' + splitLines(b.replace(/"/g, '`"')).join('`r`n') + '"';
    return all;
  });
  s = s.replace(/ +`\s*(?:\r\n|\r|\n)\s*/g, ' ');
  s = s.replace(/\s*\{[\r\n][\s\r\n]*/g, ' { ');
  const lookahead = (text, re, ahead, behind) => {
    let out = '', copied = 0, pos = 0;
    const g = new RegExp(re.source, 'g');
    while (pos <= text.length) {
      g.lastIndex = pos;
      const m = g.exec(text);
      if (!m) break;
      const brace = m.index + Math.max(0, m[0].indexOf('}'));
      const rest = text.slice(m.index + m[0].length);
      const okAhead = ahead.some(w => rest.startsWith(w));
      let start = null;
      if (!behind) start = m.index; else { for (let k = m.index; k <= brace; k++) if (behind(text, k)) { start = k; break; } }
      if (start !== null && okAhead) { out += text.slice(copied, start) + ' } '; copied = m.index + m[0].length; pos = copied; }
      else pos = brace + 1;
    }
    return out + text.slice(copied);
  };
  s = lookahead(s, /\s*\}[\r\n][\s\r\n]*/, ['elseif', 'else', 'catch', 'finally', 'until'], null);
  const doBefore = (text, pos) => {
    const before = text.slice(0, pos);
    const ls = Math.max(before.lastIndexOf('\n'), before.lastIndexOf('\r'), before.lastIndexOf('\u2028'), before.lastIndexOf('\u2029')) + 1;
    for (let k = ls; k < before.length; k++) if (before[k] === '{') { let b = before.slice(0, k); while (b && isSpace(b[b.length - 1])) b = b.slice(0, -1); if (b.endsWith('do')) return true; }
    return false;
  };
  s = lookahead(s, /[\r\n\s]*\}[\r\n][\r\n\s]*/, ['while'], doBefore);
  const ls = splitLines(s).map(l => { let a = 0, b = l.length; while (a < b && isSpace(l[a])) a++; while (b > a && isSpace(l[b - 1])) b--; return l.slice(a, b); }).filter(Boolean);
  return ls.map((l, k) => (k + 1 === ls.length || l.endsWith(';')) ? l : l + ';').join(' ');
}
const applyPipeline = (v, p) => {
  if (!v) throw new Error('missing value');
  for (const n of p.trim().split('|').slice(1).map(x => x.trim())) {
    if (n === 'escapeDoubleQuotes') v = escapeDQ(v); else if (n === 'inlinePowerShell') v = inlinePowerShell(v); else throw new Error('Unknown pipe: ' + n);
  }
  return v;
};
function expand(code, args) {
  let cur = code;
  for (let n = 0; n < 256; n++) {
    if (!cur) return cur;
    const ex = findExpr(cur);
    if (!ex.length) return cur;
    const outer = ex.filter(e => !ex.some(o => insideOf(e, o))).sort((a, b) => a.start - b.start);
    let out = '', idx = 0;
    for (const e of outer) {
      out += cur.slice(idx, e.start);
      if (e.kind === 'subst') {
        if (!(e.name in args)) throw new Error('parametro sem valor: ' + e.name);
        out += e.pipeline ? applyPipeline(args[e.name], e.pipeline) : args[e.name];
      } else {
        const v = args[e.name];
        if (v) {
          let o = '', k = e.scope[0];
          for (const [s, en, p] of e.vars) { o += cur.slice(k, s) + (p ? applyPipeline(v, p) : v); k = en; }
          out += o + cur.slice(k, e.scope[1]);
        }
      }
      idx = e.end;
    }
    cur = out + cur.slice(idx);
  }
  throw new Error('template expands forever');
}

const doc = parseYaml(fs.readFileSync(src, 'utf8'));
const funcs = new Map(doc.functions.map(f => [f.name, f]));
const asCalls = (c, nested = false) => (Array.isArray(c) ? c : [c]).map(x => {
  const args = {};
  for (const [k, v] of Object.entries(x.parameters || {})) { const s = v === null || v === undefined ? '' : String(v); if (!s && nested) { args[k] = ""; continue; } if (!s) throw new Error(`${x.function}: parametro '${k}' vazio`); args[k] = s; }
  return { function: x.function, args };
});
function compileCall(call, depth, out) {
  if (depth > 64) throw new Error('profundo demais');
  const f = funcs.get(call.function);
  if (!f) throw new Error('funcao nao definida: ' + call.function);
  const params = (f.parameters || []).map(p => p.name);
  const bad = Object.keys(call.args).filter(k => !params.includes(k));
  if (bad.length) throw new Error(`${f.name}: parametros inesperados ${bad}`);
  if (f.code) { out.push({ code: expand(f.code, call.args), revert: f.revertCode ? expand(f.revertCode, call.args) : '' }); return; }
  for (const n of asCalls(f.call, true)) {
    const nf = funcs.get(n.function);
    const args = {};
    for (const [k, v] of Object.entries(n.args)) {
      const val = expand(v, call.args);
      if (!val) { if ((nf.parameters || []).some(p => p.name === k && !p.optional)) throw new Error('valor vazio para parametro obrigatorio ' + k); continue; }
      args[k] = val;
    }
    compileCall({ function: n.function, args }, depth + 1, out);
  }
}
const scripts = [];
const errors = [];
const firstPara = d => { const t = Array.isArray(d) ? d.join('\n\n') : (d || ''); return t.split(/\n\s*\n/)[0].replace(/\s+/g, ' ').trim(); };
function walk(node, trail) {
  if (node.category) { for (const c of node.children) walk(c, [...trail, node.category]); return; }
  try {
    let code = node.code || '', revert = node.revertCode || '';
    if (node.call) {
      const segs = [];
      for (const c of asCalls(node.call)) compileCall(c, 0, segs);
      code = segs.map(s => s.code).filter(Boolean).join('\n');
      revert = segs.map(s => s.revert).filter(Boolean).join('\n');
    }
    scripts.push({ id: [...trail, node.name].join(' > '), category: trail.join(' > '), top: trail[0], name: node.name, recommend: node.recommend || null, about: firstPara(node.docs), code, revert });
  } catch (e) { errors.push(`${node.name}: ${e.message}`); }
}
for (const a of doc.actions) walk(a, []);
fs.mkdirSync(path.join(root, 'data', 'privacy'), { recursive: true });
fs.writeFileSync(path.join(root, 'data', 'privacy', 'scripts.json'), JSON.stringify({
  generated_by: 'tools/build-privacy-catalog.mjs', source: 'privacy.sexy 0.13.8 (AGPL-3.0), ver data/privacy-sexy/SOURCE.md e LICENSE', count: scripts.length, errors, scripts,
}));
console.log('scripts', scripts.length, 'erros', errors.length, errors.slice(0, 5));
