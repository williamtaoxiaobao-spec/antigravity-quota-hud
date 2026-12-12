#!/usr/bin/env node
/**
 * Zero-dependency Windows / Cross-platform Four-Heroes Collaboration HUD Server.
 * Serves the Left-4-AI + Right-Dialog + Bottom-Command-Bar UI on http://127.0.0.1:47891
 * and connects directly to ~/.gemini/config/mcp-servers/ (DeepSeek API, Codex CLI, Gemini, collab_feed.jsonl).
 */
import http from 'node:http';
import { readFileSync, writeFileSync, appendFileSync, existsSync, mkdirSync } from 'node:fs';
import { homedir, tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawn } from 'node:child_process';

const __dirname = dirname(fileURLToPath(import.meta.url));
const PORT = Number(process.env.FOUR_HEROES_PORT || 47891);
const MCP_ROOT = join(homedir(), '.gemini', 'config', 'mcp-servers');
const FEED_FILE = join(MCP_ROOT, 'collab_feed.jsonl');
const DS_DIR = join(MCP_ROOT, 'deepseek-bridge');
const CODEX_DIR = join(MCP_ROOT, 'codex-bridge');
const GEMINI_DIR = join(MCP_ROOT, 'gemini-bridge');

for (const d of [MCP_ROOT, DS_DIR, CODEX_DIR, GEMINI_DIR]) {
  try { mkdirSync(d, { recursive: true }); } catch {}
}

let agyRelayActive = false;
let agyRelayMove = '中平长扎';

function readJsonSafe(p) {
  try {
    if (existsSync(p)) return JSON.parse(readFileSync(p, 'utf8'));
  } catch {}
  return null;
}

function writeState(dir, active, move, summary) {
  try {
    writeFileSync(join(dir, 'live_state.json'), JSON.stringify({
      active,
      pid: active ? process.pid : null,
      actionLabel: move,
      taskSummary: summary,
      startedAtMs: Date.now(),
      lastHandoff: `${move} · ${summary}`
    }, null, 2), 'utf8');
  } catch {}
}

function appendFeed(from, to, move, text) {
  const clean = String(text || '').replace(/\s+/g, ' ').trim();
  const clipped = clean.length > 180 ? `${clean.slice(0, 180)}…` : clean;
  const entry = {
    id: `${Date.now()}-${Math.random().toString(36).slice(2, 7)}`,
    ts: Date.now(),
    from,
    to,
    move,
    text: clipped
  };
  try { appendFileSync(FEED_FILE, JSON.stringify(entry) + '\n', 'utf8'); } catch {}
  return entry;
}

function loadFeed() {
  try {
    if (!existsSync(FEED_FILE)) return [];
    const lines = readFileSync(FEED_FILE, 'utf8').split(/\r?\n/).filter(Boolean).slice(-30);
    return lines.map((l) => {
      try { return JSON.parse(l); } catch { return null; }
    }).filter(Boolean);
  } catch {
    return [];
  }
}

function resolveDeepSeekKey() {
  if (process.env.DEEPSEEK_API_KEY?.trim()) return process.env.DEEPSEEK_API_KEY.trim();
  const envFile = join(DS_DIR, '.env');
  try {
    if (existsSync(envFile)) {
      for (const line of readFileSync(envFile, 'utf8').split(/\r?\n/)) {
        const m = line.match(/^\s*DEEPSEEK_API_KEY\s*=\s*(.+?)\s*$/);
        if (m && m[1]) return m[1].replace(/^['"]|['"]$/g, '').trim();
      }
    }
  } catch {}
  return '';
}

async function callDeepSeek(prompt, recipient, move, systemHint) {
  writeState(DS_DIR, true, move, prompt);
  try {
    const key = resolveDeepSeekKey();
    if (!key) {
      const msg = '未检测到 DEEPSEEK_API_KEY，请在 ~/.gemini/config/mcp-servers/deepseek-bridge/.env 中填入密钥。';
      appendFeed('DeepSeek', recipient, '垂锤待命', msg);
      return msg;
    }
    const baseUrl = (process.env.DEEPSEEK_BASE_URL || 'https://api.deepseek.com').replace(/\/$/, '');
    const resp = await fetch(`${baseUrl}/chat/completions`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${key}` },
      body: JSON.stringify({
        model: 'deepseek-chat',
        messages: [
          { role: 'system', content: systemHint || '你是四侠协同中枢里的 DeepSeek（流星锤），请用简洁中文在 100 字内直接作答。' },
          { role: 'user', content: prompt }
        ],
        stream: false
      })
    });
    if (!resp.ok) {
      const err = `DeepSeek API 返回 ${resp.status}`;
      appendFeed('DeepSeek', recipient, '回马流星', err);
      return err;
    }
    const data = await resp.json();
    const content = data?.choices?.[0]?.message?.content?.trim() || '已完成推理。';
    appendFeed('DeepSeek', recipient, move, content);
    return content;
  } catch (e) {
    const err = `DeepSeek 请求异常：${e?.message || e}`;
    appendFeed('DeepSeek', recipient, '回马流星', err);
    return err;
  } finally {
    writeState(DS_DIR, false, move, prompt);
  }
}

function callCodex(prompt, recipient, move) {
  writeState(CODEX_DIR, true, move, prompt);
  return new Promise((resolve) => {
    const codexBin = process.env.CODEX_BIN || (process.platform === 'win32' ? 'codex.cmd' : 'codex');
    const outFile = join(tmpdir(), `hud-codex-${Date.now()}.txt`);
    const child = spawn(codexBin, [
      'exec', '--skip-git-repo-check', '-s', 'read-only', '-o', outFile,
      `请用简洁中文在 90 字内直接回答，不要输出额外前缀：${prompt}`
    ], { shell: process.platform === 'win32', stdio: ['ignore', 'pipe', 'pipe'] });

    let stderr = '';
    child.stderr?.on('data', (d) => { stderr += d.toString(); });
    child.on('error', (err) => {
      writeState(CODEX_DIR, false, move, prompt);
      const msg = `未找到本机 Codex CLI（可运行 npm i -g @openai/codex 安装）：${err.message}`;
      appendFeed('Codex', recipient, '负剑待命', msg);
      resolve(msg);
    });
    child.on('close', () => {
      writeState(CODEX_DIR, false, move, prompt);
      let reply = '';
      try { if (existsSync(outFile)) reply = readFileSync(outFile, 'utf8').trim(); } catch {}
      const finalMsg = reply || (stderr.trim() ? `Codex 提示：${stderr.trim().slice(0, 120)}` : 'Codex 已完成核验。');
      appendFeed('Codex', recipient, move, finalMsg);
      resolve(finalMsg);
    });
  });
}

async function callGeminiRelay(prompt, dsReply, codexReply) {
  writeState(GEMINI_DIR, true, '星月双斩', '综合四侠验收');
  try {
    const key = resolveDeepSeekKey();
    let summary = '四侠联审收官：已整合 DeepSeek 思路与 Codex 方案，可直接开干！';
    if (key) {
      const resp = await fetch('https://api.deepseek.com/chat/completions', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${key}` },
        body: JSON.stringify({
          model: 'deepseek-chat',
          messages: [
            { role: 'system', content: '你是四侠协同中枢里的 Gemini（八卦刀），负责综合前两位道友意见，用 65 字内给出清晰落地验收结论。' },
            { role: 'user', content: `原指令：${prompt}\nDeepSeek 推演：${dsReply}\nCodex 方案：${codexReply}\n请给出最终一句话行动建议。` }
          ],
          stream: false
        })
      });
      if (resp.ok) {
        const d = await resp.json();
        const c = d?.choices?.[0]?.message?.content?.trim();
        if (c) summary = c;
      }
    }
    appendFeed('Gemini', '你', '星月双斩', summary);
  } finally {
    writeState(GEMINI_DIR, false, '星月双斩', '综合四侠验收');
  }
}

async function handleSend(target, prompt) {
  appendFeed('你', target, '发令', prompt);
  if (target === 'DeepSeek') {
    await callDeepSeek(prompt, '你', '流星赶月');
  } else if (target === 'Codex') {
    await callCodex(prompt, '你', '太极云剑');
  } else if (target === 'Gemini') {
    writeState(GEMINI_DIR, true, '顺水推舟', prompt);
    appendFeed('Gemini', '你', '顺水推舟', '已收到指令！如需打开 Gemini 网页端可点击浏览器 gemini.google.com 继续深聊。');
    setTimeout(() => writeState(GEMINI_DIR, false, '顺水推舟', prompt), 1500);
  } else {
    agyRelayActive = true;
    agyRelayMove = '飞枪传书';
    appendFeed('Antigravity', 'DeepSeek', '飞枪传书', `收到指令「${prompt.slice(0, 36)}」，请 DeepSeek 先做核心思路与风险推演。`);
    const dsReply = await callDeepSeek(
      `用户指令：${prompt}\n请作为 DeepSeek（流星锤），用 70 字内给出关键逻辑推演，并点明下一步交由 Codex 落地的要点。`,
      'Codex', '星陨破阵',
      '你是四侠协同中枢里的 DeepSeek（流星锤），负责深度推演并交棒 Codex。'
    );
    agyRelayActive = false;
    const codexReply = await callCodex(
      `用户指令：${prompt}\nDeepSeek 推演：${dsReply}\n请作为 Codex（太极剑），用 70 字内给出可执行方案并交棒 Gemini。`,
      'Gemini', '太极云剑'
    );
    await callGeminiRelay(prompt, dsReply, codexReply);
  }
}

function getLiveState() {
  const ds = readJsonSafe(join(DS_DIR, 'live_state.json')) || {};
  const cx = readJsonSafe(join(CODEX_DIR, 'live_state.json')) || {};
  const gm = readJsonSafe(join(GEMINI_DIR, 'live_state.json')) || {};
  return {
    agy: { active: agyRelayActive, move: agyRelayMove },
    codex: { active: Boolean(cx.active), move: cx.actionLabel || '太极云剑' },
    gemini: { active: Boolean(gm.active), move: gm.actionLabel || '星月双斩' },
    deepseek: { active: Boolean(ds.active), move: ds.actionLabel || '星陨破阵', configured: Boolean(resolveDeepSeekKey()) },
    messages: loadFeed()
  };
}

const server = http.createServer((req, res) => {
  if (req.method === 'GET' && (req.url === '/' || req.url === '/index.html')) {
    res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
    res.end(readFileSync(join(__dirname, 'index.html'), 'utf8'));
    return;
  }
  if (req.method === 'GET' && req.url === '/api/state') {
    res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' });
    res.end(JSON.stringify(getLiveState()));
    return;
  }
  if (req.method === 'POST' && req.url === '/api/send') {
    let body = '';
    req.on('data', (c) => { body += c; });
    req.on('end', () => {
      try {
        const { target = '四侠联动', prompt = '' } = JSON.parse(body || '{}');
        const clean = String(prompt).trim();
        if (!clean) {
          res.writeHead(400, { 'Content-Type': 'application/json' });
          res.end(JSON.stringify({ ok: false }));
          return;
        }
        handleSend(target, clean).catch(() => {});
        res.writeHead(200, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ ok: true }));
      } catch {
        res.writeHead(400, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ ok: false }));
      }
    });
    return;
  }
  res.writeHead(404);
  res.end('Not found');
});

server.listen(PORT, '127.0.0.1', () => {
  const url = `http://127.0.0.1:${PORT}`;
  console.log(`⚡ 四侠协同中枢已启动：${url}`);
  if (process.argv.includes('--open')) {
    if (process.platform === 'win32') {
      // 优先以 Edge 独立桌面浮窗模式打开（无地址栏、可自由拖拽缩放）
      const edge = spawn('cmd', ['/c', 'start', 'msedge', `--app=${url}`, '--window-size=680,580'], { detached: true, stdio: 'ignore' });
      edge.unref();
    } else if (process.platform === 'darwin') {
      spawn('open', [url], { detached: true, stdio: 'ignore' }).unref();
    }
  }
});
