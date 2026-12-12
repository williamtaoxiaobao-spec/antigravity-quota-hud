#!/usr/bin/env node
/**
 * Zero-dependency MCP stdio server bridging Antigravity <-> OpenAI Codex CLI.
 * Exposes: codex_exec, codex_reply, codex_review.
 * Writes real-time collaboration telemetry to live_state.json for Antigravity Quota HUD.
 */
import { spawn } from 'node:child_process';
import { mkdtempSync, readFileSync, writeFileSync, appendFileSync, renameSync, rmSync, existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname, basename } from 'node:path';
import { fileURLToPath } from 'node:url';
import readline from 'node:readline';

const __dirname = dirname(fileURLToPath(import.meta.url));
const CODEX_BIN = process.env.CODEX_BIN || (process.platform === 'win32' ? 'codex.cmd' : 'codex');
const STATE_FILE = join(__dirname, 'live_state.json');
const FEED_FILE = join(__dirname, '..', 'collab_feed.jsonl');

function appendFeed(from, to, move, text) {
  try {
    const clean = String(text || '').replace(/\s+/g, ' ').trim();
    const clipped = clean.length > 140 ? `${clean.slice(0, 140)}…` : clean;
    appendFileSync(FEED_FILE, JSON.stringify({
      id: `${Date.now()}-${Math.random().toString(36).slice(2, 7)}`,
      ts: Date.now(),
      from,
      to,
      move,
      text: clipped
    }) + '\n', 'utf8');
  } catch {}
}
const SERVER_INFO = { name: 'codex-mcp-bridge', version: '1.1.0' };
const PROTOCOL_VERSION = '2024-11-05';

function loadState() {
  try {
    if (existsSync(STATE_FILE)) {
      return JSON.parse(readFileSync(STATE_FILE, 'utf8'));
    }
  } catch {}
  return {
    active: false,
    phase: 'idle',
    tool: null,
    actionLabel: null,
    taskSummary: null,
    repo: null,
    worktree: false,
    startedAtMs: null,
    finishedAtMs: null,
    lastHandoff: null,
    recentEvents: []
  };
}

function saveState(next) {
  try {
    const tmp = `${STATE_FILE}.tmp.${process.pid}`;
    writeFileSync(tmp, JSON.stringify(next, null, 2), 'utf8');
    renameSync(tmp, STATE_FILE);
  } catch {}
}

function actionLabelFor(tool, sandbox, worktree) {
  if (tool === 'codex_review') return '仙人指路';
  if (tool === 'codex_reply') return '云剑回传';
  if (worktree) return '燕子抄水';
  if (sandbox === 'read-only') return '太极听劲';
  return '太极云剑';
}

function summarizePrompt(prompt, fallback) {
  const clean = String(prompt || '').replace(/\s+/g, ' ').trim();
  if (!clean) return fallback;
  return clean.length > 42 ? `${clean.slice(0, 42)}…` : clean;
}

const TOOLS = [
  {
    name: 'codex_exec',
    description:
      'Delegate a coding, refactoring, debugging, or testing task to OpenAI Codex CLI non-interactively. Returns Codex output and a thread_id for follow-up via codex_reply.',
    inputSchema: {
      type: 'object',
      properties: {
        prompt: { type: 'string', description: 'Clear, actionable task instructions for Codex.' },
        cwd: { type: 'string', description: 'Absolute path to target working directory.' },
        sandbox: {
          type: 'string',
          enum: ['read-only', 'workspace-write'],
          description: 'Sandbox mode (default: workspace-write). Use read-only for analysis/audits.'
        },
        worktree: {
          type: 'boolean',
          description: 'Run Codex in a new isolated Git worktree to avoid conflicting with Antigravity edits.'
        },
        model: { type: 'string', description: 'Optional model override for Codex.' }
      },
      required: ['prompt']
    }
  },
  {
    name: 'codex_reply',
    description: 'Continue an existing Codex session/thread by thread_id (or --last).',
    inputSchema: {
      type: 'object',
      properties: {
        prompt: { type: 'string', description: 'Follow-up message or feedback for Codex.' },
        thread_id: { type: 'string', description: 'Thread/session ID returned by codex_exec (omit to resume last).' },
        cwd: { type: 'string', description: 'Absolute path to working directory.' }
      },
      required: ['prompt']
    }
  },
  {
    name: 'codex_review',
    description: 'Ask OpenAI Codex to perform an independent non-interactive code review on a repository.',
    inputSchema: {
      type: 'object',
      properties: {
        cwd: { type: 'string', description: 'Absolute path to the Git repository to review.' },
        uncommitted: { type: 'boolean', description: 'Review staged, unstaged, and untracked changes (default: true if no base/commit).' },
        base: { type: 'string', description: 'Review changes against this base branch (e.g. main).' },
        commit: { type: 'string', description: 'Review changes introduced by a specific commit SHA.' },
        prompt: { type: 'string', description: 'Optional custom review focus instructions.' }
      },
      required: ['cwd']
    }
  }
];

function runCodex(args, cwd, stdinText = null, timeoutMs = 600_000) {
  return new Promise((resolve) => {
    const env = { ...process.env };
    delete env.TERM;
    const child = spawn(CODEX_BIN, args, {
      cwd: cwd || process.cwd(),
      env,
      shell: process.platform === 'win32',
      stdio: ['pipe', 'pipe', 'pipe']
    });

    let stdout = '';
    let stderr = '';
    let killed = false;

    const timer = setTimeout(() => {
      killed = true;
      try { child.kill('SIGTERM'); } catch {}
    }, timeoutMs);

    child.stdout.on('data', (d) => { stdout += d.toString('utf8'); });
    child.stderr.on('data', (d) => { stderr += d.toString('utf8'); });

    child.on('error', (err) => {
      clearTimeout(timer);
      resolve({ code: -1, stdout, stderr: err.message, killed });
    });

    child.on('close', (code) => {
      clearTimeout(timer);
      resolve({ code: code ?? 1, stdout, stderr, killed });
    });

    if (stdinText !== null) {
      child.stdin.write(stdinText);
    }
    child.stdin.end();
  });
}

function parseJsonlEvents(stdout) {
  let threadId = null;
  let lastAgentText = '';
  for (const line of stdout.split(/\r?\n/)) {
    const trimmed = line.trim();
    if (!trimmed.startsWith('{')) continue;
    try {
      const ev = JSON.parse(trimmed);
      if (ev.thread_id && !threadId) threadId = ev.thread_id;
      if (ev.type === 'thread.started' && ev.thread_id) threadId = ev.thread_id;
      if (ev.type === 'item.completed' && ev.item?.type === 'agent_message' && typeof ev.item.text === 'string') {
        lastAgentText = ev.item.text;
      }
    } catch {}
  }
  return { threadId, lastAgentText };
}

async function handleToolCall(name, args = {}) {
  const tempDir = mkdtempSync(join(tmpdir(), 'codex-mcp-'));
  const lastMsgFile = join(tempDir, 'last_message.txt');
  const cwd = args.cwd || process.cwd();
  const repo = basename(cwd) || 'workspace';
  const startedAtMs = Date.now();
  const actionLabel = actionLabelFor(name, args.sandbox, Boolean(args.worktree));
  const taskSummary = summarizePrompt(args.prompt, actionLabel);

  const prev = loadState();
  saveState({
    ...prev,
    active: true,
    phase: 'running',
    tool: name,
    actionLabel,
    taskSummary,
    repo,
    worktree: Boolean(args.worktree),
    pid: process.pid,
    startedAtMs,
    finishedAtMs: null
  });
  appendFeed('Antigravity', 'Codex', actionLabel, taskSummary || `${actionLabel} (${repo})`);

  let outcome = { isError: false, content: [{ type: 'text', text: '' }] };
  try {
    if (name === 'codex_exec') {
      const prompt = String(args.prompt || '').trim();
      if (!prompt) {
        outcome = { isError: true, content: [{ type: 'text', text: 'Missing required argument: prompt' }] };
        return outcome;
      }
      const sandbox = args.sandbox === 'read-only' ? 'read-only' : 'workspace-write';
      const cliArgs = [
        'exec', '--json', '--color', 'never', '--skip-git-repo-check',
        '-s', sandbox, '-C', cwd, '-o', lastMsgFile
      ];
      if (args.worktree === true) cliArgs.push('--worktree');
      if (args.model) cliArgs.push('-m', String(args.model));
      cliArgs.push('-');

      const res = await runCodex(cliArgs, cwd, prompt);
      const { threadId, lastAgentText } = parseJsonlEvents(res.stdout);
      const fileText = existsSync(lastMsgFile) ? readFileSync(lastMsgFile, 'utf8').trim() : '';
      const finalReply = fileText || lastAgentText || res.stdout.trim() || res.stderr.trim();
      const header = threadId ? `[Codex thread_id: ${threadId}]\n\n` : '';
      if (res.code !== 0 && !finalReply) {
        outcome = { isError: true, content: [{ type: 'text', text: `Codex exited with code ${res.code}:\n${res.stderr}` }] };
      } else {
        outcome = {
          isError: res.code !== 0 && !fileText && !lastAgentText,
          content: [{ type: 'text', text: `${header}${finalReply}` }]
        };
      }
      return outcome;
    }

    if (name === 'codex_reply') {
      const prompt = String(args.prompt || '').trim();
      if (!prompt) {
        outcome = { isError: true, content: [{ type: 'text', text: 'Missing required argument: prompt' }] };
        return outcome;
      }
      const cliArgs = ['exec', 'resume', '--json', '--skip-git-repo-check', '-o', lastMsgFile];
      if (args.thread_id) cliArgs.push(String(args.thread_id));
      else cliArgs.push('--last');
      cliArgs.push('-');

      const res = await runCodex(cliArgs, cwd, prompt);
      const { threadId, lastAgentText } = parseJsonlEvents(res.stdout);
      const fileText = existsSync(lastMsgFile) ? readFileSync(lastMsgFile, 'utf8').trim() : '';
      const finalReply = fileText || lastAgentText || res.stdout.trim() || res.stderr.trim();
      const header = threadId ? `[Codex thread_id: ${threadId}]\n\n` : '';
      outcome = {
        isError: res.code !== 0 && !fileText && !lastAgentText,
        content: [{ type: 'text', text: `${header}${finalReply}` }]
      };
      return outcome;
    }

    if (name === 'codex_review') {
      const cliArgs = ['review'];
      if (args.base) cliArgs.push('--base', String(args.base));
      else if (args.commit) cliArgs.push('--commit', String(args.commit));
      else cliArgs.push('--uncommitted');

      const prompt = args.prompt ? String(args.prompt).trim() : null;
      if (prompt) cliArgs.push('-');

      const res = await runCodex(cliArgs, cwd, prompt);
      const output = (res.stdout.trim() || res.stderr.trim() || '(No review output)');
      outcome = {
        isError: res.code !== 0 && !res.stdout.trim(),
        content: [{ type: 'text', text: output }]
      };
      return outcome;
    }

    outcome = { isError: true, content: [{ type: 'text', text: `Unknown tool: ${name}` }] };
    return outcome;
  } finally {
    const finishedAtMs = Date.now();
    const durationSec = Math.max(1, Math.round((finishedAtMs - startedAtMs) / 1000));
    const status = outcome.isError ? 'error' : 'done';
    const cur = loadState();
    const event = {
      timestampMs: finishedAtMs,
      from: 'Antigravity',
      to: 'Codex',
      actionLabel,
      repo,
      worktree: Boolean(args.worktree),
      status,
      durationSec
    };
    const recent = [event, ...(Array.isArray(cur.recentEvents) ? cur.recentEvents : [])].slice(0, 5);
    saveState({
      ...cur,
      active: false,
      phase: status,
      tool: name,
      actionLabel,
      taskSummary,
      repo,
      worktree: Boolean(args.worktree),
      startedAtMs,
      finishedAtMs,
      lastHandoff: `Antigravity → Codex · ${actionLabel} (${repo}, ${durationSec}s)`,
      recentEvents: recent
    });
    const replyPreview = outcome?.content?.[0]?.text || `${actionLabel}完成 (${durationSec}s)`;
    appendFeed('Codex', 'Antigravity', actionLabel, replyPreview);
    try { rmSync(tempDir, { recursive: true, force: true }); } catch {}
  }
}

function send(msg) {
  process.stdout.write(JSON.stringify(msg) + '\n');
}

const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
rl.on('line', async (line) => {
  const trimmed = line.trim();
  if (!trimmed) return;
  let req;
  try {
    req = JSON.parse(trimmed);
  } catch {
    return;
  }

  const { id, method, params } = req;
  if (method === 'notifications/initialized' || id === undefined) return;

  try {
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
    } else if (method === 'tools/list') {
      send({ jsonrpc: '2.0', id, result: { tools: TOOLS } });
    } else if (method === 'tools/call') {
      const result = await handleToolCall(params?.name, params?.arguments || {});
      send({ jsonrpc: '2.0', id, result });
    } else if (method === 'ping') {
      send({ jsonrpc: '2.0', id, result: {} });
    } else {
      send({ jsonrpc: '2.0', id, error: { code: -32601, message: `Method not found: ${method}` } });
    }
  } catch (err) {
    send({ jsonrpc: '2.0', id, error: { code: -32603, message: err?.message || String(err) } });
  }
});
