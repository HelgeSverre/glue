<script setup lang="ts">
import { computed, ref } from "vue";

interface TreeNode {
  id: string;
  name: string;
  tag: string;
  summary: string;
  sample: string;
}

const files: TreeNode[] = [
  {
    id: "meta",
    name: "meta.json",
    tag: "meta-v5",
    summary:
      "Session identity, active model_ref, reasoning effort, git branch/SHA, title lifecycle, token totals, and optional cloud sandbox metadata.",
    sample: `{
  "schema_version": 5,
  "id": "1798550634760-93780-3nif31",
  "glue_version": "0.12.0",
  "cwd": "/Users/helge/code/slugify",
  "model_ref": "anthropic/claude-sonnet-5-6",
  "reasoning_effort": "medium",
  "title": "Fix edge-hyphen bug in slugify",
  "token_count": 19034
}`,
  },
  {
    id: "jsonl",
    name: "conversation.jsonl",
    tag: "event-v1",
    summary:
      "Append-only JSON-lines transcript. Crash-safe, tail -f friendly, validated by glue session validate.",
    sample: `{"schema_version":1,"sequence":1,"type":"user_message","text":"Fix edge hyphens","images":[{"path":"attachments/a8f2.png"}]}
{"schema_version":1,"sequence":2,"type":"tool_call","id":"c1","name":"edit_file","arguments":{"path":"lib/slugify.dart"}}
{"schema_version":1,"sequence":3,"type":"tool_result","call_id":"c1","success":true,"summary":"+5 -1"}
{"schema_version":1,"sequence":4,"type":"assistant_message","model_ref":"anthropic/claude-sonnet-5-6","text":"5/5 tests passed."}`,
  },
  {
    id: "attachments",
    name: "attachments/<sha256>.<ext>",
    tag: "images",
    summary:
      "Content-addressed PNG, JPEG, WebP, or GIF attachments (<= 10 MiB) persisted from TUI, Web UI, and ACP. Copied into forks and base64-inlined by /share.",
    sample: `attachments/
└── a8f2c19d4e...png   # 46 KB · 1240×540 · deduplicated by SHA-256

# Served authenticated by glue web:
GET /sessions/<id>/attachments/a8f2c19d4e...png`,
  },
  {
    id: "spills",
    name: "tool-outputs/<callId>.txt",
    tag: "spillover",
    summary:
      "Oversized tool results spill to disk so huge command logs or file outputs never blow up the model context window.",
    sample: `tool-outputs/
└── call_bash_3.txt    # full untruncated stdout/stderr

# Model receives a concise head/tail summary + path pointer.`,
  },
  {
    id: "state",
    name: "state.json",
    tag: "runtime state",
    summary:
      "Optional session-scoped runtime state such as custom Docker mounts and ephemeral browser container IDs.",
    sample: `{
  "version": 1,
  "docker": {
    "mounts": [{ "host_path": "/Users/helge/code/shared", "mode": "rw" }]
  }
}`,
  },
  {
    id: "lock",
    name: ".lock",
    tag: "advisory PID",
    summary:
      "Advisory PID lock held while a live Glue process owns the session. Lets glue web and CLI coordinate safely.",
    sample: `{"pid": 93780, "started_at": "2026-12-29T13:24:00.000Z"}`,
  },
  {
    id: "mbox",
    name: "runtime.mbox",
    tag: "cloud patches",
    summary:
      "Created on shutdown for Daytona, Sprites, and Modal sessions. Contains git format-patch commits ready for glue session diff / apply.",
    sample: `glue session diff 1798550634760-93780-3nif31
glue session apply 1798550634760-93780-3nif31`,
  },
];

const selectedFileId = ref<string>("jsonl");
const selectedFile = computed(
  () => files.find((f) => f.id === selectedFileId.value) ?? files[0],
);

const eventGroups = [
  {
    group: "Conversation",
    items: [
      { name: "user_message", desc: "Prompt text + optional images[] refs." },
      { name: "assistant_message", desc: "Streamed model reply + model_ref." },
      { name: "assistant_thinking", desc: "Reasoning trace when retained." },
      { name: "agent_notice", desc: "Structured harness notices." },
    ],
  },
  {
    group: "Tooling & Accounting",
    items: [
      { name: "tool_call", desc: "Tool id, name, and JSON arguments." },
      { name: "tool_result", desc: "Output, success, status, summary, metadata." },
      { name: "usage", desc: "Input/output/cache/reasoning token totals." },
      { name: "compaction", desc: "Durable /compact checkpoint record." },
    ],
  },
  {
    group: "Titles & Subagents",
    items: [
      { name: "title_generated / title_reevaluated", desc: "Auto-title lifecycle." },
      { name: "subagent_spawned / completed", desc: "Child agent launch & finish." },
      { name: "subagent_event / subagent_usage", desc: "Forwarded activity & tokens." },
    ],
  },
];

const cliCmds = [
  { cmd: "glue --continue", desc: "Resume the most recent session" },
  { cmd: "glue --resume", desc: "Open the interactive session picker" },
  { cmd: "glue session list", desc: "List local sessions and cloud patches" },
  { cmd: "glue session show <id>", desc: "Inspect session metadata and summary" },
  { cmd: "glue session diff <id>", desc: "View captured cloud runtime.mbox diff" },
  { cmd: "glue session apply <id>", desc: "Apply cloud patch via git am" },
  { cmd: "glue session validate --all", desc: "Validate meta-v5 + event-v1 schemas" },
  { cmd: "glue acp --persist", desc: "Persist ACP editor sessions to disk" },
];
</script>

<template>
  <main class="pg">
    <header class="pg-hero">
      <h1 class="pg-h1">Sessions</h1>
      <p class="pg-lead">
        Plain-text, append-only JSONL under <code>~/.glue/sessions/</code>.
        Shared directly between the TUI, <code>glue web</code>, and
        <code>glue acp --persist</code> — no SaaS, no telemetry upload.
      </p>
      <p class="pg-source">
        Source:
        <a
          href="https://github.com/helgesverre/glue/blob/main/docs/reference/session-storage.md"
          target="_blank"
          rel="noreferrer"
          >docs/reference/session-storage.md</a
        >
        · <FeatureStatus status="shipping" />
      </p>
    </header>

    <!-- ─── Band 1: Interactive Directory Anatomy ─────────────────────── -->
    <section class="band">
      <div class="band-label">On disk</div>
      <div class="band-body">
        <p class="band-lead">
          Each session lives in a timestamped folder (<code>0700</code> dir,
          <code>0600</code> files). Pick any file to inspect its role and shape.
        </p>

        <div class="anatomy">
          <div class="tree" role="tablist" aria-label="Session directory files">
            <div class="tree-root">~/.glue/sessions/&lt;session-id&gt;/</div>
            <button
              v-for="f in files"
              :key="f.id"
              type="button"
              role="tab"
              class="tree-row"
              :aria-selected="selectedFileId === f.id"
              @click="selectedFileId = f.id"
            >
              <span class="tree-name">{{ f.name }}</span>
              <span class="tree-tag">{{ f.tag }}</span>
            </button>
          </div>

          <div class="inspector">
            <div class="insp-head">
              <code>{{ selectedFile.name }}</code>
              <span class="insp-tag">{{ selectedFile.tag }}</span>
            </div>
            <p class="insp-desc">{{ selectedFile.summary }}</p>
            <pre class="insp-pre"><code>{{ selectedFile.sample }}</code></pre>
          </div>
        </div>
      </div>
    </section>

    <!-- ─── Band 2: Event Schema ──────────────────────────────────────── -->
    <section class="band">
      <div class="band-label">Event schema</div>
      <div class="band-body">
        <p class="band-lead">
          Every appended line conforms to <code>conversation-event-v1</code>
          with monotonic <code>sequence</code>, UTC timestamp, and optional
          <code>turn_id</code> / <code>request_id</code>.
        </p>

        <div class="ev-groups">
          <div v-for="g in eventGroups" :key="g.group" class="ev-col">
            <div class="ev-group-title">{{ g.group }}</div>
            <dl class="ev-dl">
              <div v-for="item in g.items" :key="item.name">
                <dt><code>{{ item.name }}</code></dt>
                <dd>{{ item.desc }}</dd>
              </div>
            </dl>
          </div>
        </div>
      </div>
    </section>

    <!-- ─── Band 3: CLI, Slash & Web UI ───────────────────────────────── -->
    <section class="band">
      <div class="band-label">Workflows</div>
      <div class="band-body">
        <div class="wf-grid">
          <div>
            <ul class="cmd-list">
              <li v-for="c in cliCmds" :key="c.cmd">
                <code>{{ c.cmd }}</code>
                <span>{{ c.desc }}</span>
              </li>
            </ul>
          </div>

          <div class="wf-side">
            <div class="slash-box">
              <div class="slash-head">Inside a session</div>
              <dl class="slash-dl">
                <div>
                  <dt><code>/history</code></dt>
                  <dd>Browse turns and fork a self-contained session (copies referenced images).</dd>
                </div>
                <div>
                  <dt><code>/rewind</code></dt>
                  <dd>Restore pre-turn workspace file edits without touching git history.</dd>
                </div>
                <div>
                  <dt><code>/share</code></dt>
                  <dd>Export Markdown, Gist, or standalone HTML with base64-inlined images.</dd>
                </div>
              </dl>
            </div>

            <a href="/docs/using-glue/web-ui" class="web-preview">
              <img
                src="/media/glue-web.png"
                alt="Glue Web UI session browser"
                width="1520"
                height="900"
                loading="lazy"
              />
              <span>Open in browser with <code>glue web</code> (:4583) →</span>
            </a>
          </div>
        </div>

        <p class="band-links">
          <a href="/docs/using-glue/sessions">Sessions guide →</a>
          <a href="/docs/advanced/observability">Local logs &amp; tracing →</a>
        </p>
      </div>
    </section>
  </main>
</template>

<style scoped>
.pg {
  --fg: #f4f4f6;
  --fg-2: #9a9aa8;
  --fg-3: #686876;
  --line: #1c1c23;
  --line-strong: #2b2b35;
  --surface: #0f0f13;
  --accent: var(--glue-accent);

  color: var(--fg);
  font-family: var(--vp-font-family-base);
}

.pg code {
  font-family: var(--vp-font-family-mono);
  font-size: 0.88em;
  color: var(--fg);
  background: transparent;
  padding: 0;
}

.pg-hero {
  padding-block: 0.25rem 3rem;
}

.pg-h1 {
  font-family: var(--vp-font-family-mono);
  font-size: clamp(2rem, 4vw, 3.25rem);
  font-weight: 400;
  line-height: 1.08;
  letter-spacing: -0.03em;
  margin: 0 0 1rem;
}

.pg-lead {
  font-size: 1rem;
  line-height: 1.6;
  color: var(--fg-2);
  max-inline-size: 62ch;
  margin: 0 0 1rem;
}

.pg-source {
  margin: 0;
  font-family: var(--vp-font-family-mono);
  font-size: 0.74rem;
  color: var(--fg-3);
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 0.5rem;
}

.pg-source a {
  color: var(--fg-2);
  text-decoration: underline;
  text-underline-offset: 0.24em;
  text-decoration-color: var(--line-strong);
}

.pg-source a:hover {
  color: var(--fg);
  text-decoration-color: var(--accent);
}

.band {
  display: grid;
  grid-template-columns: 200px minmax(0, 1fr);
  gap: 2.25rem;
  padding-block: 3.25rem;
  border-block-start: 1px solid var(--line);
}

@media (max-width: 820px) {
  .band {
    grid-template-columns: 1fr;
    gap: 1.25rem;
    padding-block: 2.5rem;
  }
}

.band-label {
  font-family: var(--vp-font-family-mono);
  font-size: 0.82rem;
  color: var(--fg);
  padding-block-start: 0.12rem;
}

.band-body {
  min-inline-size: 0;
}

.band-lead {
  margin: 0 0 1.5rem;
  font-size: 0.94rem;
  line-height: 1.6;
  color: var(--fg-2);
  max-inline-size: 60ch;
}

/* ── Directory Anatomy Explorer ───────────────────────────────────────── */
.anatomy {
  display: grid;
  grid-template-columns: minmax(250px, 0.9fr) minmax(0, 1.3fr);
  border: 1px solid var(--line);
  background: var(--surface);
}

@media (max-width: 820px) {
  .anatomy {
    grid-template-columns: 1fr;
  }
}

.tree {
  border-inline-end: 1px solid var(--line);
  display: flex;
  flex-direction: column;
}

@media (max-width: 820px) {
  .tree {
    border-inline-end: none;
    border-block-end: 1px solid var(--line);
  }
}

.tree-root {
  font-family: var(--vp-font-family-mono);
  font-size: 0.72rem;
  color: var(--fg-3);
  padding: 0.7rem 0.95rem;
  border-block-end: 1px solid var(--line);
  background: #0b0b0f;
}

.tree-row {
  position: relative;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 0.75rem;
  padding: 0.65rem 0.95rem;
  border: none;
  border-block-end: 1px solid var(--line);
  background: transparent;
  cursor: pointer;
  text-align: left;
  transition: background-color 120ms ease;
}

.tree-row:last-child {
  border-block-end: none;
}

.tree-row:hover {
  background: rgba(255, 255, 255, 0.02);
}

.tree-row[aria-selected="true"] {
  background: #14141b;
}

.tree-row[aria-selected="true"] .tree-name {
  color: var(--accent);
}

.tree-name {
  font-family: var(--vp-font-family-mono);
  font-size: 0.78rem;
  color: var(--fg);
}

.tree-tag {
  font-family: var(--vp-font-family-mono);
  font-size: 0.66rem;
  color: var(--fg-3);
  flex-shrink: 0;
}

.inspector {
  display: flex;
  flex-direction: column;
  background: #0b0b0f;
  min-inline-size: 0;
}

.insp-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 0.7rem 1rem;
  border-block-end: 1px solid var(--line);
}

.insp-head code {
  font-size: 0.82rem;
  font-weight: 600;
}

.insp-tag {
  font-family: var(--vp-font-family-mono);
  font-size: 0.68rem;
  color: var(--fg-3);
}

.insp-desc {
  margin: 0;
  padding: 0.9rem 1rem;
  font-size: 0.84rem;
  line-height: 1.55;
  color: var(--fg-2);
  border-block-end: 1px solid var(--line);
}

.insp-pre {
  margin: 0;
  padding: 1rem;
  font-family: var(--vp-font-family-mono);
  font-size: 0.74rem;
  line-height: 1.7;
  color: var(--fg-2);
  overflow-x: auto;
  flex: 1;
}

/* ── Event Schema Columns ─────────────────────────────────────────────── */
.ev-groups {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  border-inline-start: 1px solid var(--line);
  border-block-start: 1px solid var(--line);
}

@media (max-width: 820px) {
  .ev-groups {
    grid-template-columns: 1fr;
  }
}

.ev-col {
  padding: 1.15rem 1.1rem;
  border-inline-end: 1px solid var(--line);
  border-block-end: 1px solid var(--line);
}

.ev-group-title {
  font-family: var(--vp-font-family-mono);
  font-size: 0.72rem;
  color: var(--fg-3);
  text-transform: uppercase;
  letter-spacing: 0.08em;
  margin-block-end: 0.9rem;
}

.ev-dl {
  margin: 0;
  display: flex;
  flex-direction: column;
  gap: 0.8rem;
}

.ev-dl dt code {
  font-size: 0.8rem;
  font-weight: 600;
}

.ev-dl dd {
  margin: 0.15rem 0 0;
  font-size: 0.8rem;
  line-height: 1.45;
  color: var(--fg-2);
}

/* ── Workflows Grid ───────────────────────────────────────────────────── */
.wf-grid {
  display: grid;
  grid-template-columns: minmax(0, 1.1fr) minmax(0, 0.95fr);
  gap: 2rem;
  align-items: start;
}

@media (max-width: 820px) {
  .wf-grid {
    grid-template-columns: 1fr;
  }
}

.cmd-list {
  list-style: none;
  margin: 0;
  padding: 0;
  border-block-start: 1px solid var(--line);
}

.cmd-list li {
  display: flex;
  flex-wrap: wrap;
  justify-content: space-between;
  gap: 0.25rem 0.85rem;
  padding-block: 0.65rem;
  border-block-end: 1px solid var(--line);
  font-size: 0.82rem;
}

.cmd-list li span {
  color: var(--fg-3);
}

.wf-side {
  display: flex;
  flex-direction: column;
  gap: 1.15rem;
}

.slash-box {
  border: 1px solid var(--line);
  background: var(--surface);
  padding: 1.1rem;
}

.slash-head {
  font-family: var(--vp-font-family-mono);
  font-size: 0.72rem;
  color: var(--fg-3);
  text-transform: uppercase;
  letter-spacing: 0.08em;
  margin-block-end: 0.75rem;
}

.slash-dl {
  margin: 0;
  display: flex;
  flex-direction: column;
  gap: 0.75rem;
}

.slash-dl dt code {
  font-size: 0.82rem;
  font-weight: 600;
}

.slash-dl dd {
  margin: 0.15rem 0 0;
  font-size: 0.82rem;
  line-height: 1.45;
  color: var(--fg-2);
}

.web-preview {
  display: block;
  border: 1px solid var(--line);
  background: #0b0b0f;
  text-decoration: none;
  overflow: hidden;
  transition: border-color 120ms ease;
}

.web-preview:hover {
  border-color: var(--line-strong);
}

.web-preview img {
  display: block;
  inline-size: 100%;
  block-size: auto;
}

.web-preview span {
  display: block;
  padding: 0.65rem 0.85rem;
  border-block-start: 1px solid var(--line);
  font-family: var(--vp-font-family-mono);
  font-size: 0.74rem;
  color: var(--fg-2);
}

.band-links {
  display: flex;
  flex-wrap: wrap;
  gap: 1.25rem;
  margin: 1.75rem 0 0;
  font-family: var(--vp-font-family-mono);
  font-size: 0.78rem;
}

.band-links a {
  color: var(--fg);
  text-decoration: underline;
  text-underline-offset: 0.24em;
  text-decoration-color: var(--line-strong);
}

.band-links a:hover {
  text-decoration-color: var(--accent);
}
</style>
