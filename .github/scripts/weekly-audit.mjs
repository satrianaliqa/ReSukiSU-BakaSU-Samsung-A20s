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

const MAX_TOTAL_CHARS = Number(process.env.MAX_TOTAL_CHARS || 20000);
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
        results.push(path.relative(rootDir, fullPath));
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
  const shuffled = shuffle(files);
  const chunks = [];
  let totalChars = 0;
  let filesIncluded = 0;

  for (const relPath of shuffled) {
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

    const numbered = formatWithLineNumbers(raw);
    const block = `=== FILE: ${relPath} ===\n${numbered}\n`;

    if (totalChars + block.length > MAX_TOTAL_CHARS) {
      if (filesIncluded === 0) {
        chunks.push(block.slice(0, MAX_TOTAL_CHARS));
        totalChars = MAX_TOTAL_CHARS;
        filesIncluded += 1;
      }
      continue;
    }

    chunks.push(block);
    totalChars += block.length;
    filesIncluded += 1;
  }

  return { context: chunks.join('\n'), filesIncluded, totalChars };
}

async function runAudit(codeContext, openIssues) {
  const systemPrompt = [
    'You are a skeptical senior Linux kernel & systems engineer performing a weekly read-only code audit.',
    'Report AT MOST 1 to 2 concrete, high-signal findings (real bugs, edge cases, logic flaws, memory/FD leaks, security issues, or clear dead code).',
    'STRICTLY DO NOT nitpick style, naming, comments, or formatting.',
    'STRICTLY DO NOT duplicate or overlap with any existing open issue listed by the user.',
    'Every finding MUST cite the exact file path and exact line number(s) from the provided numbered source code.',
    'If there are no concrete, verifiable findings in this batch, return shouldCreateIssue: false.',
    'Respond ONLY with a valid JSON object matching this exact schema:',
    '{ "shouldCreateIssue": boolean, "title": string, "body": string }',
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

  const res = await fetch(MODELS_API, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${AI_API_KEY}`,
      Accept: 'application/json',
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({
      model: AI_MODEL,
      temperature: 0.2,
      response_format: { type: 'json_object' },
      messages: [
        { role: 'system', content: systemPrompt },
        { role: 'user', content: userPrompt },
      ],
    }),
  });

  if (!res.ok) {
    throw new Error(`AI API returned HTTP ${res.status}`);
  }

  const rawText = await res.text();
  let data;
  try {
    data = JSON.parse(rawText);
  } catch {
    throw new Error(`AI API returned non-JSON response (HTTP ${res.status}, length ${rawText.length})`);
  }
  const content = data?.choices?.[0]?.message?.content;
  if (!content) {
    throw new Error('Empty response from GitHub Models API');
  }

  return JSON.parse(content);
}

async function createIssue(title, body) {
  const footer =
    '\n\n---\n_Issue ini dibuat secara otomatis oleh workflow audit kode mingguan **read-only** (`weekly-code-audit.yml`). Silakan verifikasi manual sebelum melakukan perubahan._';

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

  const { context, filesIncluded, totalChars } = buildCodeContext(allFiles, rootDir);
  console.log(`Selected ${filesIncluded} files (${totalChars} chars, limit ${MAX_TOTAL_CHARS}).`);

  if (!context) {
    console.log('No readable source files found. Skipping audit.');
    return;
  }

  const result = await runAudit(context, openIssues);
  if (result?.shouldCreateIssue === true && typeof result.title === 'string' && result.title.trim()) {
    const issue = await createIssue(result.title.trim(), String(result.body || '').trim());
    console.log(`Created issue #${issue.number}: ${issue.html_url}`);
  } else {
    console.log('No concrete findings in this batch. Skipping issue creation.');
  }
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
