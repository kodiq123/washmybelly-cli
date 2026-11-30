// Gera data/clean/rules.json para o WashMyBelly CLI.
// Junta: regras proprias do OmniGet para Windows (rules_windows.rs / rules_ours.rs, GPL-3.0),
// regras do Kudu (MIT, ja convertidas pelo OmniGet) e os CleanerML do BleachBit (GPL-3.0),
// convertidos com a mesma logica de omniget-core/src/core/washmybelly/clean/cleanerml.rs.
// Uso (so para quem mantem o projeto; nao e necessario para rodar):  node tools/build-clean-catalog.mjs
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const data = path.join(root, 'data');

// ------------------------------------------------------------------ regras proprias (rules_windows.rs ours())
const rule = (id, category, label, description, o = {}) => ({
  id, os: ['windows'], category, label, description,
  targets: o.targets || [], include: o.include || [], exclude: o.exclude || [], running: o.running || [],
  min_age_days: o.age ?? 1, action: o.action || { type: 'delete_contents' }, destination: o.destination || 'unlink',
  risk: o.risk || 'destructive', requires: o.admin ? [{ type: 'admin' }] : [], source: 'OmniGet', license: 'GPL-3.0',
  ...(o.maintenance ? { maintenance: o.maintenance } : {}),
});
const del = { type: 'delete' };
const ours = [
  rule('windows.temp.user', 'system', 'Arquivos temporarios', 'Arquivos que programas deixaram na sua pasta temporaria. O que foi usado nos ultimos dois dias fica.', { targets: ['%TEMP%', '%LOCALAPPDATA%\\Temp'], age: 2 }),
  rule('windows.temp.system', 'system', 'Arquivos temporarios do Windows', 'Temporarios dos servicos do Windows. O que foi usado nos ultimos dois dias fica.', { targets: ['%WINDIR%\\Temp'], age: 2, admin: true }),
  rule('windows.update.download_cache', 'system', 'Downloads do Windows Update', 'Pacotes de atualizacao ja instalados. O servico de atualizacao e parado antes; o Windows baixa de novo o que ainda precisar.', { targets: ['%WINDIR%\\SoftwareDistribution\\Download'], age: 0, admin: true, maintenance: 'wu_stop' }),
  rule('windows.delivery_optimization.cache', 'system', 'Cache da Otimizacao de Entrega', 'Pedacos de atualizacao guardados para compartilhar com outros PCs. Limpo pela propria ferramenta do Windows.', { targets: ['%WINDIR%\\ServiceProfiles\\NetworkService\\AppData\\Local\\Microsoft\\Windows\\DeliveryOptimization\\Cache', '%WINDIR%\\SoftwareDistribution\\DeliveryOptimization'], age: 0, admin: true, maintenance: 'delivery_optimization' }),
  rule('windows.error_reports.user', 'logs', 'Relatorios de erro e despejos de memoria', 'Relatorios que o Windows guardou sobre programas que travaram.', { targets: ['%LOCALAPPDATA%\\Microsoft\\Windows\\WER\\ReportArchive', '%LOCALAPPDATA%\\Microsoft\\Windows\\WER\\ReportQueue', '%LOCALAPPDATA%\\CrashDumps'] }),
  rule('windows.error_reports.system', 'logs', 'Relatorios de erro do sistema', 'Relatorios de travamento de todas as contas do PC.', { targets: ['%ProgramData%\\Microsoft\\Windows\\WER\\ReportArchive', '%ProgramData%\\Microsoft\\Windows\\WER\\ReportQueue'], admin: true }),
  rule('windows.explorer.thumbnail_cache', 'system', 'Cache de miniaturas', 'Previas de imagens que o Explorador recria. Arquivos em uso sao pulados.', { targets: ['%LOCALAPPDATA%\\Microsoft\\Windows\\Explorer\\thumbcache_*.db'], action: del, age: 0 }),
  rule('windows.explorer.icon_cache', 'system', 'Cache de icones', 'Icones que o Explorador recria quando precisa. Arquivos em uso sao pulados.', { targets: ['%LOCALAPPDATA%\\Microsoft\\Windows\\Explorer\\iconcache_*.db', '%LOCALAPPDATA%\\IconCache.db'], action: del, age: 0 }),
  rule('windows.shader.directx', 'shader_cache', 'Cache de shaders do DirectX', 'Shaders compilados; os jogos recriam, entao a primeira abertura depois fica mais lenta.', { targets: ['%LOCALAPPDATA%\\D3DSCache'] }),
  rule('windows.shader.nvidia', 'shader_cache', 'Cache de shaders da NVIDIA', 'Shaders compilados; os jogos recriam.', { targets: ['%LOCALAPPDATA%\\NVIDIA\\DXCache', '%LOCALAPPDATA%\\NVIDIA\\GLCache', '%LOCALAPPDATA%\\NVIDIA Corporation\\NV_Cache', '%USERPROFILE%\\AppData\\LocalLow\\NVIDIA\\PerDriverVersion\\DXCache', '%USERPROFILE%\\AppData\\LocalLow\\NVIDIA\\PerDriverVersion\\GLCache'] }),
  rule('windows.shader.nvidia_system', 'shader_cache', 'Cache de shaders da NVIDIA (todas as contas)', 'Shaders compilados compartilhados por todas as contas.', { targets: ['%ProgramData%\\NVIDIA Corporation\\NV_Cache'], admin: true }),
  rule('windows.shader.amd', 'shader_cache', 'Cache de shaders da AMD', 'Shaders compilados; os jogos recriam.', { targets: ['%LOCALAPPDATA%\\AMD\\DxCache', '%LOCALAPPDATA%\\AMD\\DxcCache', '%LOCALAPPDATA%\\AMD\\VkCache', '%LOCALAPPDATA%\\AMD\\GLCache'] }),
  rule('windows.shader.intel', 'shader_cache', 'Cache de shaders da Intel', 'Shaders compilados; os jogos recriam.', { targets: ['%LOCALAPPDATA%\\Intel\\ShaderCache', '%USERPROFILE%\\AppData\\LocalLow\\Intel\\ShaderCache'] }),
  rule('windows.browser.firefox.cache', 'browser', 'Cache do Firefox', 'Copias de paginas; o Firefox baixa de novo.', { targets: ['%LOCALAPPDATA%\\Mozilla\\Firefox\\Profiles\\*\\cache2', '%LOCALAPPDATA%\\Mozilla\\Firefox\\Profiles\\*\\startupCache', '%LOCALAPPDATA%\\Mozilla\\Firefox\\Profiles\\*\\thumbnails', '%LOCALAPPDATA%\\Mozilla\\Firefox\\Profiles\\*\\jumpListCache', '%APPDATA%\\Mozilla\\Firefox\\Profiles\\*\\shader-cache'], running: ['firefox.exe'] }),
  rule('windows.browser.firefox.cookies', 'privacy', 'Cookies do Firefox', 'Desconecta voce dos sites.', { targets: ['%APPDATA%\\Mozilla\\Firefox\\Profiles\\*\\cookies.sqlite', '%APPDATA%\\Mozilla\\Firefox\\Profiles\\*\\cookies.sqlite-wal', '%APPDATA%\\Mozilla\\Firefox\\Profiles\\*\\cookies.sqlite-shm'], action: del, age: 0, running: ['firefox.exe'] }),
  rule('windows.steam.appcache', 'games', 'Cache do Steam', 'Informacoes de apps e cache da loja; o Steam baixa de novo. Estatisticas a sincronizar ficam.', { targets: ['%ProgramFiles(x86)%\\Steam\\appcache', '%ProgramFiles%\\Steam\\appcache', '%LOCALAPPDATA%\\Steam\\htmlcache'], exclude: ['stats'], running: ['steam.exe', 'steamwebhelper.exe'] }),
  rule('windows.steam.depotcache', 'games', 'Manifestos de download do Steam', 'Manifestos de downloads concluidos; o Steam busca de novo quando precisar.', { targets: ['%ProgramFiles(x86)%\\Steam\\depotcache', '%ProgramFiles%\\Steam\\depotcache'], running: ['steam.exe'] }),
  rule('windows.steam.logs', 'games', 'Logs e despejos do Steam', '', { targets: ['%ProgramFiles(x86)%\\Steam\\logs', '%ProgramFiles(x86)%\\Steam\\dumps', '%ProgramFiles%\\Steam\\logs', '%ProgramFiles%\\Steam\\dumps'] }),
  rule('windows.epic.cache', 'games', 'Cache e logs da Epic Games', '', { targets: ['%LOCALAPPDATA%\\EpicGamesLauncher\\Saved\\webcache*', '%LOCALAPPDATA%\\EpicGamesLauncher\\Saved\\Logs'], running: ['EpicGamesLauncher.exe'] }),
  rule('windows.battlenet.cache', 'games', 'Cache e logs do Battle.net', '', { targets: ['%LOCALAPPDATA%\\Battle.net\\Cache', '%LOCALAPPDATA%\\Battle.net\\BrowserCache', '%LOCALAPPDATA%\\Battle.net\\Logs', '%LOCALAPPDATA%\\Blizzard Entertainment\\Battle.net\\Logs', '%APPDATA%\\Battle.net\\Logs'], running: ['Battle.net.exe'] }),
  rule('windows.riot.logs', 'games', 'Logs do Riot Client', '', { targets: ['%LOCALAPPDATA%\\Riot Games\\Riot Client\\Logs'], running: ['RiotClientServices.exe'] }),
  rule('windows.dev.npm', 'dev', 'Cache do npm', 'Pacotes baixados; o npm baixa de novo.', { targets: ['%LOCALAPPDATA%\\npm-cache\\_cacache', '%LOCALAPPDATA%\\npm-cache\\_logs'] }),
  rule('windows.dev.pip', 'dev', 'Cache do pip', 'Pacotes Python baixados.', { targets: ['%LOCALAPPDATA%\\pip\\Cache'] }),
  rule('windows.dev.nuget', 'dev', 'Cache do NuGet', 'Pacotes .NET baixados (cache HTTP, nao os pacotes restaurados).', { targets: ['%LOCALAPPDATA%\\NuGet\\v3-cache', '%LOCALAPPDATA%\\NuGet\\plugins-cache'] }),
  rule('windows.dev.gradle', 'dev', 'Caches do Gradle', 'Dependencias e caches de build; o proximo build baixa de novo.', { targets: ['%GRADLE_USER_HOME%\\caches', '%USERPROFILE%\\.gradle\\caches'], age: 2 }),
  rule('windows.dev.cargo', 'dev', 'Cache do Cargo', 'Arquivos de crates baixados.', { targets: ['%CARGO_HOME%\\registry\\cache', '%USERPROFILE%\\.cargo\\registry\\cache'] }),
  rule('windows.dev.go_build', 'dev', 'Cache de build do Go', 'Pacotes Go compilados.', { targets: ['%GOCACHE%', '%LOCALAPPDATA%\\go-build'] }),
  rule('windows.dev.docker_builder', 'dev', 'Cache de build do Docker', 'Cache de build sem uso ha uma semana, pelo proprio Docker. Conteineres, imagens e volumes ficam.', { action: { type: 'command', program: 'docker', args: ['builder', 'prune', '--force', '--filter', 'until=168h'], measure: [] }, age: 0 }),
  rule('ours.incomplete_downloads', 'user_files', 'Downloads incompletos', 'Downloads que um navegador deixou pela metade ha mais de tres dias.', { targets: ['%USERPROFILE%\\Downloads\\*.crdownload', '%USERPROFILE%\\Downloads\\*.part', '%USERPROFILE%\\Downloads\\*.partial', '%USERPROFILE%\\Downloads\\*.download'], action: del, age: 3, destination: 'trash', risk: 'reversible' }),
];
ours.find(r => r.id === 'windows.dev.docker_builder').requires.push({ type: 'program', name: 'docker' });

const HISTORY = ['History', 'History-journal', 'Visited Links', 'Top Sites', 'Top Sites-journal', 'Shortcuts', 'Shortcuts-journal'];
const COOKIES = ['Network\\Cookies', 'Network\\Cookies-journal', 'Cookies', 'Cookies-journal'];
const CHROMIUMS = [
  ['chrome', 'Google Chrome', ['%LOCALAPPDATA%\\Google\\Chrome\\User Data'], [], false, 'chrome.exe'],
  ['edge', 'Microsoft Edge', ['%LOCALAPPDATA%\\Microsoft\\Edge\\User Data'], [], false, 'msedge.exe'],
  ['brave', 'Brave', ['%LOCALAPPDATA%\\BraveSoftware\\Brave-Browser\\User Data'], [], false, 'brave.exe'],
  ['opera', 'Opera', ['%APPDATA%\\Opera Software\\Opera Stable'], ['%LOCALAPPDATA%\\Opera Software\\Opera Stable'], true, 'opera.exe'],
  ['opera_gx', 'Opera GX', ['%APPDATA%\\Opera Software\\Opera GX Stable'], ['%LOCALAPPDATA%\\Opera Software\\Opera GX Stable'], true, 'opera.exe'],
];
const chromiumCache = (b, pib) => {
  const v = [];
  for (const d of ['Cache', 'Code Cache', 'GPUCache', 'DawnWebGPUCache', 'DawnGraphiteCache', 'Service Worker\\CacheStorage']) { v.push(`${b}\\*\\${d}`); if (pib) v.push(`${b}\\${d}`); }
  for (const d of ['ShaderCache', 'GrShaderCache', 'GraphiteDawnCache', 'GPUPersistentCache']) v.push(`${b}\\${d}`);
  return v;
};
const chromiumFiles = (b, pib, names) => names.flatMap(n => pib ? [`${b}\\*\\${n}`, `${b}\\${n}`] : [`${b}\\*\\${n}`]);
for (const [key, label, bases, cacheBases, pib, exe] of CHROMIUMS) {
  const cache = [], hist = [], cook = [];
  for (const b of bases) { cache.push(...chromiumCache(b, pib)); hist.push(...chromiumFiles(b, pib, HISTORY)); cook.push(...chromiumFiles(b, pib, COOKIES)); }
  for (const b of cacheBases) cache.push(...chromiumCache(b, true));
  ours.push(rule(`windows.browser.${key}.cache`, 'browser', `Cache do ${label}`, 'Copias de paginas e scripts compilados; o navegador baixa de novo.', { targets: cache, running: [exe] }));
  ours.push(rule(`windows.browser.${key}.history`, 'privacy', `Historico do ${label}`, 'Paginas visitadas e atalhos gerados a partir delas. Favoritos ficam.', { targets: hist, action: del, age: 0, running: [exe] }));
  ours.push(rule(`windows.browser.${key}.cookies`, 'privacy', `Cookies do ${label}`, 'Desconecta voce dos sites.', { targets: cook, action: del, age: 0, running: [exe] }));
}

// ------------------------------------------------------------------ alvos protegidos e normalizacao (kudu.rs / rules_windows.rs)
const PROTECTED = ['%windir%/system32', '%windir%/syswow64', '%windir%/winsxs', '%windir%/prefetch', '%windir%/installer', '%windir%/appcompat', '%windir%/boot', '%windir%/servicing',
  '%programdata%/microsoft/windows defender', '%systemdrive%/windows.old', '%systemdrive%/$windows.~bt', '%systemdrive%/recovery', '%userprofile%/documents', '%userprofile%/desktop',
  '%userprofile%/pictures', '%userprofile%/music', '%userprofile%/videos', '%userprofile%/onedrive', '%appdata%/microsoft/credentials', '%localappdata%/microsoft/credentials', '%appdata%/microsoft/protect'];

function normalizeTarget(t) {
  let s = t.replace(/\\/g, '/').replace(/\$\{?([A-Za-z0-9_]+)\}?/g, '%$1%').toLowerCase();
  if (s.startsWith('~')) s = '%userprofile%' + s.slice(1);
  for (const [from, to] of [['%home%', '%userprofile%'], ['%systemroot%', '%windir%'], ['%tmp%', '%localappdata%/temp'], ['%temp%', '%localappdata%/temp'],
    ['%userprofile%/appdata/local/temp', '%localappdata%/temp'], ['%userprofile%/appdata/local', '%localappdata%'], ['%userprofile%/appdata/roaming', '%appdata%'],
    ['%programfiles(x86)%', '%programfiles_x86%'], ['%commonprogramfiles%', '%programfiles%/common files'], ['%allusersprofile%', '%programdata%']]) {
    if (s === from || s.startsWith(from + '/')) s = to + s.slice(from.length);
  }
  while (s.includes('//')) s = s.replace('//', '/');
  return s.replace(/\/+$/, '');
}
const protectedHit = t => { const n = normalizeTarget(t); return PROTECTED.find(p => n === p || n.startsWith(p + '/')); };
const toWin = t => t.replace(/\$\{([A-Za-z0-9_()]+)\}/g, '%$1%').replace(/\$([A-Za-z_][A-Za-z0-9_]*)/g, '%$1%').replace(/\//g, '\\');
const segs = t => normalizeTarget(t).split('/').filter(Boolean);
const segMatch = (o, i) => {
  if (o === i) return true;
  if (/[*?]/.test(o)) { const re = new RegExp('^' + o.replace(/[.+^${}()|[\]\\]/g, '\\$&').replace(/\*/g, '.*').replace(/\?/g, '.') + '$'); return re.test(i); }
  return false;
};
const covers = (o, i) => { const a = segs(o), b = segs(i); return a.length > 0 && b.length >= a.length && a.every((x, k) => segMatch(x, b[k])); };

// ------------------------------------------------------------------ Kudu
const kudu = JSON.parse(fs.readFileSync(path.join(data, 'kudu', 'rules.json'), 'utf8'));
const kuduRules = [];
for (const r0 of kudu.rules) {
  if (!r0.os.includes('windows')) continue;
  const r = JSON.parse(JSON.stringify(r0));
  r.targets = r.targets.filter(t => !protectedHit(t)).map(toWin);
  const native = r.action.type === 'command';
  if (!native && r.targets.length === 0) continue;
  // dedupe: tira alvos que uma regra propria ja cobre
  r.targets = r.targets.filter(t => !ours.some(o => o.targets.some(ot => covers(ot, t))));
  if (!native && r.targets.length === 0) continue;
  r.running = (r.running || []).map(toWin);
  kuduRules.push(r);
}

// ------------------------------------------------------------------ BleachBit (CleanerML)
function parseXml(xml) {
  xml = xml.replace(/<\?[\s\S]*?\?>/g, '').replace(/<!--[\s\S]*?-->/g, '');
  const ent = s => s.replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/&#(\d+);/g, (_, d) => String.fromCharCode(+d)).replace(/&amp;/g, '&');
  let i = 0;
  const node = () => {
    const m = /^<([A-Za-z_][\w.\-:]*)((?:\s+[\w.\-:]+\s*=\s*(?:"[^"]*"|'[^']*'))*)\s*(\/?)>/.exec(xml.slice(i));
    if (!m) throw new Error('xml @' + i + ': ' + xml.slice(i, i + 40));
    i += m[0].length;
    const attrs = {};
    for (const a of m[2].matchAll(/([\w.\-:]+)\s*=\s*(?:"([^"]*)"|'([^']*)')/g)) attrs[a[1]] = ent(a[2] ?? a[3]);
    const n = { tag: m[1], attrs, children: [], text: '' };
    if (m[3] === '/') return n;
    while (i < xml.length) {
      if (xml.startsWith('</', i)) { const e = xml.indexOf('>', i); i = e + 1; return n; }
      if (xml[i] === '<') { n.children.push(node()); continue; }
      const nx = xml.indexOf('<', i);
      n.text += ent(xml.slice(i, nx < 0 ? xml.length : nx));
      i = nx < 0 ? xml.length : nx;
    }
    return n;
  };
  while (i < xml.length && xml[i] !== '<') i++;
  return node();
}
const osMatch = attr => {
  if (!attr || !attr.trim()) return true;
  const toks = attr.split(',').map(t => t.trim()).filter(Boolean);
  if (toks.filter(t => t.startsWith('!')).some(t => t.slice(1) === 'windows')) return false;
  const pos = toks.filter(t => !t.startsWith('!'));
  return pos.length === 0 || pos.includes('windows');
};
const keepPath = p => !p.includes('$$') && p.trim() && !p.startsWith('/') && !p.startsWith('~') && !p.includes('$XDG_');
const tidy = p => { const t = p.trim().replace(/[\/\\]+$/, ''); return t || p.trim(); };
const expandMulti = (s, vars) => {
  if (!s.includes('$$')) return [s];
  let out = [s];
  for (const [name, values] of vars) { const k = `$$${name}$$`; if (!s.includes(k)) continue; out = out.flatMap(c => values.map(v => c.split(k).join(v))); }
  return out;
};
const BROWSERS = ['brave', 'chromium', 'elinks', 'epiphany', 'firefox', 'google_chrome', 'internet_explorer', 'konqueror', 'librewolf', 'links2', 'microsoft_edge', 'opera', 'palemoon', 'safari', 'safari_windows', 'seamonkey', 'vivaldi', 'waterfox', 'zen'];
const DEV = ['android_studio', 'claude', 'java', 'python', 'vscode', 'sqlite3', 'vim', 'mc'];
const SYSTEM = ['thumbnails', 'x11', 'gnome', 'kde', 'nautilus', 'windows_explorer', 'wine', 'winetricks', 'bash', 'fish', 'zsh', 'journald', 'localizations'];
const CACHE_OPT = ['cache', 'tmp', 'temp', 'temporary_files', 'thumbnails', 'ide_cache', 'gradle_cache', 'package_lists', 'index', 'blocklists', 'thumbs_db', 'ds_store', 'pycache', 'shell_snapshots', 'stats'];
const LOG_OPT = ['logs', 'log', 'debug_logs', 'crash_reports', 'memory_dump'];
const USER_OPT = ['downloads', 'downloaded_podcasts', 'recordings', 'attachments', 'installers', 'old_versions', 'torrents', 'backup', 'venv', 'node_modules', 'sync_conflict', 'vim_swap_user', 'vim_swap_root'];
const classify = (cid, oid, action) => {
  const o = oid.toLowerCase();
  if (action.type === 'sqlite_vacuum') return ['database', 'reversible', 'unlink'];
  if (CACHE_OPT.includes(o)) return [BROWSERS.includes(cid) ? 'browser' : DEV.includes(cid) ? 'dev' : SYSTEM.includes(cid) ? 'system' : 'apps', 'destructive', 'unlink'];
  if (LOG_OPT.includes(o)) return ['logs', 'destructive', 'unlink'];
  if (USER_OPT.includes(o)) return ['user_files', 'reversible', 'trash'];
  return ['privacy', 'destructive', 'quarantine'];
};
const systemTarget = p => ['%windir%', '%systemroot%', '%programfiles', '%commonprogramfiles', '%systemdrive%', 'c:\\windows'].some(r => p.toLowerCase().startsWith(r));
const SUPPORTED = ['delete', 'truncate', 'sqlite.vacuum'];
const kid = (n, tag) => n.children.filter(c => c.tag === tag);
const ktext = (n, tag) => (kid(n, tag)[0]?.text || '').trim();

const bbRules = [];
const bbSkipped = [];
const bbDir = path.join(data, 'bleachbit', 'cleaners');
for (const f of fs.readdirSync(bbDir).filter(f => f.endsWith('.xml')).sort()) {
  const xml = fs.readFileSync(path.join(bbDir, f), 'utf8');
  if (xml.includes('<!DOCTYPE')) continue;
  const rootN = parseXml(xml);
  if (rootN.tag !== 'cleaner' || !osMatch(rootN.attrs.os)) continue;
  const cid = rootN.attrs.id || f.replace('.xml', '');
  const clabel = ktext(rootN, 'label');
  const vars = [];
  for (const v of kid(rootN, 'var')) {
    const vals = [];
    for (const val of kid(v, 'value')) {
      if (!osMatch(val.attrs.os)) continue;
      if (val.attrs.search === 'winreg') { bbSkipped.push(`${cid}: var ${v.attrs.name} vem do registro`); continue; }
      const t = tidy(val.text);
      if (keepPath(t)) vals.push(t);
    }
    const e = vars.find(x => x[0] === v.attrs.name);
    if (e) e[1].push(...vals); else vars.push([v.attrs.name, vals]);
  }
  const running = [];
  for (const r of kid(rootN, 'running')) {
    if (!osMatch(r.attrs.os)) continue;
    const t = r.text.trim();
    if (r.attrs.type === 'pathname') { for (const p of expandMulti(t, vars)) if (keepPath(p) && !running.includes(p)) running.push(p); }
    else if (t && !running.includes(t)) running.push(t);
  }
  for (const opt of kid(rootN, 'option')) {
    if (!osMatch(opt.attrs.os)) continue;
    const oid = opt.attrs.id || '';
    let description = ktext(opt, 'description');
    const warning = ktext(opt, 'warning');
    if (warning) description = `${description} Warning: ${warning}`.trim();
    const groups = [];
    for (const act of kid(opt, 'action')) {
      if (!osMatch(act.attrs.os)) continue;
      const command = act.attrs.command || '';
      if (!SUPPORTED.includes(command)) { bbSkipped.push(`${cid}.${oid}: ${command}`); continue; }
      const search = act.attrs.search || 'file';
      const include = [], exclude = [];
      if (act.attrs.type) include.push('type:' + act.attrs.type);
      if (act.attrs.regex) include.push('re:' + act.attrs.regex);
      if (act.attrs.wholeregex) include.push('path-re:' + act.attrs.wholeregex);
      if (act.attrs.nregex) exclude.push('re:' + act.attrs.nregex);
      if (act.attrs.nwholeregex) exclude.push('path-re:' + act.attrs.nwholeregex);
      let kind;
      if (search === 'deep') { bbSkipped.push(`${cid}.${oid}: search=deep`); continue; }
      if (command === 'sqlite.vacuum') kind = 2;
      else if (command === 'truncate') kind = 3;
      else if (search === 'walk.all') kind = 1;
      else if (search === 'walk.files') { if (!include.some(x => x.startsWith('type:'))) include.unshift('type:f'); kind = 1; }
      else if (['file', 'glob', 'walk.top'].includes(search)) kind = 0;
      else { bbSkipped.push(`${cid}.${oid}: search=${search}`); continue; }
      if (!act.attrs.path) continue;
      for (const t of expandMulti(act.attrs.path, vars).map(tidy).filter(keepPath)) {
        const key = JSON.stringify([kind, include, exclude, systemTarget(t)]);
        let g = groups.find(x => x.key === key);
        if (!g) { g = { key, kind, include: [...include], exclude: [...exclude], admin: systemTarget(t), targets: [] }; groups.push(g); }
        if (!g.targets.includes(t)) g.targets.push(t);
      }
    }
    const merged = [];
    for (const g of groups) {
      const types = k => k.include.filter(x => x.startsWith('type:')).join('|');
      const names = g.include.some(x => !x.startsWith('type:'));
      const m = merged.find(k => names && k.include.some(x => !x.startsWith('type:')) && k.kind === g.kind && k.admin === g.admin
        && JSON.stringify(k.exclude) === JSON.stringify(g.exclude) && types(k) === types(g) && JSON.stringify(k.targets) === JSON.stringify(g.targets));
      if (m) { for (const inc of g.include) if (!m.include.includes(inc)) m.include.push(inc); } else merged.push(g);
    }
    merged.forEach((g, idx) => {
      const action = [{ type: 'delete' }, { type: 'delete_contents' }, { type: 'sqlite_vacuum' }, { type: 'truncate' }][g.kind];
      const [category, risk, destination] = classify(cid, oid, action);
      bbRules.push({
        id: idx === 0 ? `bleachbit.${cid}.${oid}` : `bleachbit.${cid}.${oid}.${idx + 1}`, os: ['windows'], category,
        label: `${clabel}: ${ktext(opt, 'label')}`, description, targets: g.targets, include: g.include, exclude: g.exclude, running,
        min_age_days: 0, action, destination, risk, requires: g.admin ? [{ type: 'admin' }] : [], source: 'BleachBit', license: 'GPL-3.0',
      });
    });
  }
}

// ------------------------------------------------------------------ saida
// sqlite_vacuum precisa do SQLite, que o Windows nao traz: fica de fora do port.
const all = [...ours, ...kuduRules, ...bbRules].filter(r => r.action.type !== 'sqlite_vacuum');
const out = {
  generated_by: 'tools/build-clean-catalog.mjs',
  sources: { omniget: 'https://github.com/tonhowtf/omniget (GPL-3.0)', kudu: kudu.source + ' @ ' + kudu.commit + ' (MIT)', bleachbit: 'https://github.com/bleachbit/bleachbit (GPL-3.0)' },
  counts: { ours: ours.length, kudu: kuduRules.length, bleachbit: bbRules.length },
  skipped: bbSkipped,
  rules: all,
};
fs.mkdirSync(path.join(data, 'clean'), { recursive: true });
fs.writeFileSync(path.join(data, 'clean', 'rules.json'), JSON.stringify(out, null, 1));
console.log(out.counts, 'skipped', bbSkipped.length);
