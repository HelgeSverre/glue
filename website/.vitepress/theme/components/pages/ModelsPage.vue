<script setup lang="ts">
import { computed, ref } from "vue";
import recommended from "../../../../generated/models.recommended.json";

interface ModelRow {
  id: string;
  provider: string;
  name?: string;
  recommended?: boolean;
  capabilities?: string[];
  notes?: string;
}

const allModels = recommended as ModelRow[];

type FilterId = "all" | "hosted" | "local" | "vision" | "reasoning";
const filter = ref<FilterId>("all");
const copiedRef = ref<string | null>(null);
const copiedYaml = ref(false);

const filters: { id: FilterId; label: string }[] = [
  { id: "all", label: "All" },
  { id: "hosted", label: "Hosted" },
  { id: "local", label: "Local (Ollama)" },
  { id: "vision", label: "Vision" },
  { id: "reasoning", label: "Reasoning" },
];

const filtered = computed(() =>
  allModels.filter((m) => {
    switch (filter.value) {
      case "hosted":
        return m.provider !== "ollama";
      case "local":
        return m.provider === "ollama";
      case "vision":
        return (m.capabilities ?? []).includes("vision");
      case "reasoning":
        return (m.capabilities ?? []).includes("reasoning");
      default:
        return true;
    }
  }),
);

function displayCaps(caps?: string[]) {
  return (caps ?? []).filter((c) => c !== "chat");
}

async function copyModelCmd(refStr: string) {
  try {
    await navigator.clipboard.writeText(`glue -m ${refStr}`);
    copiedRef.value = refStr;
    setTimeout(() => {
      if (copiedRef.value === refStr) copiedRef.value = null;
    }, 1400);
  } catch {
    /* ignore */
  }
}

const customYaml = `providers:
  local-vllm:
    adapter: openai
    base_url: http://localhost:8000/v1
    auth:
      api_key: none
    models:
      qwen4-35b-a3b:
        capabilities: [chat, tools, reasoning, coding]`;

async function copyYaml() {
  try {
    await navigator.clipboard.writeText(customYaml);
    copiedYaml.value = true;
    setTimeout(() => (copiedYaml.value = false), 1400);
  } catch {
    /* ignore */
  }
}

const adapters = [
  {
    name: "anthropic",
    protocol: "Anthropic Messages API",
    auth: "ANTHROPIC_API_KEY",
    notes: "Prompt caching and adaptive thinking.",
  },
  {
    name: "openai",
    protocol: "Responses & Chat Completions",
    auth: "API key or none",
    notes: "Also powers OpenCode Go, Mistral, Groq, OpenRouter, vLLM, and LM Studio.",
  },
  {
    name: "gemini",
    protocol: "Google Gemini API",
    auth: "GEMINI_API_KEY",
    notes: "Free and paid tiers with native thinking levels.",
  },
  {
    name: "ollama",
    protocol: "Local Ollama API (:11434)",
    auth: "None (local)",
    notes: "Local thinking controls, tool calling, and vision.",
  },
  {
    name: "copilot",
    protocol: "GitHub Copilot",
    auth: "OAuth device flow",
    notes: "Sign in via /provider add or glue web.",
  },
];

const efforts = ["off", "minimal", "low", "medium", "high", "xhigh", "max"];
</script>

<template>
  <main class="pg">
    <header class="pg-hero">
      <h1 class="pg-h1">Models &amp; Providers</h1>
      <p class="pg-lead">
        A curated catalog addressed as <code>provider/model</code>. Credentials
        stay out of project config — resolved from env vars or
        <code>~/.glue/credentials.json</code>.
      </p>
      <p class="pg-source">
        Source:
        <a
          href="https://github.com/helgesverre/glue/blob/main/docs/reference/models.yaml"
          target="_blank"
          rel="noreferrer"
          >docs/reference/models.yaml</a
        >
        · <FeatureStatus status="shipping" />
      </p>
    </header>

    <!-- ─── Band 1: Filterable Catalog ────────────────────────────────── -->
    <section class="band">
      <div class="band-label">Recommended</div>
      <div class="band-body">
        <div class="filter-bar">
          <div class="filter-tabs" role="tablist" aria-label="Filter models">
            <button
              v-for="f in filters"
              :key="f.id"
              type="button"
              role="tab"
              class="filter-tab"
              :aria-selected="filter === f.id"
              @click="filter = f.id"
            >
              {{ f.label }}
            </button>
          </div>
          <span class="filter-hint">click a model to copy <code>glue -m</code></span>
        </div>

        <div class="table-wrap">
          <table class="m-table">
            <thead>
              <tr>
                <th scope="col">Model</th>
                <th scope="col">Capabilities</th>
                <th scope="col">Notes</th>
              </tr>
            </thead>
            <tbody>
              <tr v-for="m in filtered" :key="`${m.provider}/${m.id}`">
                <td class="m-id">
                  <button
                    type="button"
                    class="m-copy-btn"
                    @click="copyModelCmd(`${m.provider}/${m.id}`)"
                    :title="`Copy glue -m ${m.provider}/${m.id}`"
                  >
                    <code>{{ m.provider }}/{{ m.id }}</code>
                    <span
                      v-if="copiedRef === `${m.provider}/${m.id}`"
                      class="m-copied"
                      >copied ✓</span
                    >
                  </button>
                </td>
                <td>
                  <div class="m-caps">
                    <span
                      v-for="c in displayCaps(m.capabilities)"
                      :key="c"
                      class="m-cap"
                      >{{ c }}</span
                    >
                  </div>
                </td>
                <td class="m-notes">{{ m.notes ?? "" }}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>
    </section>

    <!-- ─── Band 2: Five Native Adapters ──────────────────────────────── -->
    <section class="band">
      <div class="band-label">Five adapters</div>
      <div class="band-body">
        <p class="band-lead">
          Each major backend speaks its native wire protocol rather than
          flattening everything through one compatibility layer.
        </p>

        <dl class="adapter-list">
          <div v-for="a in adapters" :key="a.name" class="adapter-row">
            <dt>
              <code>adapter: {{ a.name }}</code>
              <span class="ad-proto">{{ a.protocol }}</span>
            </dt>
            <dd>
              <span class="ad-note">{{ a.notes }}</span>
              <span class="ad-auth">{{ a.auth }}</span>
            </dd>
          </div>
        </dl>
      </div>
    </section>

    <!-- ─── Band 3: Reasoning & Custom Overrides ──────────────────────── -->
    <section class="band">
      <div class="band-label">Reasoning &amp; custom</div>
      <div class="band-body">
        <div class="two-col">
          <div class="col-copy">
            <h2 class="sub-h2">Explicit reasoning effort</h2>
            <p class="sub-p">
              Set defaults under <code>reasoning.effort</code>, override a run
              with <code>glue --reasoning high</code>, or change mid-session
              with <code>/reasoning</code>.
            </p>
            <div class="effort-row" aria-label="Reasoning effort levels">
              <span v-for="e in efforts" :key="e" class="effort-chip">{{ e }}</span>
            </div>
            <p class="sub-p" style="margin-block-start: 1.25rem">
              Drop a <code>models.yaml</code> into <code>~/.glue/</code> to
              override catalog entries or register vLLM, LM Studio, or an
              internal gateway.
            </p>
            <p class="band-links">
              <a href="/docs/using-glue/models-and-providers"
                >Models &amp; providers guide →</a
              >
            </p>
          </div>

          <div class="code-box">
            <div class="code-bar">
              <span>~/.glue/models.yaml</span>
              <button
                type="button"
                class="code-copy"
                :class="{ copied: copiedYaml }"
                @click="copyYaml"
              >
                {{ copiedYaml ? "copied ✓" : "copy" }}
              </button>
            </div>
            <pre class="code-pre"><code>{{ customYaml }}</code></pre>
          </div>
        </div>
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

/* ── Filter Bar + Model Table ─────────────────────────────────────────── */
.filter-bar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 0.75rem;
  border: 1px solid var(--line);
  border-block-end: none;
  padding-inline: 0.5rem 0.9rem;
  background: #0b0b0f;
}

.filter-tabs {
  display: flex;
  flex-wrap: wrap;
  gap: 0.15rem;
}

.filter-tab {
  position: relative;
  border: none;
  background: transparent;
  color: var(--fg-3);
  font-family: var(--vp-font-family-mono);
  font-size: 0.76rem;
  padding: 0.65rem 0.75rem;
  cursor: pointer;
}

.filter-tab:hover {
  color: var(--fg-2);
}

.filter-tab[aria-selected="true"] {
  color: var(--fg);
}

.filter-tab[aria-selected="true"]::after {
  content: "";
  position: absolute;
  inset: auto 0 0;
  border-block-end: 2px solid var(--accent);
}

.filter-hint {
  font-family: var(--vp-font-family-mono);
  font-size: 0.7rem;
  color: var(--fg-3);
}

.table-wrap {
  overflow-x: auto;
  border: 1px solid var(--line);
  background: var(--surface);
}

.m-table {
  inline-size: 100%;
  border-collapse: collapse;
  font-size: 0.88rem;
}

.m-table th,
.m-table td {
  padding: 0.7rem 0.85rem;
  border-block-end: 1px solid var(--line);
  text-align: left;
  vertical-align: middle;
}

.m-table tbody tr:last-child td {
  border-block-end: none;
}

.m-table thead th {
  font-family: var(--vp-font-family-mono);
  font-size: 0.68rem;
  font-weight: 500;
  text-transform: uppercase;
  letter-spacing: 0.08em;
  color: var(--fg-3);
  background: #0b0b0f;
}

.m-table tbody tr:hover td {
  background: rgba(255, 255, 255, 0.015);
}

.m-id {
  white-space: nowrap;
}

.m-copy-btn {
  display: inline-flex;
  align-items: center;
  gap: 0.5rem;
  border: none;
  background: transparent;
  padding: 0;
  cursor: pointer;
  text-align: left;
}

.m-copy-btn:hover code {
  color: var(--accent);
}

.m-copied {
  font-family: var(--vp-font-family-mono);
  font-size: 0.7rem;
  color: var(--glue-success);
}

.m-caps {
  display: flex;
  flex-wrap: wrap;
  gap: 0.28rem;
}

.m-cap {
  font-family: var(--vp-font-family-mono);
  font-size: 0.68rem;
  color: var(--fg-2);
  border: 1px solid var(--line);
  padding: 0.08rem 0.35rem;
}

.m-notes {
  color: var(--fg-2);
  font-size: 0.83rem;
  line-height: 1.45;
}

/* ── Five Adapters List ───────────────────────────────────────────────── */
.adapter-list {
  margin: 0;
  border-block-start: 1px solid var(--line);
}

.adapter-row {
  display: grid;
  grid-template-columns: 15.5rem minmax(0, 1fr);
  gap: 0.5rem 1.5rem;
  padding-block: 0.9rem;
  border-block-end: 1px solid var(--line);
  align-items: baseline;
}

@media (max-width: 680px) {
  .adapter-row {
    grid-template-columns: 1fr;
  }
}

.adapter-row dt {
  display: flex;
  flex-direction: column;
  gap: 0.15rem;
}

.adapter-row dt code {
  font-size: 0.84rem;
  font-weight: 600;
}

.ad-proto {
  font-size: 0.76rem;
  color: var(--fg-3);
}

.adapter-row dd {
  margin: 0;
  display: flex;
  flex-wrap: wrap;
  justify-content: space-between;
  gap: 0.35rem 1rem;
  align-items: baseline;
}

.ad-note {
  font-size: 0.86rem;
  color: var(--fg-2);
}

.ad-auth {
  font-family: var(--vp-font-family-mono);
  font-size: 0.72rem;
  color: var(--fg-3);
}

/* ── Reasoning & Custom Override ──────────────────────────────────────── */
.two-col {
  display: grid;
  grid-template-columns: minmax(0, 1fr) minmax(0, 1fr);
  gap: 2rem;
  align-items: start;
}

@media (max-width: 820px) {
  .two-col {
    grid-template-columns: 1fr;
  }
}

.sub-h2 {
  margin: 0 0 0.55rem;
  font-family: var(--vp-font-family-mono);
  font-size: 0.96rem;
  font-weight: 500;
  color: var(--fg);
}

.sub-p {
  margin: 0 0 1rem;
  font-size: 0.86rem;
  line-height: 1.55;
  color: var(--fg-2);
}

.effort-row {
  display: flex;
  flex-wrap: wrap;
  gap: 0.3rem;
}

.effort-chip {
  font-family: var(--vp-font-family-mono);
  font-size: 0.72rem;
  color: var(--fg-2);
  border: 1px solid var(--line);
  background: var(--surface);
  padding: 0.22rem 0.5rem;
}

.col-copy,
.code-box {
  min-inline-size: 0;
}

.code-box {
  border: 1px solid var(--line);
  background: #0b0b0f;
}

.code-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 0.55rem 0.95rem;
  border-block-end: 1px solid var(--line);
  font-family: var(--vp-font-family-mono);
  font-size: 0.72rem;
  color: var(--fg-3);
}

.code-copy {
  border: 1px solid var(--line-strong);
  background: transparent;
  color: var(--fg-3);
  font-family: var(--vp-font-family-mono);
  font-size: 0.7rem;
  padding: 0.18rem 0.5rem;
  cursor: pointer;
}

.code-copy:hover {
  color: var(--fg);
}

.code-copy.copied {
  color: var(--glue-success);
}

.code-pre {
  margin: 0;
  padding: 1rem;
  font-family: var(--vp-font-family-mono);
  font-size: 0.78rem;
  line-height: 1.7;
  color: var(--fg);
  overflow-x: auto;
}

.band-links {
  margin: 1rem 0 0;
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
