<script setup lang="ts">
import { computed, onMounted, ref } from "vue";

type SurfaceId = "tui" | "web";

interface ShowcaseView {
  id: string;
  label: string;
  src: string;
  staticSrc?: string;
  alt: string;
  caption: string;
  width: number;
  height: number;
}

const surfaces: Record<
  SurfaceId,
  {
    label: string;
    cmd: string;
    views: ShowcaseView[];
  }
> = {
  tui: {
    label: "Terminal UI",
    cmd: "glue",
    views: [
      {
        id: "tui-chat",
        label: "Chat & diff",
        src: "/media/glue-tui-chat.png",
        alt: "Glue terminal UI showing live thinking, read_file, edit_file inline diff, bash test pass, and minimal B2 footer",
        caption:
          "Live in-place tool calls with syntax-colored diffs and a minimal B2 status footer.",
        width: 1440,
        height: 860,
      },
      {
        id: "tui-walkthrough",
        label: "Walkthrough ▶",
        src: "/media/glue-demo.webp",
        staticSrc: "/media/glue-tui-chat.png",
        alt: "Glue terminal UI walkthrough showing @image attachment, live in-place tool diffs, floating slash menu, /context, /skills, and /rewind",
        caption:
          "Animated walkthrough: @image prompt strip, inline diff, floating /, /context, /skills, and /rewind.",
        width: 1280,
        height: 764,
      },
      {
        id: "tui-slash",
        label: "Slash overlay",
        src: "/media/glue-tui-slash.png",
        alt: "Glue floating slash command palette overlaid over the active terminal transcript",
        caption:
          "Zero-layout-shift floating / command palette, @file mentions, and ! shell completions.",
        width: 1440,
        height: 860,
      },
      {
        id: "tui-skills",
        label: "/skills sheet",
        src: "/media/glue-tui-skills.png",
        alt: "Glue bottom floating obsidian /skills sheet showing discovered project skills and details",
        caption:
          "Bottom floating /skills sheet with live filtering, source paths, and diagnostics.",
        width: 1440,
        height: 860,
      },
    ],
  },
  web: {
    label: "Web UI",
    cmd: "glue web",
    views: [
      {
        id: "web-workspace",
        label: "Workspace",
        src: "/media/glue-web.png",
        alt: "Glue Web UI workspace showing project-grouped sessions, attached image preview, unified diff, and floating Context & Stats card",
        caption:
          "Resizable project/day sidebar, inline image previews, expandable diffs, and live Context & Stats.",
        width: 1520,
        height: 900,
      },
      {
        id: "web-walkthrough",
        label: "Walkthrough ▶",
        src: "/media/glue-web-demo.webp",
        staticSrc: "/media/glue-web.png",
        alt: "Glue Web UI walkthrough showing grouped sidebar, inline image lightbox, expanded unified diff, Context & Stats panel, and /skills dialog",
        caption:
          "Animated walkthrough: sidebar grouping, image lightbox, diff inspection, /skills, and slash palette.",
        width: 1280,
        height: 800,
      },
      {
        id: "web-skills",
        label: "Skills modal",
        src: "/media/glue-web-skills.png",
        alt: "Glue Web UI skills dialog showing project skills, filter input, and activation control",
        caption:
          "Browse, filter, and activate Agent Skills or inspect provider credentials from the browser.",
        width: 1520,
        height: 900,
      },
    ],
  },
};

const activeSurface = ref<SurfaceId>("tui");
const activeViewBySurface = ref<Record<SurfaceId, string>>({
  tui: "tui-chat",
  web: "web-workspace",
});
const reducedMotion = ref(false);
const lightboxRef = ref<HTMLDialogElement | null>(null);

const currentSurface = computed(() => surfaces[activeSurface.value]);
const currentView = computed(() => {
  const id = activeViewBySurface.value[activeSurface.value];
  return (
    currentSurface.value.views.find((v) => v.id === id) ??
    currentSurface.value.views[0]
  );
});
const currentSrc = computed(() =>
  reducedMotion.value && currentView.value.staticSrc
    ? currentView.value.staticSrc
    : currentView.value.src,
);

function selectSurface(id: SurfaceId) {
  activeSurface.value = id;
}

function selectView(viewId: string) {
  activeViewBySurface.value = {
    ...activeViewBySurface.value,
    [activeSurface.value]: viewId,
  };
}

function onSurfaceKeydown(e: KeyboardEvent) {
  if (e.key === "ArrowRight" || e.key === "ArrowLeft" || e.key === "Home" || e.key === "End") {
    e.preventDefault();
    const next: SurfaceId =
      e.key === "Home"
        ? "tui"
        : e.key === "End"
          ? "web"
          : activeSurface.value === "tui"
            ? "web"
            : "tui";
    selectSurface(next);
    const btn = document.getElementById(`surface-tab-${next}`);
    btn?.focus();
  }
}

function openLightbox() {
  lightboxRef.value?.showModal();
}

// ── Capabilities (3×2 hairline obsidian grid) ────────────────────────────
interface Capability {
  num: string;
  title: string;
  desc: string;
  links: { label: string; href: string }[];
}

const capabilities: Capability[] = [
  {
    num: "01",
    title: "Terminal & local Web UI",
    desc: "Streamed Obsidian TUI with live in-place tool diffs, floating / and @ overlays, and progressive terminal protocols — plus glue web on port 4583 over the same sessions.",
    links: [
      { label: "Interactive mode", href: "/docs/using-glue/interactive-mode" },
      { label: "Web UI", href: "/docs/using-glue/web-ui" },
    ],
  },
  {
    num: "02",
    title: "Lean context & safe edits",
    desc: "Keep prompts tight with lazy tool_search / call_tool, compact skill indexes, /context breakdowns, automatic /compact, and per-turn /rewind file checkpoints.",
    links: [
      { label: "Tools", href: "/docs/using-glue/tools" },
      { label: "Approval", href: "/docs/using-glue/tool-approval" },
    ],
  },
  {
    num: "03",
    title: "Built-in web tooling",
    desc: "web_search (Brave, Tavily, Firecrawl, keyless DuckDuckGo), web_fetch (HTML to markdown, PDF vision OCR, Jina), and web_browser over Chrome DevTools Protocol.",
    links: [
      { label: "Web tools", href: "/web" },
      { label: "Browser CDP", href: "/docs/advanced/browser-automation" },
    ],
  },
  {
    num: "04",
    title: "Multimodal & plain-text sessions",
    desc: "Paste or @-attach images (stored once in attachments/), fork from /history, validate archives with glue session, and export self-contained /share HTML.",
    links: [
      { label: "Sessions", href: "/sessions" },
      { label: "File refs", href: "/docs/using-glue/file-references" },
    ],
  },
  {
    num: "05",
    title: "MCP, Skills & ACP",
    desc: "Connect stdio, HTTP/SSE, or WebSocket MCP servers with OAuth, run agentskills.io definitions via /skills, and plug Glue into ACP editors with glue acp.",
    links: [
      { label: "MCP", href: "/docs/advanced/mcp" },
      { label: "Skills", href: "/docs/advanced/skills" },
      { label: "ACP", href: "/docs/advanced/acp-server" },
    ],
  },
  {
    num: "06",
    title: "Five native model adapters",
    desc: "Anthropic, OpenAI, Google Gemini, OpenCode Go, Mistral, Groq, GitHub Copilot OAuth, and local Ollama — addressed as provider/model with explicit --reasoning effort.",
    links: [
      { label: "Model catalog", href: "/models" },
      { label: "Providers", href: "/docs/using-glue/models-and-providers" },
    ],
  },
];

// ── Interactive config switcher (Runtimes & setup) ───────────────────────
type ConfigTabId = "model" | "docker" | "cloud" | "web";

const configTabs: { id: ConfigTabId; label: string; path: string; code: string }[] = [
  {
    id: "model",
    label: "Model & context",
    path: "~/.glue/config.yaml",
    code: `active_model: anthropic/claude-sonnet-5-6
approval_mode: confirm

reasoning:
  effort: medium            # auto | off | low | medium | high | max

context:
  auto_compact: true
  lazy_tools: auto          # defer MCP & heavy schemas to tool_search
  skill_prompt_mode: auto`,
  },
  {
    id: "docker",
    label: "Docker sandbox",
    path: "~/.glue/config.yaml",
    code: `runtime: docker

docker:
  image: ubuntu:24.04
  shell: sh
  fallback_to_host: true    # stay usable if Docker daemon is stopped
  mounts:
    - /path/to/shared:ro`,
  },
  {
    id: "cloud",
    label: "Cloud sandbox",
    path: "~/.glue/config.yaml",
    code: `# Pick daytona, sprites (Fly.io), or modal
runtime: daytona

daytona:
  api_key: env:DAYTONA_API_KEY
  # api_base_url: https://app-eu.daytona.io/api

# Pull remote git commits back to your repo afterward:
#   glue session diff <id> && glue session apply <id>`,
  },
  {
    id: "web",
    label: "Web & browser",
    path: "~/.glue/config.yaml",
    code: `web:
  search:
    provider: brave         # brave | tavily | firecrawl | duckduckgo
  pdf:
    enable_ocr_fallback: true
    ocr_provider: mistral   # mistral | openai
  browser:
    backend: local          # local | docker | browserbase | steel | ...
    headed: false`,
  },
];

const activeConfig = ref<ConfigTabId>("model");
const currentConfig = computed(
  () => configTabs.find((t) => t.id === activeConfig.value) ?? configTabs[0],
);

function onConfigKeydown(e: KeyboardEvent) {
  const idx = configTabs.findIndex((t) => t.id === activeConfig.value);
  if (idx === -1) return;
  let nextIdx: number | null = null;
  if (e.key === "ArrowRight") nextIdx = (idx + 1) % configTabs.length;
  else if (e.key === "ArrowLeft")
    nextIdx = (idx - 1 + configTabs.length) % configTabs.length;
  else if (e.key === "Home") nextIdx = 0;
  else if (e.key === "End") nextIdx = configTabs.length - 1;
  if (nextIdx !== null) {
    e.preventDefault();
    activeConfig.value = configTabs[nextIdx].id;
    document.getElementById(`cfg-tab-${configTabs[nextIdx].id}`)?.focus();
  }
}

// ── Real conversation-event-v1 JSONL excerpt ─────────────────────────────
const sessionSample = [
  `{"type":"user_message","sequence":1,"text":"Fix edge hyphens","images":[{"path":"attachments/a8f2.png"}]}`,
  `{"type":"tool_call","sequence":2,"id":"c1","name":"edit_file","arguments":{"path":"lib/slugify.dart"}}`,
  `{"type":"tool_result","sequence":3,"call_id":"c1","success":true,"summary":"+5 -1"}`,
  `{"type":"assistant_message","sequence":4,"model_ref":"anthropic/claude-sonnet-5-6","text":"5/5 passed."}`,
  `{"type":"title_generated","sequence":5,"title":"Fix edge-hyphen bug in slugify"}`,
];

onMounted(() => {
  if (typeof window === "undefined") return;
  reducedMotion.value =
    window.matchMedia?.("(prefers-reduced-motion: reduce)").matches ?? false;

  // Fallback for browsers without <dialog closedby="any"> (modern-web-guidance).
  const dialog = lightboxRef.value;
  if (dialog && !("closedBy" in HTMLDialogElement.prototype)) {
    const isOutside = (e: PointerEvent) => {
      const r = dialog.getBoundingClientRect();
      return (
        e.clientX < r.left ||
        e.clientX > r.right ||
        e.clientY < r.top ||
        e.clientY > r.bottom
      );
    };
    let pressedOutside = false;
    dialog.addEventListener("pointerdown", (e) => {
      pressedOutside = isOutside(e);
    });
    dialog.addEventListener("pointerup", (e) => {
      if (pressedOutside && isOutside(e)) dialog.close();
    });
  }
});
</script>

<template>
  <main class="home">
    <!-- ─── Hero + Live Showcase ──────────────────────────────────────── -->
    <section class="hero">
      <div class="wrap">
        <div class="hero-copy">
          <div class="eyebrow">
            <span class="eyebrow-dot" aria-hidden="true" />
            <span>terminal · local web ui · acp</span>
          </div>

          <h1 class="headline">A small coding agent for the terminal.</h1>

          <p class="sub">
            Edits files, runs shell, and keeps plain-text resumable sessions —
            in an Obsidian TUI or a local browser workspace (<code>glue web</code>).
            Built-in web tooling (Chrome CDP, PDF OCR fetch, search), MCP
            servers, and Agent Skills. Runs on your host, in Docker, or in cloud
            sandboxes.
          </p>

          <div class="hero-actions">
            <div class="install-box">
              <InstallSnippet />
            </div>
            <div class="btn-row">
              <a class="btn btn-primary" href="/docs/getting-started/quick-start"
                >Quick start →</a
              >
              <a class="btn btn-ghost" href="/features">Features</a>
              <a class="btn btn-ghost" href="/why">Why Glue</a>
            </div>
          </div>
        </div>

        <!-- ── Live Interactive Showcase Stage ── -->
        <div class="stage">
          <div class="stage-bar">
            <div
              class="stage-tabs"
              role="tablist"
              aria-label="Glue interface previews"
              @keydown="onSurfaceKeydown"
            >
              <button
                id="surface-tab-tui"
                type="button"
                role="tab"
                class="stage-tab"
                :aria-selected="activeSurface === 'tui'"
                :tabindex="activeSurface === 'tui' ? 0 : -1"
                @click="selectSurface('tui')"
              >
                Terminal UI
              </button>
              <button
                id="surface-tab-web"
                type="button"
                role="tab"
                class="stage-tab"
                :aria-selected="activeSurface === 'web'"
                :tabindex="activeSurface === 'web' ? 0 : -1"
                @click="selectSurface('web')"
              >
                Web UI
              </button>
            </div>

            <div class="stage-meta">
              <code class="stage-cmd">$ {{ currentSurface.cmd }}</code>
              <button
                type="button"
                class="stage-expand"
                @click="openLightbox"
                aria-label="Inspect full-size preview"
              >
                Expand ⤢
              </button>
            </div>
          </div>

          <div
            class="stage-panel"
            role="tabpanel"
            :aria-labelledby="`surface-tab-${activeSurface}`"
          >
            <button
              type="button"
              class="stage-media-btn"
              @click="openLightbox"
              :aria-label="`Open full-size view: ${currentView.label}`"
            >
              <img
                :key="currentSrc"
                :src="currentSrc"
                :alt="currentView.alt"
                :width="currentView.width"
                :height="currentView.height"
                fetchpriority="high"
                decoding="async"
                class="stage-img"
              />
            </button>
          </div>

          <div class="stage-foot">
            <div class="view-pills" role="group" aria-label="Select screenshot">
              <button
                v-for="view in currentSurface.views"
                :key="view.id"
                type="button"
                class="view-pill"
                :class="{ active: currentView.id === view.id }"
                @click="selectView(view.id)"
              >
                {{ view.label }}
              </button>
            </div>
            <p class="stage-caption">{{ currentView.caption }}</p>
          </div>
        </div>
      </div>
    </section>

    <!-- ─── Capabilities (hairline 3×2 grid) ──────────────────────────── -->
    <section class="section">
      <div class="wrap">
        <header class="sec-head">
          <div class="kicker">capabilities</div>
          <h2 class="sec-title">What ships in the binary.</h2>
          <p class="sec-lede">
            One compiled binary with no required cloud account. Everything below
            runs locally against your own provider keys or Ollama.
          </p>
        </header>

        <div class="cap-grid">
          <article v-for="c in capabilities" :key="c.num" class="cap-cell">
            <div class="cap-num">{{ c.num }}</div>
            <h3 class="cap-title">{{ c.title }}</h3>
            <p class="cap-desc">{{ c.desc }}</p>
            <div class="cap-links">
              <a v-for="l in c.links" :key="l.href" :href="l.href"
                >{{ l.label }} →</a
              >
            </div>
          </article>
        </div>
      </div>
    </section>

    <!-- ─── Runtimes & Configuration ──────────────────────────────────── -->
    <section class="section">
      <div class="wrap split">
        <div class="split-copy">
          <div class="kicker">runtimes &amp; config</div>
          <h2 class="sec-title">Host, Docker, or cloud sandboxes.</h2>
          <p class="sec-lede">
            Start on your host shell for speed. Switch to an ephemeral Docker
            container when running untrusted code, or offload to
            <strong>Daytona</strong>, <strong>Sprites</strong>, or
            <strong>Modal</strong> with a one-line config change. Browser
            backends (local Chrome, Docker, or hosted CDP) compose on top.
          </p>

          <dl class="ladder-list">
            <div>
              <dt><code>host</code></dt>
              <dd>Direct shell and local tools. Default.</dd>
            </div>
            <div>
              <dt><code>docker</code></dt>
              <dd>Ephemeral container, workspace mounted at <code>/workspace</code>.</dd>
            </div>
            <div>
              <dt><code>daytona · sprites · modal</code></dt>
              <dd>Remote sandboxes with patch capture via <code>glue session apply</code>.</dd>
            </div>
          </dl>

          <div class="inline-links">
            <a href="/runtimes">Runtime matrix →</a>
            <a href="/web">Web &amp; browser backends →</a>
            <a href="/docs/getting-started/configuration">All config keys →</a>
          </div>
        </div>

        <div class="code-card">
          <div class="code-head">
            <div
              class="code-tabs"
              role="tablist"
              aria-label="Configuration examples"
              @keydown="onConfigKeydown"
            >
              <button
                v-for="tab in configTabs"
                :id="`cfg-tab-${tab.id}`"
                :key="tab.id"
                type="button"
                role="tab"
                class="code-tab"
                :aria-selected="activeConfig === tab.id"
                :tabindex="activeConfig === tab.id ? 0 : -1"
                @click="activeConfig = tab.id"
              >
                {{ tab.label }}
              </button>
            </div>
          </div>
          <div
            class="code-panel"
            role="tabpanel"
            :aria-labelledby="`cfg-tab-${currentConfig.id}`"
          >
            <div class="code-path">{{ currentConfig.path }}</div>
            <pre class="code-pre"><code>{{ currentConfig.code }}</code></pre>
          </div>
        </div>
      </div>
    </section>

    <!-- ─── Plain-Text Sessions ───────────────────────────────────────── -->
    <section class="section">
      <div class="wrap split">
        <div class="split-copy">
          <div class="kicker">local-first sessions</div>
          <h2 class="sec-title">Plain-text history you own.</h2>
          <p class="sec-lede">
            Every run writes append-only JSONL to
            <code>~/.glue/sessions/&lt;id&gt;/</code> alongside content-addressed
            image attachments and spilled tool outputs. No SaaS account, no
            telemetry upload — <code>tail -f</code>, <code>jq</code>,
            <code>glue web</code>, and <code>/share</code> all read the same
            files.
          </p>

          <ul class="cli-list">
            <li><code>glue --continue</code> <span>resume the latest session</span></li>
            <li><code>glue web</code> <span>browse, search, and continue in browser</span></li>
            <li><code>glue session diff &lt;id&gt;</code> <span>inspect cloud sandbox patches</span></li>
            <li><code>glue acp --persist</code> <span>save editor sessions to the same store</span></li>
          </ul>

          <div class="inline-links">
            <a href="/sessions">Session format →</a>
            <a href="/docs/using-glue/sessions">Sessions guide →</a>
          </div>
        </div>

        <div class="code-card">
          <div class="code-head code-head-static">
            <span class="code-path-label">~/.glue/sessions/1798550634760/conversation.jsonl</span>
          </div>
          <pre
            class="code-pre jsonl-pre"
          ><code v-for="(line, idx) in sessionSample" :key="idx">{{ line }}
</code></pre>
        </div>
      </div>
    </section>

    <!-- ─── Quiet Bottom CTA ──────────────────────────────────────────── -->
    <section class="section section-cta">
      <div class="wrap cta-wrap">
        <h2 class="cta-title">Install it. Try it out.</h2>
        <p class="cta-sub">
          macOS, Linux, and Windows. Bring any API key, GitHub Copilot OAuth, or
          local Ollama.
        </p>
        <div class="cta-install">
          <InstallSnippet />
        </div>
        <div class="btn-row btn-row-center">
          <a class="btn btn-primary" href="/docs/getting-started/quick-start"
            >Quick start →</a
          >
          <a class="btn btn-ghost" href="/docs/getting-started/installation"
            >Build from source</a
          >
          <a class="btn btn-ghost" href="/models">Model catalog</a>
        </div>
      </div>
    </section>

    <!-- ─── Native Full-Resolution Lightbox (<dialog closedby="any">) ── -->
    <dialog
      ref="lightboxRef"
      class="lightbox"
      closedby="any"
      aria-labelledby="lightbox-title"
    >
      <div class="lb-head">
        <h1 id="lightbox-title" class="lb-title">
          {{ currentSurface.label }} · {{ currentView.label }}
        </h1>
        <form method="dialog">
          <button type="submit" class="lb-close" autofocus>Close</button>
        </form>
      </div>
      <div class="lb-body">
        <img
          :src="currentSrc"
          :alt="currentView.alt"
          :width="currentView.width"
          :height="currentView.height"
          class="lb-img"
        />
      </div>
      <p class="lb-caption">{{ currentView.caption }}</p>
    </dialog>
  </main>
</template>

<style scoped>
.home {
  --fg: var(--vp-c-text-1);
  --fg-2: var(--vp-c-text-2);
  --fg-3: var(--vp-c-text-3);
  --border: var(--vp-c-divider);
  --border-strong: var(--glue-border-strong);
  --surface: var(--glue-surface);
  --canvas: var(--glue-canvas);
  --accent: var(--glue-accent);

  color: var(--fg);
  font-family: var(--vp-font-family-base);
}

.home :deep(a) {
  text-decoration: none;
}

.home :deep(code) {
  font-family: var(--vp-font-family-mono);
  font-size: 0.9em;
  background: transparent;
  padding: 0;
  color: var(--fg);
}

.wrap {
  max-inline-size: 1140px;
  margin-inline: auto;
  padding-inline: 1.75rem;
}

@media (max-width: 680px) {
  .wrap {
    padding-inline: 1.15rem;
  }
}

/* ── Hero ─────────────────────────────────────────────────────────────── */
.hero {
  padding-block: calc(var(--vp-nav-height, 64px) + 1.75rem) 3.5rem;
}

@media (max-width: 680px) {
  .hero {
    padding-block: calc(var(--vp-nav-height, 64px) + 1.25rem) 2.5rem;
  }
}

.hero-copy {
  max-inline-size: 920px;
}

.eyebrow {
  display: inline-flex;
  align-items: center;
  gap: 0.55rem;
  font-family: var(--vp-font-family-mono);
  font-size: 0.74rem;
  color: var(--fg-3);
  margin-block-end: 0.85rem;
}

.eyebrow-dot {
  inline-size: 7px;
  block-size: 7px;
  border-radius: 50%;
  background: var(--accent);
}

.headline {
  font-size: clamp(2rem, 3.8vw, 2.95rem);
  line-height: 1.08;
  letter-spacing: -0.03em;
  font-weight: 600;
  margin: 0 0 0.9rem;
  color: var(--fg);
}

.sub {
  font-size: clamp(0.98rem, 1.15vw, 1.06rem);
  line-height: 1.6;
  color: var(--fg-2);
  margin: 0 0 1.35rem;
  max-inline-size: 68ch;
}

.hero-actions {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 0.7rem;
}

.install-box {
  flex: 1 1 300px;
  min-inline-size: 0;
  inline-size: 100%;
  max-inline-size: 470px;
}

.install-box :deep(.is-wrap) {
  margin: 0;
}

.btn-row {
  display: flex;
  flex-wrap: wrap;
  gap: 0.5rem;
  align-items: center;
}

.btn-row-center {
  justify-content: center;
}

.btn {
  display: inline-flex;
  align-items: center;
  gap: 0.3rem;
  padding: 0.66rem 1.05rem;
  border-radius: 5px;
  font-size: 0.9rem;
  font-weight: 600;
  line-height: 1.25;
  transition:
    background-color 120ms ease,
    border-color 120ms ease,
    color 120ms ease;
}

.btn-primary {
  background: var(--accent);
  color: #09090b;
  border: 1px solid var(--accent);
}

.btn-primary:hover {
  background: #fde047;
  border-color: #fde047;
  color: #09090b;
}

.btn-ghost {
  background: transparent;
  color: var(--fg-2);
  border: 1px solid var(--border);
}

.btn-ghost:hover {
  color: var(--fg);
  border-color: var(--border-strong);
  background: var(--surface);
}

/* ── Live Showcase Stage ──────────────────────────────────────────────── */
.stage {
  margin-block-start: 1.85rem;
  border: 1px solid var(--border);
  border-radius: 8px;
  background: var(--surface);
  overflow: hidden;
}

.stage-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 1rem;
  padding-inline: 1rem;
  border-block-end: 1px solid var(--border);
  background: var(--canvas);
}

.stage-tabs {
  display: flex;
  gap: 0.25rem;
}

.stage-tab {
  position: relative;
  border: none;
  background: transparent;
  color: var(--fg-3);
  font-family: var(--vp-font-family-mono);
  font-size: 0.8rem;
  padding: 0.72rem 0.85rem;
  cursor: pointer;
  transition: color 120ms ease;
}

.stage-tab:hover {
  color: var(--fg-2);
}

.stage-tab[aria-selected="true"] {
  color: var(--fg);
}

.stage-tab[aria-selected="true"]::after {
  content: "";
  position: absolute;
  inset: auto 0 0;
  border-block-end: 2px solid var(--accent);
}

.stage-meta {
  display: flex;
  align-items: center;
  gap: 0.85rem;
}

.stage-cmd {
  font-size: 0.76rem;
  color: var(--fg-3);
}

@media (max-width: 560px) {
  .stage-cmd {
    display: none;
  }
}

.stage-expand {
  border: 1px solid var(--border);
  background: transparent;
  color: var(--fg-3);
  font-family: var(--vp-font-family-mono);
  font-size: 0.72rem;
  padding: 0.28rem 0.58rem;
  border-radius: 4px;
  cursor: pointer;
  transition:
    color 120ms ease,
    border-color 120ms ease;
}

.stage-expand:hover {
  color: var(--fg);
  border-color: var(--border-strong);
}

.stage-panel {
  background: #09090b;
}

.stage-media-btn {
  display: block;
  inline-size: 100%;
  padding: 0;
  border: none;
  background: transparent;
  cursor: zoom-in;
}

.stage-img {
  display: block;
  inline-size: 100%;
  block-size: auto;
  aspect-ratio: 16 / 9.6;
  object-fit: contain;
  background: #09090b;
}

.stage-foot {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 0.75rem 1.25rem;
  padding: 0.75rem 1rem;
  border-block-start: 1px solid var(--border);
  background: var(--canvas);
}

.view-pills {
  display: flex;
  flex-wrap: wrap;
  gap: 0.35rem;
}

.view-pill {
  border: 1px solid var(--border);
  background: transparent;
  color: var(--fg-3);
  font-family: var(--vp-font-family-mono);
  font-size: 0.74rem;
  padding: 0.3rem 0.65rem;
  border-radius: 4px;
  cursor: pointer;
  transition:
    color 120ms ease,
    border-color 120ms ease,
    background-color 120ms ease;
}

.view-pill:hover {
  color: var(--fg-2);
  border-color: var(--border-strong);
}

.view-pill.active {
  color: var(--fg);
  background: var(--vp-c-bg-soft);
  border-color: var(--border-strong);
}

.stage-caption {
  margin: 0;
  font-size: 0.82rem;
  color: var(--fg-3);
  line-height: 1.45;
}

/* ── Shared Section Rhythm ────────────────────────────────────────────── */
.section {
  padding-block: 4.5rem;
  border-block-start: 1px solid var(--border);
}

@media (max-width: 680px) {
  .section {
    padding-block: 3.25rem;
  }
}

.sec-head {
  max-inline-size: 640px;
  margin-block-end: 2.25rem;
}

.kicker {
  font-family: var(--vp-font-family-mono);
  font-size: 0.72rem;
  letter-spacing: 0.12em;
  text-transform: uppercase;
  color: var(--fg-3);
  margin-block-end: 0.65rem;
}

.sec-title {
  font-size: clamp(1.55rem, 2.8vw, 2.1rem);
  line-height: 1.15;
  letter-spacing: -0.025em;
  font-weight: 600;
  margin: 0 0 0.75rem;
  color: var(--fg);
}

.sec-lede {
  margin: 0;
  color: var(--fg-2);
  font-size: 0.98rem;
  line-height: 1.6;
}

.sec-lede strong {
  color: var(--fg);
  font-weight: 600;
}

/* ── Capabilities 3×2 Hairline Grid ───────────────────────────────────── */
.cap-grid {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 1px;
  background: var(--border);
  border: 1px solid var(--border);
  border-radius: 6px;
  overflow: hidden;
}

@media (max-width: 960px) {
  .cap-grid {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
}

@media (max-width: 620px) {
  .cap-grid {
    grid-template-columns: 1fr;
  }
}

.cap-cell {
  background: var(--surface);
  padding: 1.4rem 1.45rem;
  display: flex;
  flex-direction: column;
  gap: 0.55rem;
}

.cap-num {
  font-family: var(--vp-font-family-mono);
  font-size: 0.72rem;
  color: var(--fg-3);
}

.cap-title {
  margin: 0;
  font-size: 1.02rem;
  font-weight: 600;
  letter-spacing: -0.01em;
  color: var(--fg);
}

.cap-desc {
  margin: 0;
  font-size: 0.89rem;
  line-height: 1.55;
  color: var(--fg-2);
  flex: 1;
}

.cap-links {
  display: flex;
  flex-wrap: wrap;
  gap: 0.85rem;
  margin-block-start: 0.45rem;
  font-family: var(--vp-font-family-mono);
  font-size: 0.76rem;
}

.cap-links a {
  color: var(--fg-3);
  transition: color 120ms ease;
}

.cap-links a:hover {
  color: var(--accent);
}

/* ── Split Sections (Runtimes & Sessions) ─────────────────────────────── */
.split {
  display: grid;
  grid-template-columns: minmax(0, 1fr) minmax(0, 1.05fr);
  gap: 3rem;
  align-items: start;
}

@media (max-width: 920px) {
  .split {
    grid-template-columns: 1fr;
    gap: 2rem;
  }
}

.ladder-list {
  margin: 1.5rem 0 0;
  border-block-start: 1px solid var(--border);
}

.ladder-list > div {
  display: grid;
  grid-template-columns: 12.5rem 1fr;
  gap: 0.4rem 1rem;
  padding-block: 0.72rem;
  border-block-end: 1px solid var(--border);
  align-items: baseline;
}

@media (max-width: 540px) {
  .ladder-list > div {
    grid-template-columns: 1fr;
  }
}

.ladder-list dt {
  font-size: 0.82rem;
  color: var(--fg);
}

.ladder-list dd {
  margin: 0;
  font-size: 0.88rem;
  color: var(--fg-2);
  line-height: 1.5;
}

.cli-list {
  list-style: none;
  padding: 0;
  margin: 1.5rem 0 0;
  border-block-start: 1px solid var(--border);
}

.cli-list li {
  display: flex;
  flex-wrap: wrap;
  justify-content: space-between;
  gap: 0.35rem 1rem;
  padding-block: 0.65rem;
  border-block-end: 1px solid var(--border);
  font-size: 0.86rem;
}

.cli-list li code {
  color: var(--fg);
}

.cli-list li span {
  color: var(--fg-3);
}

.inline-links {
  display: flex;
  flex-wrap: wrap;
  gap: 1.15rem;
  margin-block-start: 1.35rem;
  font-family: var(--vp-font-family-mono);
  font-size: 0.8rem;
}

.inline-links a {
  color: var(--accent);
}

.inline-links a:hover {
  text-decoration: underline;
  text-underline-offset: 0.25em;
}

/* ── Code Card + Config Switcher ──────────────────────────────────────── */
.code-card {
  border: 1px solid var(--border);
  border-radius: 6px;
  background: var(--surface);
  overflow: hidden;
  min-inline-size: 0;
}

.code-head {
  border-block-end: 1px solid var(--border);
  background: var(--canvas);
  padding-inline: 0.5rem;
  overflow-x: auto;
}

.code-head-static {
  padding: 0.65rem 1rem;
}

.code-path-label {
  font-family: var(--vp-font-family-mono);
  font-size: 0.74rem;
  color: var(--fg-3);
}

.code-tabs {
  display: flex;
  gap: 0.15rem;
  white-space: nowrap;
}

.code-tab {
  position: relative;
  border: none;
  background: transparent;
  color: var(--fg-3);
  font-family: var(--vp-font-family-mono);
  font-size: 0.75rem;
  padding: 0.68rem 0.75rem;
  cursor: pointer;
  flex: none;
  transition: color 120ms ease;
}

.code-tab:hover {
  color: var(--fg-2);
}

.code-tab[aria-selected="true"] {
  color: var(--fg);
}

.code-tab[aria-selected="true"]::after {
  content: "";
  position: absolute;
  inset: auto 0 0;
  border-block-end: 2px solid var(--accent);
}

.code-panel {
  padding: 0.9rem 1.1rem 1.1rem;
}

.code-path {
  font-family: var(--vp-font-family-mono);
  font-size: 0.72rem;
  color: var(--fg-3);
  margin-block-end: 0.65rem;
}

.code-pre {
  margin: 0;
  font-family: var(--vp-font-family-mono);
  font-size: 0.8rem;
  line-height: 1.65;
  color: var(--fg);
  white-space: pre;
  overflow-x: auto;
}

.jsonl-pre {
  padding: 1rem 1.1rem;
  font-size: 0.74rem;
  line-height: 1.85;
  color: var(--fg-2);
}

.jsonl-pre code {
  display: block;
  color: var(--fg-2);
}

/* ── Quiet CTA ────────────────────────────────────────────────────────── */
.section-cta {
  padding-block: 5rem 5.5rem;
}

.cta-wrap {
  text-align: center;
  max-inline-size: 620px;
}

.cta-title {
  font-size: clamp(1.75rem, 3.2vw, 2.35rem);
  line-height: 1.12;
  letter-spacing: -0.025em;
  font-weight: 600;
  margin: 0 0 0.65rem;
}

.cta-sub {
  margin: 0 0 1.5rem;
  color: var(--fg-2);
  font-size: 0.98rem;
}

.cta-install {
  max-inline-size: 500px;
  margin: 0 auto 1.25rem;
}

/* ── Native Lightbox Dialog ───────────────────────────────────────────── */
.lightbox {
  max-inline-size: min(94vw, 1360px);
  max-block-size: 92dvb;
  padding: 0;
  border: 1px solid var(--border-strong);
  border-radius: 8px;
  background: var(--canvas);
  color: var(--fg);
  margin: auto;
}

.lightbox[open] {
  display: grid;
  grid-template-rows: auto minmax(0, 1fr) auto;
}

.lightbox::backdrop {
  background: rgba(5, 5, 7, 0.82);
  backdrop-filter: blur(4px);
}

.lb-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 1rem;
  padding: 0.7rem 1rem;
  border-block-end: 1px solid var(--border);
}

.lb-title {
  margin: 0;
  font-family: var(--vp-font-family-mono);
  font-size: 0.82rem;
  font-weight: 500;
  color: var(--fg-2);
}

.lb-close {
  border: 1px solid var(--border);
  background: transparent;
  color: var(--fg-2);
  font-family: var(--vp-font-family-mono);
  font-size: 0.74rem;
  padding: 0.3rem 0.68rem;
  border-radius: 4px;
  cursor: pointer;
}

.lb-close:hover {
  color: var(--fg);
  border-color: var(--border-strong);
}

.lb-body {
  padding: 0.75rem;
  overflow: auto;
  display: grid;
  place-items: center;
  background: #09090b;
}

.lb-img {
  display: block;
  max-inline-size: 100%;
  max-block-size: 76dvb;
  inline-size: auto;
  block-size: auto;
  border-radius: 4px;
}

.lb-caption {
  margin: 0;
  padding: 0.65rem 1rem;
  border-block-start: 1px solid var(--border);
  font-size: 0.8rem;
  color: var(--fg-3);
}
</style>
