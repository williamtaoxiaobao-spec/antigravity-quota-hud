#!/usr/bin/env node
/**
 * Antigravity <-> Gemini live collaboration telemetry & dispatch helper.
 * Writes real-time state to ~/.gemini/config/mcp-servers/gemini-bridge/live_state.json
 * so AntigravityQuotaHUD smoothly brings Gemini (八卦刀) into the Triad arena.
 *
 * Usage:
 *   node gemini-dispatch.mjs start --move "星月双斩" --summary "深度研究方案"
 *   node gemini-dispatch.mjs finish --summary "已完成深度研究"
 *   node gemini-dispatch.mjs run --move "顺水推舟" --summary "调用 Gemini 分析" -- <cmd> [args...]
 */
import { spawn } from 'node:child_process';
import { readFileSync, writeFileSync, appendFileSync, renameSync, existsSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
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

function loadState() {
  try {
    if (existsSync(STATE_FILE)) return JSON.parse(readFileSync(STATE_FILE, 'utf8'));
  } catch {}
  return {
    active: false,
    pid: null,
    actionLabel: null,
    taskSummary: null,
    startedAtMs: null,
    finishedAtMs: null,
    lastHandoff: null
  };
}

function saveState(next) {
  const tmp = `${STATE_FILE}.tmp.${process.pid}`;
  writeFileSync(tmp, JSON.stringify(next, null, 2), 'utf8');
  renameSync(tmp, STATE_FILE);
}

const argv = process.argv.slice(2);
const cmd = argv[0] || 'status';

function parseOpts(args) {
  const opts = { move: '缠头裹脑', summary: 'Gemini 协同任务', subcmd: [] };
  const sepIdx = args.indexOf('--');
  const flagPart = sepIdx >= 0 ? args.slice(0, sepIdx) : args;
  if (sepIdx >= 0) opts.subcmd = args.slice(sepIdx + 1);
  for (let i = 0; i < flagPart.length; i++) {
    if (flagPart[i] === '--move' && flagPart[i + 1]) opts.move = flagPart[++i];
    else if (flagPart[i] === '--summary' && flagPart[i + 1]) opts.summary = flagPart[++i];
  }
  return opts;
}

if (cmd === 'start') {
  const opts = parseOpts(argv.slice(1));
  const prev = loadState();
  saveState({
    ...prev,
    active: true,
    pid: process.ppid || process.pid,
    actionLabel: opts.move,
    taskSummary: opts.summary,
    startedAtMs: Date.now(),
    finishedAtMs: null
  });
  appendFeed('Antigravity', 'Gemini', opts.move, opts.summary);
} else if (cmd === 'finish') {
  const opts = parseOpts(argv.slice(1));
  const prev = loadState();
  saveState({
    ...prev,
    active: false,
    pid: null,
    finishedAtMs: Date.now(),
    lastHandoff: `${prev.actionLabel || opts.move} · ${opts.summary}`
  });
  appendFeed('Gemini', 'Antigravity', prev.actionLabel || opts.move, opts.summary);
} else if (cmd === 'run') {
  const opts = parseOpts(argv.slice(1));
  if (!opts.subcmd.length) {
    console.error('Usage: gemini-dispatch.mjs run --move <move> --summary <text> -- <cmd> [args...]');
    process.exit(1);
  }
  const prev = loadState();
  saveState({
    ...prev,
    active: true,
    pid: process.pid,
    actionLabel: opts.move,
    taskSummary: opts.summary,
    startedAtMs: Date.now(),
    finishedAtMs: null
  });
  const child = spawn(opts.subcmd[0], opts.subcmd.slice(1), { stdio: 'inherit' });
  child.on('close', (code) => {
    const cur = loadState();
    saveState({
      ...cur,
      active: false,
      pid: null,
      finishedAtMs: Date.now(),
      lastHandoff: `${opts.move} · ${opts.summary}`
    });
    process.exit(code ?? 0);
  });
} else {
  console.log(JSON.stringify(loadState(), null, 2));
}
