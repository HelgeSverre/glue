<script setup lang="ts">
import { computed, ref } from "vue";

type BackendId =
  | "local"
  | "docker"
  | "browserbase"
  | "browserless"
  | "steel"
  | "anchor"
  | "hyperbrowser";

interface BackendSpec {
  id: BackendId;
  name: string;
  where: string;
  status: "shipping" | "experimental";
  bestFor: string;
  env: string;
  config: string;
}

const backends: BackendSpec[] = [
  {
    id: "local",
    name: "local",
    where: "Your machine · Chrome",
    status: "shipping",
    bestFor: "Fastest local iteration. Set headed: true to watch actions live.",
    env: "None",
    config: `web:
  browser:
    backend: local
    headed: false # set true to watch live`,
  },
  {
    id: "docker",
    name: "docker",
    where: "Local browserless/chrome",
    status: "shipping",
    bestFor: "Keep untrusted browsing off your host; container dies with the session.",
    env: "None (Docker daemon)",
    config: `web:
  browser:
    backend: docker
    docker:
      image: browserless/chrome:latest
      port: 3000`,
  },
  {
    id: "browserbase",
    name: "browserbase",
    where: "Cloud · browserbase.com",
    status: "experimental",
    bestFor: "Hosted sessions with built-in session replays and debugging.",
    env: "BROWSERBASE_API_KEY + BROWSERBASE_PROJECT_ID",
    config: `web:
  browser:
    backend: browserbase
    browserbase:
      project_id: proj_...`,
  },
  {
    id: "browserless",
    name: "browserless",
    where: "Cloud or self-hosted",
    status: "experimental",
    bestFor: "Scale-out hosted Chrome or point base_url at your own server.",
    env: "BROWSERLESS_API_KEY",
    config: `web:
  browser:
    backend: browserless
    browserless:
      base_url: https://chrome.browserless.io`,
  },
  {
    id: "steel",
    name: "steel",
    where: "Cloud · steel.dev",
    status: "experimental",
    bestFor: "Agent-focused cloud browser sessions.",
    env: "STEEL_API_KEY",
    config: `web:
  browser:
    backend: steel`,
  },
  {
    id: "anchor",
    name: "anchor",
    where: "Cloud · anchorbrowser.io",
    status: "experimental",
    bestFor: "Managed agentic browser sessions with live view.",
    env: "ANCHOR_API_KEY",
    config: `web:
  browser:
    backend: anchor`,
  },
  {
    id: "hyperbrowser",
    name: "hyperbrowser",
    where: "Cloud · hyperbrowser.ai",
    status: "experimental",
    bestFor: "Fast-launching hosted agent browser sessions.",
    env: "HYPERBROWSER_API_KEY",
    config: `web:
  browser:
    backend: hyperbrowser`,
  },
];

const selectedBackendId = ref<BackendId>("local");
const copiedBackend = ref(false);
const activeFetchTab = ref<"search" | "fetch">("search");

const selectedBackend = computed(
  () => backends.find((b) => b.id === selectedBackendId.value) ?? backends[0],
);

async function copyBackendConfig() {
  try {
    await navigator.clipboard.writeText(selectedBackend.value.config);
    copiedBackend.value = true;
    setTimeout(() => (copiedBackend.value = false), 1400);
  } catch {
    /* ignore */
  }
}

const actions = [
  {
    verb: "navigate",
    desc: "Open a URL. Waits for load by default (domcontentloaded, networkalmostidle, networkidle).",
  },
  { verb: "click", desc: "Click any CSS selector in the live DOM." },
  { verb: "type", desc: "Fill inputs without reopening the tab." },
  {
    verb: "screenshot",
    desc: "Capture page or element PNG directly into the model as a multimodal ImagePart.",
  },
  {
    verb: "extract_text",
    desc: "Return cleaned markdown of the active page (capped at ~50k tokens).",
  },
  {
    verb: "evaluate",
    desc: "Run JavaScript inside page context and return the result.",
  },
];

const searchProviders = [
  { name: "Brave", env: "BRAVE_API_KEY", note: "General web search, developer plan." },
  { name: "Tavily", env: "TAVILY_API_KEY", note: "Agent-focused summaries with results." },
  { name: "Firecrawl", env: "FIRECRAWL_API_KEY", note: "Search + crawl/scrape on one key." },
  { name: "DuckDuckGo", env: "None (fallback)", note: "Zero-config HTML endpoint fallback." },
];

const pairings = [
  { goal: "Quick fetch or search", pair: "host runtime + any search provider" },
  { goal: "Untrusted site inspection", pair: "docker runtime + docker browser" },
  { goal: "Scanned PDF filing", pair: "any runtime + web_fetch with vision OCR" },
  { goal: "High-volume scraping", pair: "cloud runtime + steel / browserbase" },
];
</script>

<template>
  <main class="pg">
    <header class="pg-hero">
      <h1 class="pg-h1">Web Tools</h1>
      <p class="pg-lead">
        Three built-in tools — <code>web_search</code>, <code>web_fetch</code>,
        and <code>web_browser</code>. Keyed providers light up automatically,
        DuckDuckGo needs zero config, and browser backends swap with one line.
      </p>
    </header>

    <!-- ─── Band 1: The Three Tools ───────────────────────────────────── -->
    <section class="band">
      <div class="band-label">Surface</div>
      <div class="band-body">
        <div class="tool-strip">
          <article class="tool-col">
            <div class="tool-head">
              <code>web_search</code>
              <FeatureStatus status="shipping" />
            </div>
            <p>
              Auto-detects Brave, Tavily, or Firecrawl from env vars, falling
              back to keyless DuckDuckGo.
            </p>
          </article>

          <article class="tool-col">
            <div class="tool-head">
              <code>web_fetch</code>
              <FeatureStatus status="shipping" />
            </div>
            <p>
              HTML → cleaned markdown, PDF → text, with Mistral/OpenAI vision
              OCR for scanned PDFs and optional Jina Reader fallback.
            </p>
          </article>

          <article class="tool-col">
            <div class="tool-head">
              <code>web_browser</code>
              <FeatureStatus status="experimental" />
            </div>
            <p>
              Real Chrome over CDP. One session persists across tool calls in
              the same turn; seven swappable backends.
            </p>
          </article>
        </div>
      </div>
    </section>

    <!-- ─── Band 2: CDP Browser Actions ───────────────────────────────── -->
    <section class="band">
      <div class="band-label">Browser actions</div>
      <div class="band-body">
        <p class="band-lead">
          Six verbs against a persistent browser tab — navigate, fill a form,
          submit, and inspect without reopening the page.
        </p>

        <div class="action-grid">
          <div v-for="a in actions" :key="a.verb" class="action-cell">
            <code class="action-verb">{{ a.verb }}</code>
            <p class="action-desc">{{ a.desc }}</p>
          </div>
        </div>
      </div>
    </section>

    <!-- ─── Band 3: Interactive 7-Backend Selector ────────────────────── -->
    <section class="band">
      <div class="band-label">Browser backends</div>
      <div class="band-body">
        <p class="band-lead">
          All seven implement <code>BrowserEndpointProvider</code>. Pick a
          backend to see its config.
        </p>

        <div class="backend-grid" role="tablist" aria-label="Browser backends">
          <button
            v-for="b in backends"
            :key="b.id"
            type="button"
            role="tab"
            class="backend-cell"
            :aria-selected="selectedBackendId === b.id"
            @click="selectedBackendId = b.id"
          >
            <div class="bc-top">
              <span class="bc-name">{{ b.name }}</span>
              <span class="bc-dot" :data-status="b.status" :title="b.status" />
            </div>
            <span class="bc-where">{{ b.where }}</span>
          </button>
          <a href="/api/web/browser-manager" class="backend-cell backend-ext">
            <div class="bc-top">
              <span class="bc-name">custom CDP</span>
              <span class="bc-arrow">↗</span>
            </div>
            <span class="bc-where">BrowserEndpointProvider</span>
          </a>
        </div>

        <div class="backend-panel">
          <div class="bp-meta">
            <div class="bp-head">
              <code>{{ selectedBackend.name }}</code>
              <FeatureStatus :status="selectedBackend.status" />
            </div>
            <p class="bp-desc">{{ selectedBackend.bestFor }}</p>
            <div class="bp-env">
              <span class="bp-env-label">Env var</span>
              <code>{{ selectedBackend.env }}</code>
            </div>
          </div>

          <div class="bp-code">
            <div class="code-bar">
              <span>~/.glue/config.yaml</span>
              <button
                type="button"
                class="code-copy"
                :class="{ copied: copiedBackend }"
                @click="copyBackendConfig"
              >
                {{ copiedBackend ? "copied ✓" : "copy" }}
              </button>
            </div>
            <pre class="code-pre"><code>{{ selectedBackend.config }}</code></pre>
          </div>
        </div>
      </div>
    </section>

    <!-- ─── Band 4: Search & Fetch Pipelines ──────────────────────────── -->
    <section class="band">
      <div class="band-label">Search &amp; fetch</div>
      <div class="band-body">
        <div class="sf-tabs" role="tablist" aria-label="Search or Fetch details">
          <button
            type="button"
            role="tab"
            class="sf-tab"
            :aria-selected="activeFetchTab === 'search'"
            @click="activeFetchTab = 'search'"
          >
            web_search waterfall
          </button>
          <button
            type="button"
            role="tab"
            class="sf-tab"
            :aria-selected="activeFetchTab === 'fetch'"
            @click="activeFetchTab = 'fetch'"
          >
            web_fetch &amp; PDF OCR
          </button>
        </div>

        <div v-if="activeFetchTab === 'search'" class="sf-panel">
          <dl class="waterfall">
            <div v-for="(p, idx) in searchProviders" :key="p.name">
              <dt>
                <span class="wf-idx">0{{ idx + 1 }}</span>
                <span>{{ p.name }}</span>
              </dt>
              <dd>
                <code>{{ p.env }}</code>
                <span class="wf-note">{{ p.note }}</span>
              </dd>
            </div>
          </dl>
        </div>

        <div v-else class="sf-panel sf-fetch">
          <div class="fetch-points">
            <div>
              <strong>HTML → Markdown</strong>
              <p>Strips navigation chrome and returns clean readable text.</p>
            </div>
            <div>
              <strong>Scanned PDF → Vision OCR</strong>
              <p>
                Falls back to <code>mistral</code> or <code>openai</code> vision
                when a PDF has no text layer.
              </p>
            </div>
            <div>
              <strong>Jina Reader fallback</strong>
              <p>
                Set <code>JINA_API_KEY</code> to route hostile or JS-heavy pages
                through Jina automatically.
              </p>
            </div>
          </div>

          <pre class="code-pre fetch-yaml"><code>web:
  fetch:
    jina_api_key: ${JINA_API_KEY}
  pdf:
    enable_ocr_fallback: true
    ocr_provider: mistral # mistral | openai</code></pre>
        </div>
      </div>
    </section>

    <!-- ─── Band 5: Pairing & Guides ──────────────────────────────────── -->
    <section class="band">
      <div class="band-label">Pairing</div>
      <div class="band-body">
        <div class="pair-grid">
          <div v-for="p in pairings" :key="p.goal" class="pair-cell">
            <div class="pair-goal">{{ p.goal }}</div>
            <div class="pair-val">{{ p.pair }}</div>
          </div>
        </div>

        <p class="band-links">
          <a href="/docs/advanced/web-tools">Web tools guide →</a>
          <a href="/docs/advanced/browser-automation">Browser automation →</a>
          <a href="/runtimes">Runtimes →</a>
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
  margin: 0;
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

/* ── Tool Strip ───────────────────────────────────────────────────────── */
.tool-strip {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  border-inline-start: 1px solid var(--line);
  border-block-start: 1px solid var(--line);
}

@media (max-width: 760px) {
  .tool-strip {
    grid-template-columns: 1fr;
  }
}

.tool-col {
  padding: 1.35rem 1.25rem;
  border-inline-end: 1px solid var(--line);
  border-block-end: 1px solid var(--line);
}

.tool-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 0.5rem;
  margin-block-end: 0.65rem;
}

.tool-head code {
  font-size: 0.95rem;
  font-weight: 600;
}

.tool-col p {
  margin: 0;
  font-size: 0.86rem;
  line-height: 1.55;
  color: var(--fg-2);
}

/* ── 6 CDP Actions Grid ───────────────────────────────────────────────── */
.action-grid {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  border-inline-start: 1px solid var(--line);
  border-block-start: 1px solid var(--line);
}

@media (max-width: 760px) {
  .action-grid {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
}

@media (max-width: 500px) {
  .action-grid {
    grid-template-columns: 1fr;
  }
}

.action-cell {
  padding: 1.15rem 1.1rem;
  border-inline-end: 1px solid var(--line);
  border-block-end: 1px solid var(--line);
}

.action-verb {
  display: block;
  font-size: 0.9rem;
  font-weight: 600;
  color: var(--fg);
  margin-block-end: 0.35rem;
}

.action-desc {
  margin: 0;
  font-size: 0.83rem;
  line-height: 1.5;
  color: var(--fg-2);
}

/* ── 7-Backend Interactive Grid ───────────────────────────────────────── */
.backend-grid {
  display: grid;
  grid-template-columns: repeat(4, minmax(0, 1fr));
  border-inline-start: 1px solid var(--line);
  border-block-start: 1px solid var(--line);
}

@media (max-width: 760px) {
  .backend-grid {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
}

.backend-cell {
  position: relative;
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  gap: 0.2rem;
  padding: 0.95rem 0.9rem;
  border: none;
  border-inline-end: 1px solid var(--line);
  border-block-end: 1px solid var(--line);
  background: transparent;
  text-align: left;
  cursor: pointer;
  transition: background-color 120ms ease;
}

.backend-cell:hover,
.backend-cell[aria-selected="true"] {
  background: var(--surface);
}

.backend-cell[aria-selected="true"]::after {
  content: "";
  position: absolute;
  inset: auto 0 0;
  border-block-end: 2px solid var(--accent);
}

.bc-top {
  inline-size: 100%;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 0.5rem;
}

.bc-name {
  font-family: var(--vp-font-family-mono);
  font-size: 0.86rem;
  font-weight: 600;
  color: var(--fg);
}

.bc-dot {
  inline-size: 6px;
  block-size: 6px;
  border-radius: 50%;
  background: var(--fg-3);
}

.bc-dot[data-status="shipping"] {
  background: var(--glue-success);
}

.bc-dot[data-status="experimental"] {
  background: var(--accent);
}

.bc-where {
  font-size: 0.74rem;
  color: var(--fg-3);
}

.backend-panel {
  display: grid;
  grid-template-columns: minmax(0, 1fr) minmax(0, 1fr);
  border: 1px solid var(--line);
  border-block-start: none;
  background: var(--surface);
}

@media (max-width: 780px) {
  .backend-panel {
    grid-template-columns: 1fr;
  }
}

.bp-meta {
  padding: 1.35rem;
  border-inline-end: 1px solid var(--line);
  display: flex;
  flex-direction: column;
  gap: 0.75rem;
}

@media (max-width: 780px) {
  .bp-meta {
    border-inline-end: none;
    border-block-end: 1px solid var(--line);
  }
}

.bp-head {
  display: flex;
  align-items: center;
  gap: 0.6rem;
}

.bp-head code {
  font-size: 1rem;
  font-weight: 600;
}

.bp-desc {
  margin: 0;
  font-size: 0.86rem;
  line-height: 1.55;
  color: var(--fg-2);
}

.bp-env {
  display: flex;
  flex-wrap: wrap;
  gap: 0.5rem;
  align-items: baseline;
  margin-block-start: auto;
  padding-block-start: 0.75rem;
  border-block-start: 1px solid var(--line);
  font-size: 0.76rem;
}

.bp-env-label {
  font-family: var(--vp-font-family-mono);
  color: var(--fg-3);
}

.backend-ext {
  text-decoration: none;
  opacity: 0.72;
}

.backend-ext:hover {
  opacity: 1;
}

.bc-arrow {
  font-family: var(--vp-font-family-mono);
  font-size: 0.74rem;
  color: var(--fg-3);
}

.bp-code {
  background: #0b0b0f;
  display: flex;
  flex-direction: column;
  min-inline-size: 0;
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

/* ── Search & Fetch Tabs ──────────────────────────────────────────────── */
.sf-tabs {
  display: flex;
  border-block-end: 1px solid var(--line);
  gap: 0.25rem;
}

.sf-tab {
  position: relative;
  border: none;
  background: transparent;
  color: var(--fg-3);
  font-family: var(--vp-font-family-mono);
  font-size: 0.78rem;
  padding: 0.65rem 0.85rem;
  cursor: pointer;
}

.sf-tab:hover {
  color: var(--fg-2);
}

.sf-tab[aria-selected="true"] {
  color: var(--fg);
}

.sf-tab[aria-selected="true"]::after {
  content: "";
  position: absolute;
  inset: auto 0 0;
  border-block-end: 2px solid var(--accent);
}

.sf-panel {
  border: 1px solid var(--line);
  border-block-start: none;
  background: var(--surface);
}

.waterfall {
  margin: 0;
}

.waterfall > div {
  display: grid;
  grid-template-columns: 11rem minmax(0, 1fr);
  gap: 1rem;
  padding: 0.9rem 1.15rem;
  border-block-end: 1px solid var(--line);
  align-items: baseline;
}

.waterfall > div:last-child {
  border-block-end: none;
}

@media (max-width: 600px) {
  .waterfall > div {
    grid-template-columns: 1fr;
    gap: 0.35rem;
  }
}

.waterfall dt {
  display: flex;
  gap: 0.6rem;
  font-size: 0.88rem;
  font-weight: 600;
  color: var(--fg);
}

.wf-idx {
  font-family: var(--vp-font-family-mono);
  font-size: 0.74rem;
  font-weight: 400;
  color: var(--fg-3);
}

.waterfall dd {
  margin: 0;
  display: flex;
  flex-wrap: wrap;
  gap: 0.35rem 1rem;
  font-size: 0.84rem;
}

.wf-note {
  color: var(--fg-2);
}

.sf-fetch {
  display: grid;
  grid-template-columns: minmax(0, 1fr) minmax(0, 1fr);
}

@media (max-width: 780px) {
  .sf-fetch {
    grid-template-columns: 1fr;
  }
}

.fetch-points {
  padding: 1.25rem;
  border-inline-end: 1px solid var(--line);
  display: flex;
  flex-direction: column;
  gap: 1rem;
}

@media (max-width: 780px) {
  .fetch-points {
    border-inline-end: none;
    border-block-end: 1px solid var(--line);
  }
}

.fetch-points strong {
  display: block;
  font-size: 0.88rem;
  color: var(--fg);
  margin-block-end: 0.2rem;
}

.fetch-points p {
  margin: 0;
  font-size: 0.83rem;
  line-height: 1.5;
  color: var(--fg-2);
}

.fetch-yaml {
  background: #0b0b0f;
  padding: 1.25rem;
}

/* ── Pairing Grid ─────────────────────────────────────────────────────── */
.pair-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  border-inline-start: 1px solid var(--line);
  border-block-start: 1px solid var(--line);
}

@media (max-width: 600px) {
  .pair-grid {
    grid-template-columns: 1fr;
  }
}

.pair-cell {
  padding: 1.1rem 1.15rem;
  border-inline-end: 1px solid var(--line);
  border-block-end: 1px solid var(--line);
}

.pair-goal {
  font-size: 0.88rem;
  font-weight: 600;
  color: var(--fg);
  margin-block-end: 0.25rem;
}

.pair-val {
  font-family: var(--vp-font-family-mono);
  font-size: 0.78rem;
  color: var(--fg-2);
}

.band-links {
  display: flex;
  flex-wrap: wrap;
  gap: 1.25rem;
  margin: 1.5rem 0 0;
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
