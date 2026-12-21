import fs from 'node:fs';
import path from 'node:path';

const REPO = process.env.GITHUB_REPOSITORY;
const TOKEN = process.env.GITHUB_TOKEN;
const AI_BASE_URL = process.env.AI_BASE_URL;
const AI_API_KEY = process.env.AI_API_KEY;
const AI_MODEL = process.env.AI_MODEL;

if (!REPO || !TOKEN) {
  console.error('Missing required env vars: GITHUB_REPOSITORY or GITHUB_TOKEN');
  process.exit(1);
}

if (!AI_BASE_URL || !AI_API_KEY || !AI_MODEL) {
  console.error('Missing required AI secrets: AI_BASE_URL, AI_API_KEY, or AI_MODEL');
  process.exit(1);
}

const MAX_TOTAL_CHARS = Number(process.env.MAX_TOTAL_CHARS || 32000);
const ALLOWED_EXT = new Set(['.c', '.h', '.S', '.sh', '.py', '.mjs', '.yml', '.yaml']);
const IGNORE_DIRS = new Set([
  '.git',
  'node_modules',
  'out',
  'build',
  'toolchain',
  'KernelSU-Next',
  'Documentation',
  'firmware',
  'samples',
  'tools',
  'certs',
  'virt',
  'patches',
]);

const GITHUB_API = 'https://api.github.com';
const MODELS_API = AI_BASE_URL.replace(/\/+$/, '').endsWith('/chat/completions')
  ? AI_BASE_URL.replace(/\/+$/, '')
  : `${AI_BASE_URL.replace(/\/+$/, '')}/chat/completions`;

const PRIORITY_PREFIXES = [
  'drivers/android/',
  'drivers/input/fingerprint/',
  'drivers/input/misc/qpnp-power-on.c',
  'drivers/input/touchscreen/',
  'drivers/gpu/msm/',
  'drivers/media/platform/msm/camera_v2/',
  'drivers/char/adsprpc',
  'drivers/staging/android/ion/',
  'drivers/net/wireguard/',
  'fs/susfs',
  'fs/overlayfs/',
  'fs/sdcardfs/',
  'net/netfilter/',
  'net/ipv4/tcp_bbr.c',
  'net/sched/sch_fq.c',
  'security/selinux/',
  'kernel/module.c',
  'ci/',
  'anykernel/',
  'build_kernel.sh',
];

const NON_TARGET_ARCHES = new Set([
  'alpha', 'arc', 'arm', 'avr32', 'blackfin', 'c6x', 'cris', 'frv', 'h8300',
  'hexagon', 'ia64', 'm32r', 'm68k', 'metag', 'microblaze', 'mips', 'mn10300',
  'nios2', 'openrisc', 'parisc', 'powerpc', 's390', 'score', 'sh', 'sparc',
  'tile', 'um', 'unicore32', 'x86', 'xtensa',
]);

function isExcludedPath(relPath) {
  const parts = relPath.split(path.sep);
  if (parts[0] === 'arch' && parts.length > 2 && NON_TARGET_ARCHES.has(parts[1])) {
    return true;
  }
  return false;
}

function isPriorityPath(relPath) {
  const normalized = relPath.split(path.sep).join('/');
  return PRIORITY_PREFIXES.some((prefix) => normalized.startsWith(prefix));
}

function collectFiles(dir, rootDir, results = []) {
  let entries;
  try {
    entries = fs.readdirSync(dir, { withFileTypes: true });
  } catch {
    return results;
  }

  for (const entry of entries) {
    if (IGNORE_DIRS.has(entry.name)) {
      continue;
    }
    const fullPath = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      collectFiles(fullPath, rootDir, results);
    } else if (entry.isFile()) {
      const ext = path.extname(entry.name);
      if (ALLOWED_EXT.has(ext)) {
        const relPath = path.relative(rootDir, fullPath);
        if (!isExcludedPath(relPath)) {
          results.push(relPath);
        }
      }
    }
  }
  return results;
}

function shuffle(array) {
  const arr = [...array];
  for (let i = arr.length - 1; i > 0; i -= 1) {
    const j = Math.floor(Math.random() * (i + 1));
    [arr[i], arr[j]] = [arr[j], arr[i]];
  }
  return arr;
}

function formatWithLineNumbers(content) {
  return content
    .split('\n')
    .map((line, idx) => `${idx + 1}: ${line}`)
    .join('\n');
}

async function fetchOpenIssues() {
  const url = `${GITHUB_API}/repos/${REPO}/issues?state=open&per_page=30`;
  const res = await fetch(url, {
    headers: {
      Authorization: `Bearer ${TOKEN}`,
      Accept: 'application/vnd.github+json',
      'X-GitHub-Api-Version': '2022-11-28',
    },
  });

  if (!res.ok) {
    const text = await res.text();
    throw new Error(`Failed to fetch open issues (${res.status}): ${text}`);
  }

  const items = await res.json();
  return items
    .filter((item) => !item.pull_request)
    .map((item) => `#${item.number}: ${item.title}`);
}

function buildCodeContext(files, rootDir) {
  const priority = shuffle(files.filter(isPriorityPath));
  const others = shuffle(files.filter((f) => !isPriorityPath(f)));
  const ordered = [...priority, ...others];
  const chunks = [];
  const sampledFiles = new Map();
  let totalChars = 0;
  let filesIncluded = 0;

  for (const relPath of ordered) {
    if (totalChars >= MAX_TOTAL_CHARS) {
      break;
    }
    let raw;
    try {
      raw = fs.readFileSync(path.join(rootDir, relPath), 'utf8');
    } catch {
      continue;
    }
    if (!raw || raw.includes('\u0000')) {
      continue;
    }

    const normalizedPath = relPath.split(path.sep).join('/');
    const numbered = formatWithLineNumbers(raw);
    const block = `=== FILE: ${normalizedPath} ===\n${numbered}\n`;

    if (totalChars + block.length > MAX_TOTAL_CHARS) {
      if (filesIncluded === 0) {
        chunks.push(block.slice(0, MAX_TOTAL_CHARS));
        sampledFiles.set(normalizedPath, raw);
        totalChars = MAX_TOTAL_CHARS;
        filesIncluded += 1;
      }
      continue;
    }

    chunks.push(block);
    sampledFiles.set(normalizedPath, raw);
    totalChars += block.length;
    filesIncluded += 1;
  }

  return { context: chunks.join('\n'), filesIncluded, totalChars, sampledFiles };
}

function stripJsonFences(text) {
  const trimmed = String(text || '').trim();
  const match = trimmed.match(/^```(?:json)?\s*([\s\S]*?)\s*```$/i);
  return match ? match[1].trim() : trimmed;
}

async function runAudit(codeContext, openIssues) {
  const systemPrompt = [
    'You are a skeptical senior Linux kernel (4.9.227 ARM64) & systems engineer performing Pass 1 (Constrained Extraction) of a weekly read-only code audit.',
    'Repository context:',
    '- Target: Samsung Galaxy A20s (SM-A207F, Qualcomm SDM450/MSM8953, non-GKI Android 11 One UI 3.1).',
    '- Stack: Linux 4.9.227 + BakaSU (ReSukiSU) + SUSFS v2.3.0.',
    '- Intentional invariants (DO NOT flag as bugs):',
    '  1. Kernel version string stays 4.9.227-perf+ to preserve vendor module vermagic compatibility.',
    '  2. Build identity uses KBUILD_BUILD_USER/KBUILD_BUILD_HOST without root/KSU keywords for stealth.',
    '  3. drivers/android/binder.c must ALWAYS release BINDER_TYPE_FDA FDs on BC_FREE_BUFFER.',
    '  4. arch/arm64/configs/a20s_eur_open_defconfig keeps CONFIG_DEFAULT_BBR=y and CONFIG_DEFAULT_NOOP=y.',
    'Audit rules:',
    '- EXPLICIT PERMISSION TO SAY NO: If the sampled code does not clearly contain a real, verifiable bug, return shouldCreateIssue: false. Do NOT speculate.',
    '- Report AT MOST 1 concrete, high-signal finding (real bug, memory/FD/IRQ leak, race condition, security flaw, or clear logic bug).',
    '- STRICTLY DO NOT nitpick style, naming, comments, formatting, or speculative micro-optimizations.',
    '- STRICTLY DO NOT duplicate or overlap with any existing open issue listed by the user.',
    '- You MUST include exact_quote: a literal, word-for-word line copied verbatim from the cited file (WITHOUT the line number prefix).',
    'Respond ONLY with a valid JSON object matching this exact schema:',
    '{ "shouldCreateIssue": boolean, "file_path": string, "line_number": number, "exact_quote": string, "title": string, "body": string }',
  ].join('\n');

  const issuesSection =
    openIssues.length > 0
      ? openIssues.join('\n')
      : '(none)';

  const userPrompt = [
    `Repository: ${REPO}`,
    '',
    'Existing open issues (DO NOT duplicate these):',
    issuesSection,
    '',
    'Sampled source files for this run:',
    codeContext,
  ].join('\n');

  return callLLM(systemPrompt, userPrompt, 0.2);
}

async function callLLM(systemPrompt, userPrompt, temperature = 0.2) {
  let lastError;
  for (let attempt = 1; attempt <= 2; attempt += 1) {
    const res = await fetch(MODELS_API, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${AI_API_KEY}`,
        Accept: 'application/json',
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        model: AI_MODEL,
        temperature,
        response_format: { type: 'json_object' },
        messages: [
          { role: 'system', content: systemPrompt },
          { role: 'user', content: userPrompt },
        ],
      }),
    });

    if (!res.ok) {
      lastError = new Error(`AI API returned HTTP ${res.status}`);
      if (attempt < 2) continue;
      throw lastError;
    }

    const rawText = await res.text();
    let data;
    try {
      data = JSON.parse(rawText);
    } catch {
      lastError = new Error(`AI API returned non-JSON response (HTTP ${res.status}, length ${rawText.length})`);
      if (attempt < 2) continue;
      throw lastError;
    }
    const content = data?.choices?.[0]?.message?.content;
    if (!content) {
      lastError = new Error('Empty response from AI API');
      if (attempt < 2) continue;
      throw lastError;
    }

    try {
      return JSON.parse(stripJsonFences(content));
    } catch {
      lastError = new Error(`Model returned invalid JSON (attempt ${attempt})`);
      if (attempt < 2) continue;
      throw lastError;
    }
  }
  throw lastError;
}

async function runAdversarialCritic(codeContext, candidate) {
  const systemPrompt = [
    'You are Pass 3 (Defense Attorney / Adversarial Critic) reviewing a candidate Linux 4.9.227 kernel bug report.',
    'Your ONLY job is to argue AGAINST this finding and prove it is a FALSE_POSITIVE.',
    'Look aggressively for:',
    '- Standard Linux kernel idioms (list_entry() sentinel cursors for list_for_each_entry_continue*(), container_of(), RCU lifetimes, spinlock/mutex guards, ERR_PTR/IS_ERR, goto error paths).',
    '- Upstream sanitization, bounds checks, or callers outside the visible snippet.',
    '- Code paths unreachable or irrelevant on Samsung Galaxy A20s (SM-A207F, ARM64 Android 11).',
    'Set final_verdict strictly to ONE enum value:',
    '- "TRUE_POSITIVE": you tried hard to disprove it and could not; the bug is provable from the visible code alone.',
    '- "FALSE_POSITIVE": the code is safe or explained by a valid kernel idiom.',
    '- "UNABLE_TO_DETERMINE": verifying requires unseen callers, headers, macros, or Kconfig flags.',
    'Respond ONLY with a valid JSON object matching this exact schema:',
    '{ "final_verdict": "TRUE_POSITIVE" | "FALSE_POSITIVE" | "UNABLE_TO_DETERMINE", "is_false_positive": boolean, "reasoning": string }',
  ].join('\n');

  const userPrompt = [
    `File: ${candidate.file_path}:${candidate.line_number}`,
    `Exact quote: ${candidate.exact_quote}`,
    `Title: ${candidate.title}`,
    '',
    'Candidate body:',
    String(candidate.body || ''),
    '',
    'Source code:',
    codeContext,
  ].join('\n');

  return callLLM(systemPrompt, userPrompt, 0.1);
}

async function createIssue(title, body, verificationNotes = []) {
  const notesSection =
    verificationNotes.length > 0
      ? `\n\n### 4-Stage Harness Verification\n${verificationNotes.map((n) => `- ${n}`).join('\n')}`
      : '';
  const footer =
    `${notesSection}\n\n---\n_Issue ini dibuat secara otomatis oleh workflow audit kode mingguan **read-only** (\`weekly-code-audit.yml\`, 4-stage harness: Constrained Hunt → Grounding Gate → Adversarial Critic → Enum Verdict). Silakan verifikasi manual sebelum melakukan perubahan._`;

  const res = await fetch(`${GITHUB_API}/repos/${REPO}/issues`, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${TOKEN}`,
      Accept: 'application/vnd.github+json',
      'Content-Type': 'application/json',
      'X-GitHub-Api-Version': '2022-11-28',
    },
    body: JSON.stringify({
      title: `[AI Audit] ${title}`,
      body: `${body}${footer}`,
      labels: ['ai-audit'],
    }),
  });

  if (!res.ok) {
    const text = await res.text();
    throw new Error(`Failed to create issue (${res.status}): ${text}`);
  }

  return res.json();
}

async function main() {
  const rootDir = process.cwd();
  const allFiles = collectFiles(rootDir, rootDir);
  console.log(`Discovered ${allFiles.length} eligible files.`);

  const openIssues = await fetchOpenIssues();
  console.log(`Loaded ${openIssues.length} open issues for deduplication.`);

  const { context, filesIncluded, totalChars, sampledFiles } = buildCodeContext(allFiles, rootDir);
  console.log(`Selected ${filesIncluded} files (${totalChars} chars, limit ${MAX_TOTAL_CHARS}).`);

  if (!context) {
    console.log('No readable source files found. Skipping audit.');
    return;
  }

  // Stage 1: Constrained Extraction & Permission to Say No
  const result = await runAudit(context, openIssues);
  if (
    result?.shouldCreateIssue !== true ||
    typeof result.title !== 'string' ||
    !result.title.trim()
  ) {
    console.log(`Stage 1 (Hunt): no concrete finding (shouldCreateIssue=${result?.shouldCreateIssue}). Skipping.`);
    return;
  }
  console.log(`Stage 1 candidate: ${result.title.trim()}`);

  // Stage 2: Deterministic Grounding Gate (exact file & quote check)
  const citedPath = String(result.file_path || '').trim();
  const exactQuote = String(result.exact_quote || '').trim();
  const fileRaw = sampledFiles.get(citedPath);
  if (!fileRaw) {
    console.log(`Stage 2 (Grounding Gate) REJECTED: file_path "${citedPath}" not in sampled batch.`);
    return;
  }
  if (!exactQuote || !fileRaw.includes(exactQuote)) {
    console.log(`Stage 2 (Grounding Gate) REJECTED: exact_quote not found verbatim in ${citedPath}.`);
    return;
  }
  console.log(`Stage 2 (Grounding Gate) PASSED: verified verbatim quote in ${citedPath}:${result.line_number || '?'}.`);

  // Stage 3 & 4: Adversarial Refutation + Strict Verdict Enum Gate
  const critic = await runAdversarialCritic(context, result);
  const verdict = String(critic?.final_verdict || 'UNABLE_TO_DETERMINE').toUpperCase();
  if (verdict !== 'TRUE_POSITIVE' || critic?.is_false_positive === true) {
    console.log(`Stage 3/4 (Critic Gate) REJECTED: verdict=${verdict}, reason=${critic?.reasoning || 'none'}`);
    return;
  }
  console.log(`Stage 3/4 (Critic Gate) PASSED: verdict=${verdict}.`);

  const verificationNotes = [
    `**Stage 2 (Grounding Gate):** Verified verbatim quote in \`${citedPath}:${result.line_number || '?'}\`.`,
    `**Stage 3/4 (Adversarial Critic):** \`${verdict}\` — ${String(critic?.reasoning || 'confirmed').trim()}`,
  ];
  const issue = await createIssue(result.title.trim(), String(result.body || '').trim(), verificationNotes);
  console.log(`Created verified issue #${issue.number}: ${issue.html_url}`);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
