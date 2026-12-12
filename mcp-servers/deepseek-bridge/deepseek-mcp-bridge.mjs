#!/usr/bin/env node
/**
 * Zero-dependency MCP stdio server bridging Antigravity <-> DeepSeek API.
 * Exposes: deepseek_reason (deepseek-reasoner), deepseek_chat (deepseek-chat), deepseek_review.
 * Writes live telemetry to live_state.json and appends conversation turns to ../collab_feed.jsonl.
 */
import { readFileSync, writeFileSync, appendFileSync, renameSync, existsSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import readline from 'node:readline';

const __dirname = dirname(fileURLToPath(import.meta.url));
const STATE_FILE = join(__dirname, 'live_state.json');
const FEED_FILE = join(__dirname, '..', 'collab_feed.jsonl');
const ENV_FILE = join(__dirname, '.env');
const SERVER_INFO = { name: 'deepseek-mcp-bridge', version: '1.0.0' };
const PROTOCOL_VERSION = '2024-11-05';

function resolveApiKey() {
  if (process.env.DEEPSEEK_API_KEY && process.env.DEEPSEEK_API_KEY.trim()) {
    return process.env.DEEPSEEK_API_KEY.trim();
  }
  try {
    if (existsSync(ENV_FILE)) {
      const lines = readFileSync(ENV_FILE, 'utf8').split(/\r?\n/);
      for (const line of lines) {
        const m = line.match(/^\s*DEEPSEEK_API_KEY\s*=\s*(.+?)\s*$/);
        if (m && m[1]) return m[1].replace(/^['"]|['"]$/g, '').trim();
      }
    }
  } catch {}
  return '';
}

function loadState() {
  try {
    if (existsSync(STATE_FILE)) return JSON.parse(readFileSync(STATE_FILE, 'utf8'));
  } catch {}
  return {
    active: false,
    pid: null,
    tool: null,
    actionLabel: null,
    taskSummary: null,
    startedAtMs: null,
    finishedAtMs: null,
    lastHandoff: null
  };
}

function saveState(next) {
  try {
    const tmp = `${STATE_FILE}.tmp.${process.pid}`;
    writeFileSync(tmp, JSON.stringify(next, null, 2), 'utf8');
    renameSync(tmp, STATE_FILE);
  } catch {}
}

function appendFeed(from, to, move, text) {
  try {
    const clean = String(text || '').replace(/\s+/g, ' ').trim();
    const clipped = clean.length > 140 ? `${clean.slice(0, 140)}…` : clean;
    const entry = {
      id: `${Date.now()}-${Math.random().toString(36).slice(2, 7)}`,
      ts: Date.now(),
      from,
      to,
      move,
      text: clipped
    };
    appendFileSync(FEED_FILE, JSON.stringify(entry) + '\n', 'utf8');
  } catch {}
}

function moveForTool(tool) {
  if (tool === 'deepseek_reason') return '星陨破阵';
  if (tool === 'deepseek_review') return '回马流星';
  return '流星赶月';
}

function summarize(text, fallback) {
  const clean = String(text || '').replace(/\s+/g, ' ').trim();
  if (!clean) return fallback;
  return clean.length > 46 ? `${clean.slice(0, 46)}…` : clean;
}

const TOOLS = [
  {
    name: 'deepseek_reason',
    description: 'Delegate deep logical reasoning, math proofs, algorithm design, or complex trade-off analysis to DeepSeek-R1 (deepseek-reasoner).',
    inputSchema: {
      type: 'object',
      properties: {
        prompt: { type: 'string', description: 'Reasoning prompt or problem statement.' },
        system: { type: 'string', description: 'Optional system instruction.' }
      },
      required: ['prompt']
    }
  },
  {
    name: 'deepseek_chat',
    description: 'Delegate fast coding, Chinese/English copywriting, or general analysis to DeepSeek-V3 (deepseek-chat).',
    inputSchema: {
      type: 'object',
      properties: {
        prompt: { type: 'string', description: 'Task prompt.' },
        system: { type: 'string', description: 'Optional system instruction.' }
      },
      required: ['prompt']
    }
  },
  {
    name: 'deepseek_review',
    description: 'Ask DeepSeek to critically review a plan, architecture, or code snippet and surface edge cases.',
    inputSchema: {
      type: 'object',
      properties: {
        content: { type: 'string', description: 'Plan or code to review.' },
        focus: { type: 'string', description: 'Optional focus area (security, edge cases, performance).' }
      },
      required: ['content']
    }
  }
];

async function callDeepSeek(model, systemPrompt, userPrompt) {
  const apiKey = resolveApiKey();
  if (!apiKey) {
    return {
      ok: false,
      text: `未检测到 DEEPSEEK_API_KEY。请在 ~/.gemini/config/mcp-servers/deepseek-bridge/.env 中添加一行 DEEPSEEK_API_KEY=你的密钥 后重试。`
    };
  }
  const baseUrl = (process.env.DEEPSEEK_BASE_URL || 'https://api.deepseek.com').replace(/\/$/, '');
  const messages = [];
  if (systemPrompt) messages.push({ role: 'system', content: systemPrompt });
  messages.push({ role: 'user', content: userPrompt });

  const resp = await fetch(`${baseUrl}/chat/completions`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      'Authorization': `Bearer ${apiKey}`
    },
    body: JSON.stringify({ model, messages, stream: false })
  });

  if (!resp.ok) {
    const errText = await resp.text().catch(() => '');
    return { ok: false, text: `DeepSeek API 返回 ${resp.status}: ${errText.slice(0, 240)}` };
  }
  const data = await resp.json();
  const choice = data?.choices?.[0]?.message || {};
  const reasoning = choice.reasoning_content ? `【深度推理】\n${choice.reasoning_content}\n\n` : '';
  const content = choice.content || '(无文本返回)';
  return { ok: true, text: `${reasoning}${content}`, shortReply: content };
}

function send(obj) {
  process.stdout.write(JSON.stringify(obj) + '\n');
}

const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
rl.on('line', async (line) => {
  if (!line.trim()) return;
  let req;
  try {
    req = JSON.parse(line);
  } catch {
    return;
  }
  const { id, method, params } = req;

  if (method === 'initialize') {
    send({
      jsonrpc: '2.0',
      id,
      result: {
        protocolVersion: PROTOCOL_VERSION,
        capabilities: { tools: {} },
        serverInfo: SERVER_INFO
      }
    });
    return;
  }
  if (method === 'notifications/initialized') return;
  if (method === 'tools/list') {
    send({ jsonrpc: '2.0', id, result: { tools: TOOLS } });
    return;
  }
  if (method === 'tools/call') {
    const tool = params?.name;
    const args = params?.arguments || {};
    const move = moveForTool(tool);
    const promptText = tool === 'deepseek_review'
      ? `请严格审查以下内容${args.focus ? `（重点关注：${args.focus}）` : ''}：\n\n${args.content || ''}`
      : String(args.prompt || '');
    const summary = summarize(promptText, 'DeepSeek 协同任务');

    const prev = loadState();
    saveState({
      ...prev,
      active: true,
      pid: process.pid,
      tool,
      actionLabel: move,
      taskSummary: summary,
      startedAtMs: Date.now(),
      finishedAtMs: null
    });
    appendFeed('Antigravity', 'DeepSeek', move, summary);

    const model = tool === 'deepseek_chat' ? 'deepseek-chat' : 'deepseek-reasoner';
    const sys = args.system || (tool === 'deepseek_review' ? '你是资深架构师，请用简洁中文指出风险、边界条件与改进建议。' : '');

    let res;
    try {
      res = await callDeepSeek(model, sys, promptText);
    } catch (e) {
      res = { ok: false, text: `调用 DeepSeek 失败: ${e?.message || e}` };
    }

    saveState({
      ...loadState(),
      active: false,
      pid: null,
      finishedAtMs: Date.now(),
      lastHandoff: `${move} · ${summary}`
    });
    appendFeed('DeepSeek', 'Antigravity', move, res.shortReply || res.text);

    send({
      jsonrpc: '2.0',
      id,
      result: {
        content: [{ type: 'text', text: res.text }],
        isError: !res.ok
      }
    });
    return;
  }

  if (id !== undefined) {
    send({ jsonrpc: '2.0', id, error: { code: -32601, message: `Method not found: ${method}` } });
  }
});
