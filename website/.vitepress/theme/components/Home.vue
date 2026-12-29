<script setup lang="ts">
import { computed, onMounted, ref } from "vue";
import GlueMascot from "./GlueMascot.vue";

interface MediaItem {
  id: string;
  group: "Terminal UI" | "Web UI";
  label: string;
  src: string;
  staticSrc?: string;
  alt: string;
  caption: string;
  width: number;
  height: number;
}

const mediaItems: MediaItem[] = [
  {
    id: "tui-walkthrough",
    group: "Terminal UI",
    label: "TUI Walkthrough ▶",
    src: "/media/glue-demo.webp",
    staticSrc: "/media/glue-tui-chat.png",
    alt: "Glue terminal UI walkthrough showing @image attachment, live inline diff, floating slash menu, /context, /skills, and /rewind",
    caption: "Image attach, inline diff, /, /context, /skills, /rewind.",
    width: 1280,
    height: 764,
  },
  {
    id: "tui-chat",
    group: "Terminal UI",
    label: "Chat & diff",
    src: "/media/glue-tui-chat.png",
    alt: "Glue terminal UI showing live thinking, read_file, edit_file inline diff, bash test pass, and minimal B2 footer",
    caption: "In-place tool diffs and minimal B2 footer.",
    width: 1440,
    height: 860,
  },
  {
    id: "tui-slash",
    group: "Terminal UI",
    label: "Slash menu",
    src: "/media/glue-tui-slash.png",
    alt: "Glue floating slash command palette overlaid over the active terminal transcript",
    caption: "Zero-shift floating / command palette.",
    width: 1440,
    height: 860,
  },
  {
    id: "tui-skills",
    group: "Terminal UI",
    label: "/skills sheet",
    src: "/media/glue-tui-skills.png",
    alt: "Glue bottom floating obsidian /skills sheet showing discovered project skills and details",
    caption: "Bottom docked /skills browser.",
    width: 1440,
    height: 860,
  },
  {
    id: "web-walkthrough",
    group: "Web UI",
    label: "Web Walkthrough ▶",
    src: "/media/glue-web-demo.webp",
    staticSrc: "/media/glue-web.png",
    alt: "Glue Web UI walkthrough showing grouped sidebar, inline image lightbox, expanded unified diff, Context & Stats panel, and /skills dialog",
    caption: "Sidebar, image lightbox, diff, Context & Stats, /skills.",
    width: 1280,
    height: 800,
  },
  {
    id: "web-workspace",
    group: "Web UI",
    label: "Web Workspace",
    src: "/media/glue-web.png",
    alt: "Glue Web UI workspace showing project-grouped sessions, attached image preview, unified diff, and floating Context & Stats card",
    caption: "Shared sessions, inline images, diffs, and live stats.",
    width: 1520,
    height: 900,
  },
  {
    id: "web-skills",
    group: "Web UI",
    label: "Web /skills",
    src: "/media/glue-web-skills.png",
    alt: "Glue Web UI skills dialog showing project skills, filter input, and activation control",
    caption: "Browse and activate Agent Skills in browser.",
    width: 1520,
    height: 900,
  },
];

const reducedMotion = ref(false);
const lightboxRef = ref<HTMLDialogElement | null>(null);
const activeMediaId = ref<string>("tui-walkthrough");
const installMethod = ref<"curl" | "brew">("curl");
const installCommands: Record<"curl" | "brew", { cmd: string; note: string }> = {
  curl: {
    cmd: "curl -fsSL https://getglue.dev/install.sh | sh",
    note: "macOS & Linux · installs to ~/.local/bin",
  },
  brew: {
    cmd: "brew install helgesverre/tap/glue",
    note: "macOS Homebrew tap",
  },
};
const activeInstall = computed(() => installCommands[installMethod.value]);
const copiedInstall = ref(false);
let copyInstallTimer: ReturnType<typeof setTimeout> | null = null;

const activeMedia = computed(
  () => mediaItems.find((m) => m.id === activeMediaId.value) ?? mediaItems[0],
);

const activeMediaSrc = computed(() =>
  reducedMotion.value && activeMedia.value.staticSrc
    ? activeMedia.value.staticSrc
    : activeMedia.value.src,
);

function openMedia(id: string) {
  activeMediaId.value = id;
  lightboxRef.value?.showModal();
}

async function copyInstall() {
  try {
    await navigator.clipboard.writeText(activeInstall.value.cmd);
    copiedInstall.value = true;
    if (copyInstallTimer) clearTimeout(copyInstallTimer);
    copyInstallTimer = setTimeout(() => {
      copiedInstall.value = false;
      copyInstallTimer = null;
    }, 1500);
  } catch {
    /* clipboard blocked */
  }
}

const features = [
  {
    title: "Any model",
    desc: "Five native adapters across Anthropic, OpenAI, Gemini, Copilot, Ollama, and custom gateways.",
  },
  {
    title: "Terminal & Web UI",
    desc: "Use glue in your shell or glue web on :4583 over the exact same local session store.",
  },
  {
    title: "Inline diffs",
    desc: "Tool calls update in place with syntax-colored diffs and compact execution summaries.",
  },
  {
    title: "Web & browser",
    desc: "Search, HTML/PDF fetch with vision OCR, and Chrome automation over CDP.",
  },
  {
    title: "MCP servers",
    desc: "Connect stdio, Streamable HTTP/SSE, and WebSocket MCP tools with OAuth 2.1.",
  },
  {
    title: "Agent skills",
    desc: "Load agentskills.io SKILL.md workflows with /skills and compact prompt indexes.",
  },
  {
    title: "Lean context",
    desc: "Lazy tool_search lookup, live /context breakdown, and automatic /compact.",
  },
  {
    title: "File checkpoints",
    desc: "Roll back workspace edits per turn with /rewind without touching git history.",
  },
  {
    title: "Multimodal images",
    desc: "Paste or @-attach screenshots; stored in attachments/ and inlined in /share HTML.",
  },
  {
    title: "Permissions",
    desc: "Confirm mode on by default; approve once, trust per tool, or toggle with Shift+Tab.",
  },
];

const providers = [
  { name: "Anthropic", model: "claude-sonnet-5-6" },
  { name: "OpenAI", model: "gpt-6.2-sol" },
  { name: "Google Gemini", model: "gemini-helium" },
  { name: "OpenCode Go", model: "deepseek-v4.1-flash" },
  { name: "Mistral", model: "mistral-large-4" },
  { name: "Groq", model: "gpt-oss-120b" },
  { name: "GitHub Copilot", model: "OAuth device flow" },
  { name: "Ollama", model: "qwen3.8:27b" },
];

const toolsAndRuntimes = [
  { name: "Host shell", sub: "Default runtime", href: "/runtimes" },
  { name: "Docker", sub: "Ephemeral sandbox", href: "/docs/using-glue/docker-sandbox" },
  { name: "Daytona", sub: "Cloud sandbox", href: "/docs/using-glue/daytona" },
  { name: "Sprites", sub: "Fly.io VM", href: "/docs/using-glue/sprites" },
  { name: "Modal", sub: "Auto-capped sandbox", href: "/docs/using-glue/modal" },
  { name: "MCP", sub: "stdio · HTTP · OAuth", href: "/docs/advanced/mcp" },
  { name: "Agent Skills", sub: "SKILL.md workflows", href: "/docs/advanced/skills" },
  { name: "Chrome CDP", sub: "7 browser backends", href: "/docs/advanced/browser-automation" },
];

onMounted(() => {
  if (typeof window === "undefined") return;
  reducedMotion.value =
    window.matchMedia?.("(prefers-reduced-motion: reduce)").matches ?? false;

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
  <main class="oc-home">
    <!-- ─── Hero ──────────────────────────────────────────────────────── -->
    <section class="oc-hero">
      <div class="oc-hero-head">
        <div class="oc-hero-copy">
          <h1 class="oc-h1">A small coding agent that sticks around.</h1>
          <p class="oc-lead">
            Bring any provider or local Ollama. Edits code, runs shell, and
            drives a browser from your terminal, <code>glue web</code>, or
            editor over ACP.
          </p>
        </div>
        <GlueMascot class="oc-hero-mascot" />
      </div>

      <!-- Prominent install strip -->
      <div class="hero-install" aria-label="Install Glue">
        <div class="hi-top">
          <div class="hi-tabs" role="tablist" aria-label="Install method">
            <button
              type="button"
              role="tab"
              class="hi-tab"
              :aria-selected="installMethod === 'curl'"
              :class="{ active: installMethod === 'curl' }"
              @click="installMethod = 'curl'"
            >
              curl
            </button>
            <button
              type="button"
              role="tab"
              class="hi-tab"
              :aria-selected="installMethod === 'brew'"
              :class="{ active: installMethod === 'brew' }"
              @click="installMethod = 'brew'"
            >
              homebrew
            </button>
          </div>
          <span class="hi-note">{{ activeInstall.note }}</span>
          <a href="/docs/getting-started/installation" class="hi-more">
            All installs →
          </a>
        </div>

        <div class="hi-row">
          <button
            type="button"
            class="hi-cmd"
            @click="copyInstall"
            title="Click to copy install command"
          >
            <span class="hi-prompt" aria-hidden="true">$</span>
            <code>{{ activeInstall.cmd }}</code>
          </button>
          <button
            type="button"
            class="sq-btn sq-btn-accent hi-copy"
            @click="copyInstall"
          >
            {{ copiedInstall ? "Copied ✓" : "Copy" }}
          </button>
        </div>
      </div>

      <!-- 4-column surface strip -->
      <div class="surfaces">
        <!-- 1. Terminal -->
        <article class="surface">
          <button
            type="button"
            class="surface-media"
            @click="openMedia('tui-walkthrough')"
            aria-label="Open Terminal UI walkthrough"
          >
            <img
              src="/media/glue-tui-chat.png"
              alt="Glue Obsidian TUI with inline unified diff and minimal B2 footer"
              width="1440"
              height="860"
              fetchpriority="high"
              class="surface-img surface-img-tui"
            />
            <span class="surface-play">▶ walkthrough</span>
          </button>
          <h2 class="surface-title">Terminal</h2>
          <p class="surface-desc">
            Obsidian TUI with inline diffs, floating overlays, and
            <code>/rewind</code>.
          </p>
          <div class="surface-cta">
            <a
              href="/docs/using-glue/interactive-mode"
              class="sq-btn sq-btn-light"
            >
              Terminal docs
            </a>
            <button
              type="button"
              class="sq-btn sq-btn-icon"
              @click="openMedia('tui-walkthrough')"
              aria-label="Watch TUI walkthrough"
              title="Watch walkthrough"
            >
              ▶
            </button>
          </div>
        </article>

        <!-- 2. Web UI -->
        <article class="surface">
          <button
            type="button"
            class="surface-media"
            @click="openMedia('web-walkthrough')"
            aria-label="Open Web UI walkthrough"
          >
            <img
              src="/media/glue-web.png"
              alt="Glue Web UI workspace showing sessions, inline image attachment, diff, and live Context & Stats"
              width="1520"
              height="900"
              fetchpriority="high"
              class="surface-img surface-img-web"
            />
            <span class="surface-play">▶ walkthrough</span>
          </button>
          <h2 class="surface-title">Web UI</h2>
          <p class="surface-desc">
            Local browser workspace on <code>:4583</code> over the same
            sessions.
          </p>
          <div class="surface-cta">
            <a href="/docs/using-glue/web-ui" class="sq-btn sq-btn-light">
              Web UI docs
            </a>
            <button
              type="button"
              class="sq-btn sq-btn-icon"
              @click="openMedia('web-walkthrough')"
              aria-label="Watch Web UI walkthrough"
              title="Watch walkthrough"
            >
              ▶
            </button>
          </div>
        </article>

        <!-- 3. Editor (ACP) -->
        <article class="surface">
          <a href="/docs/advanced/acp-server" class="surface-media surface-code-tile">
            <pre class="tile-code"><code><span class="tk-dim">$</span> glue acp --stdio --persist

<span class="tk-accent">→</span> session/new
<span class="tk-dim">←</span> agent_message_chunk
<span class="tk-dim">←</span> tool_call <span class="tk-fg">edit_file</span>
<span class="tk-ok">✓</span> tool_call_update</code></pre>
          </a>
          <h2 class="surface-title">Editor (ACP)</h2>
          <p class="surface-desc">
            Plug Glue into ACP editors over stdio or WebSocket.
          </p>
          <div class="surface-cta">
            <a href="/docs/advanced/acp-server" class="sq-btn sq-btn-light">
              ACP docs
            </a>
          </div>
        </article>

        <!-- 4. Sandboxes -->
        <article class="surface">
          <a href="/runtimes" class="surface-media surface-code-tile">
            <pre class="tile-code"><code><span class="tk-dim"># ~/.glue/config.yaml</span>
runtime: <span class="tk-accent">docker</span>
<span class="tk-dim"># host · daytona · sprites · modal</span>

web:
  browser:
    backend: <span class="tk-fg">local</span></code></pre>
          </a>
          <h2 class="surface-title">Sandboxes</h2>
          <p class="surface-desc">
            Isolate shell and Chrome in Docker, Daytona, Sprites, or Modal.
          </p>
          <div class="surface-cta">
            <a href="/runtimes" class="sq-btn sq-btn-light">
              Runtimes
            </a>
          </div>
        </article>
      </div>

      <p class="oc-trust">
        Plain-text JSONL sessions · 5 native adapters · MIT licensed
      </p>
    </section>

    <!-- ─── Band 1: What is Glue? ─────────────────────────────────────── -->
    <section class="band">
      <div class="band-label">What is Glue?</div>
      <div class="band-body">
        <p class="band-lead">
          Glue is a local-first coding agent with deeper web tooling than usual.
          Use it in the terminal, in your browser with
          <a href="/docs/using-glue/web-ui">glue web</a>, or from an editor over
          <a href="/docs/advanced/acp-server">ACP</a>.
          <a href="/docs/getting-started/installation">Read the docs</a>.
        </p>

        <dl class="feat-list">
          <div v-for="f in features" :key="f.title" class="feat-item">
            <dt>{{ f.title }}</dt>
            <dd>{{ f.desc }}</dd>
          </div>
        </dl>
      </div>
    </section>

    <!-- ─── Band 2: Get started ───────────────────────────────────────── -->
    <section class="band">
      <div class="band-label">Get started</div>
      <div class="band-body">
        <p class="band-lead">
          Install the single binary and bring any API key, GitHub Copilot OAuth,
          or local Ollama. No account required.
        </p>

        <ol class="steps">
          <li class="step step-install">
            <span class="step-num">01</span>
            <div class="step-info">
              <div class="step-title">Install</div>
              <p class="step-desc">macOS, Linux, or Windows.</p>
              <div class="step-snippet">
                <InstallSnippet />
              </div>
            </div>
          </li>

          <li class="step">
            <span class="step-num">02</span>
            <div class="step-info">
              <div class="step-title">Connect a model</div>
              <p class="step-desc">
                Export an API key, run <code>/provider add</code>, or use local
                Ollama.
              </p>
            </div>
            <a href="/models" class="sq-btn sq-btn-dark">Model catalog →</a>
          </li>

          <li class="step">
            <span class="step-num">03</span>
            <div class="step-info">
              <div class="step-title">Run it</div>
              <p class="step-desc">
                Launch <code>glue</code> in any repo, or <code>glue web</code>
                in your browser.
              </p>
            </div>
            <a href="/docs/getting-started/quick-start" class="sq-btn sq-btn-dark"
              >Quick start →</a
            >
          </li>
        </ol>
      </div>
    </section>

    <!-- ─── Band 3: Bring your models ─────────────────────────────────── -->
    <section class="band">
      <div class="band-label">Bring your models</div>
      <div class="band-body">
        <p class="band-lead">
          Curated catalog addressed as <code>provider/model</code>. Add any
          OpenAI-compatible endpoint in <code>~/.glue/models.yaml</code>.
          <a href="/models">Full catalog</a>.
        </p>

        <div class="cell-grid">
          <a
            v-for="p in providers"
            :key="p.name"
            href="/models"
            class="grid-cell"
          >
            <span class="cell-name">{{ p.name }}</span>
            <span class="cell-sub">{{ p.model }}</span>
          </a>
        </div>
      </div>
    </section>

    <!-- ─── Band 4: Bring your tools & runtimes ───────────────────────── -->
    <section class="band">
      <div class="band-label">Tools &amp; runtimes</div>
      <div class="band-body">
        <p class="band-lead">
          Connect <a href="/docs/advanced/mcp">MCP servers</a>, teach workflows
          with <a href="/docs/advanced/skills">skills</a>, drive Chrome over
          <a href="/web">CDP</a>, or move execution into a
          <a href="/runtimes">sandbox</a>.
        </p>

        <div class="cell-grid">
          <a
            v-for="t in toolsAndRuntimes"
            :key="t.name"
            :href="t.href"
            class="grid-cell"
          >
            <span class="cell-name">{{ t.name }}</span>
            <span class="cell-sub">{{ t.sub }}</span>
          </a>
        </div>
      </div>
    </section>

    <!-- ─── Band 5: Local-first & open source ─────────────────────────── -->
    <section class="band">
      <div class="band-label">Local-first</div>
      <div class="band-body">
        <p class="band-lead">
          Every run writes plain-text JSONL under
          <code>~/.glue/sessions/</code>. Inspect with <code>tail -f</code>,
          export via <code>/share</code>, or browse in <code>glue web</code>. No
          SaaS dashboard, no telemetry upload.
          <a href="/sessions">Session format</a>.
        </p>

        <div class="stats">
          <div class="stat">
            <div class="stat-val">5</div>
            <div class="stat-label">Native adapters</div>
          </div>
          <div class="stat">
            <div class="stat-val">5</div>
            <div class="stat-label">Execution runtimes</div>
          </div>
          <div class="stat">
            <div class="stat-val">0</div>
            <div class="stat-label">Cloud accounts</div>
          </div>
          <div class="stat">
            <div class="stat-val">MIT</div>
            <div class="stat-label">Open source</div>
          </div>
        </div>

        <div class="band-actions">
          <a
            href="https://github.com/helgesverre/glue"
            class="sq-btn sq-btn-light"
            target="_blank"
            rel="noreferrer"
          >
            GitHub ↗
          </a>
          <a href="/features" class="sq-btn sq-btn-dark">Features</a>
          <a href="/changelog" class="sq-btn sq-btn-dark">Changelog</a>
        </div>
      </div>
    </section>

    <!-- ─── Native Full-Resolution Media Lightbox ─────────────────────── -->
    <dialog
      ref="lightboxRef"
      class="lightbox"
      closedby="any"
      aria-labelledby="lightbox-title"
    >
      <div class="lb-head">
        <h1 id="lightbox-title" class="lb-title">
          {{ activeMedia.group }} · {{ activeMedia.label }}
        </h1>
        <form method="dialog">
          <button type="submit" class="lb-close" autofocus>Close</button>
        </form>
      </div>

      <div class="lb-strip" role="group" aria-label="Switch preview">
        <button
          v-for="item in mediaItems"
          :key="item.id"
          type="button"
          class="lb-pill"
          :class="{ active: activeMedia.id === item.id }"
          @click="activeMediaId = item.id"
        >
          {{ item.label }}
        </button>
      </div>

      <div class="lb-body">
        <img
          :key="activeMediaSrc"
          :src="activeMediaSrc"
          :alt="activeMedia.alt"
          :width="activeMedia.width"
          :height="activeMedia.height"
          class="lb-img"
        />
      </div>

      <p class="lb-caption">{{ activeMedia.caption }}</p>
    </dialog>
  </main>
</template>

<style scoped>
.oc-home {
  --fg: #f4f4f6;
  --fg-2: #9a9aa8;
  --fg-3: #686876;
  --line: #1c1c23;
  --line-strong: #2b2b35;
  --tile: #101014;
  --accent: var(--glue-accent);

  color: var(--fg);
  font-family: var(--vp-font-family-base);
}

.oc-home code {
  font-family: var(--vp-font-family-mono);
  font-size: 0.88em;
  color: var(--fg);
  background: transparent;
  padding: 0;
}

/* ── Hero ─────────────────────────────────────────────────────────────── */
.oc-hero {
  padding-block: 0.25rem 3.5rem;
}

.oc-hero-head {
  display: grid;
  grid-template-columns: minmax(0, 1fr) auto;
  align-items: end;
  gap: 1.5rem 2.25rem;
  margin-block-end: 1.75rem;
}

.oc-hero-copy {
  min-inline-size: 0;
}

.oc-h1 {
  font-family: var(--vp-font-family-mono);
  font-size: clamp(2rem, 4.1vw, 3.35rem);
  font-weight: 400;
  line-height: 1.06;
  letter-spacing: -0.03em;
  margin: 0 0 1.15rem;
  color: var(--fg);
}

.oc-lead {
  font-size: clamp(0.98rem, 1.15vw, 1.08rem);
  line-height: 1.6;
  color: var(--fg-2);
  max-inline-size: 58ch;
  margin: 0;
}

@media (max-width: 760px) {
  .oc-hero-head {
    grid-template-columns: 1fr;
    align-items: start;
    gap: 1.25rem;
    margin-block-end: 2rem;
  }

  .oc-hero-mascot {
    justify-self: center;
  }
}

/* ── Prominent Hero Install Strip ─────────────────────────────────────── */
.hero-install {
  border: 1px solid var(--line-strong);
  background: #0c0c10;
  margin-block-end: 2.25rem;
}

.hi-top {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 0.5rem 1rem;
  padding: 0 0.9rem 0 0;
  border-block-end: 1px solid var(--line);
  background: #0f0f13;
}

.hi-tabs {
  display: inline-flex;
}

.hi-tab {
  border: 0;
  border-inline-end: 1px solid var(--line);
  background: transparent;
  padding: 0.45rem 0.9rem;
  font-family: var(--vp-font-family-mono);
  font-size: 0.74rem;
  color: var(--fg-3);
  cursor: pointer;
  transition:
    color 110ms ease,
    background-color 110ms ease;
}

.hi-tab:hover {
  color: var(--fg-2);
}

.hi-tab.active {
  background: #14141a;
  color: var(--accent);
  font-weight: 500;
}

.hi-note {
  font-family: var(--vp-font-family-mono);
  font-size: 0.7rem;
  color: var(--fg-3);
  margin-inline-end: auto;
}

.hi-more {
  font-family: var(--vp-font-family-mono);
  font-size: 0.72rem;
  color: var(--fg-2);
  text-decoration: none;
  padding-block: 0.35rem;
}

.hi-more:hover {
  color: var(--accent);
}

.hi-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 0.85rem;
  padding: 0.85rem 0.9rem 0.85rem 1.05rem;
  min-inline-size: 0;
}

.hi-cmd {
  display: flex;
  align-items: center;
  gap: 0.65rem;
  flex: 1 1 auto;
  min-inline-size: 0;
  overflow-x: auto;
  border: 0;
  background: transparent;
  padding: 0;
  text-align: left;
  cursor: pointer;
  font-family: var(--vp-font-family-mono);
  font-size: clamp(0.84rem, 1.15vw, 0.96rem);
  line-height: 1.4;
  color: var(--fg);
}

.hi-cmd code {
  white-space: nowrap;
  font-size: inherit;
  color: var(--fg);
}

.hi-prompt {
  color: var(--accent);
  font-weight: 600;
  flex-shrink: 0;
}

.hi-copy {
  flex-shrink: 0;
  padding: 0.48rem 0.95rem;
}

@media (max-width: 600px) {
  .hi-note {
    display: none;
  }

  .hi-more {
    margin-inline-start: auto;
  }
}

/* ── 4-column Surface Strip ───────────────────────────────────────────── */
.surfaces {
  display: grid;
  grid-template-columns: repeat(4, minmax(0, 1fr));
  gap: 1.25rem;
}

@media (max-width: 1080px) {
  .surfaces {
    grid-template-columns: repeat(2, minmax(0, 1fr));
    gap: 1.5rem 1.25rem;
  }
}

@media (max-width: 560px) {
  .surfaces {
    grid-template-columns: 1fr;
  }
}

.surface {
  display: flex;
  flex-direction: column;
  min-inline-size: 0;
}

.surface-media {
  position: relative;
  display: block;
  inline-size: 100%;
  aspect-ratio: 4 / 4.4;
  padding: 0;
  border: 1px solid var(--line);
  background: var(--tile);
  overflow: hidden;
  cursor: pointer;
  text-decoration: none;
  margin-block-end: 1rem;
  transition: border-color 140ms ease;
}

.surface-media:hover {
  border-color: var(--line-strong);
}

.surface-img {
  display: block;
  inline-size: 100%;
  block-size: 100%;
  object-fit: cover;
  transition: transform 240ms ease;
}

.surface-img-tui {
  object-position: left top;
}

.surface-img-web {
  object-position: center top;
}

.surface-media:hover .surface-img {
  transform: scale(1.02);
}

.surface-play {
  position: absolute;
  inset-inline-end: 0.65rem;
  inset-block-end: 0.65rem;
  font-family: var(--vp-font-family-mono);
  font-size: 0.7rem;
  color: var(--fg);
  background: rgba(9, 9, 11, 0.86);
  border: 1px solid var(--line-strong);
  padding: 0.22rem 0.5rem;
}

.surface-code-tile {
  display: flex;
  align-items: center;
  padding: 1.25rem;
  text-align: left;
  background: #0d0d11;
}

.tile-code {
  margin: 0;
  font-family: var(--vp-font-family-mono);
  font-size: 0.74rem;
  line-height: 1.75;
  color: var(--fg-2);
  white-space: pre;
  overflow: hidden;
}

.tk-dim {
  color: var(--fg-3);
}
.tk-fg {
  color: var(--fg);
}
.tk-accent {
  color: var(--accent);
}
.tk-ok {
  color: var(--glue-success);
}

.surface-title {
  margin: 0 0 0.4rem;
  font-family: var(--vp-font-family-base);
  font-size: 0.96rem;
  font-weight: 600;
  color: var(--fg);
}

.surface-desc {
  margin: 0 0 1.1rem;
  font-size: 0.86rem;
  line-height: 1.5;
  color: var(--fg-2);
  flex: 1;
}

.surface-cta {
  display: flex;
  gap: 2px;
}

/* ── Sharp OpenCode-style Square Buttons ──────────────────────────────── */
.sq-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 0.4rem;
  padding: 0.52rem 0.9rem;
  border-radius: 0;
  font-family: var(--vp-font-family-mono);
  font-size: 0.76rem;
  font-weight: 500;
  line-height: 1.2;
  text-decoration: none;
  cursor: pointer;
  border: 1px solid transparent;
  transition:
    background-color 120ms ease,
    border-color 120ms ease,
    color 120ms ease;
}

.sq-btn-light {
  background: #ececf0;
  color: #09090b;
  border-color: #ececf0;
}

.sq-btn-light:hover {
  background: #ffffff;
  border-color: #ffffff;
}

.sq-btn-accent {
  background: var(--accent);
  color: #09090b;
  border-color: var(--accent);
  font-weight: 600;
}

.sq-btn-accent:hover {
  background: #fde047;
  border-color: #fde047;
}

.sq-btn-dark {
  background: transparent;
  color: var(--fg-2);
  border-color: var(--line-strong);
}

.sq-btn-dark:hover {
  color: var(--fg);
  border-color: #464656;
  background: var(--tile);
}

.sq-btn-icon {
  background: #1a1a21;
  color: var(--fg-2);
  border-color: #24242e;
  padding-inline: 0.65rem;
}

.sq-btn-icon:hover {
  color: var(--accent);
  border-color: var(--line-strong);
}

.oc-trust {
  margin: 3.5rem 0 0;
  font-family: var(--vp-font-family-mono);
  font-size: 0.76rem;
  color: var(--fg-3);
}

/* ── Editorial 2-Column Bands ─────────────────────────────────────────── */
.band {
  display: grid;
  grid-template-columns: 220px minmax(0, 1fr);
  gap: 2.5rem;
  padding-block: 4rem;
  border-block-start: 1px solid var(--line);
}

@media (max-width: 820px) {
  .band {
    grid-template-columns: 1fr;
    gap: 1.25rem;
    padding-block: 3rem;
  }
}

.band-label {
  font-family: var(--vp-font-family-mono);
  font-size: 0.84rem;
  color: var(--fg);
  padding-block-start: 0.12rem;
}

.band-body {
  min-inline-size: 0;
}

.band-lead {
  margin: 0 0 2.25rem;
  font-size: 0.98rem;
  line-height: 1.6;
  color: var(--fg-2);
  max-inline-size: 62ch;
}

.band-lead a {
  color: var(--fg);
  text-decoration: underline;
  text-underline-offset: 0.24em;
  text-decoration-color: var(--line-strong);
  transition: text-decoration-color 120ms ease;
}

.band-lead a:hover {
  text-decoration-color: var(--accent);
}

/* ── Borderless 2-Column Feature List ─────────────────────────────────── */
.feat-list {
  margin: 0;
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 1.75rem 2.5rem;
}

@media (max-width: 620px) {
  .feat-list {
    grid-template-columns: 1fr;
    gap: 1.35rem;
  }
}

.feat-item dt {
  font-size: 0.92rem;
  font-weight: 600;
  color: var(--fg);
  margin-block-end: 0.3rem;
}

.feat-item dd {
  margin: 0;
  font-size: 0.86rem;
  line-height: 1.55;
  color: var(--fg-2);
}

/* ── Numbered Steps (01 / 02 / 03) ────────────────────────────────────── */
.steps {
  list-style: none;
  margin: 0;
  padding: 0;
  display: flex;
  flex-direction: column;
}

.step {
  display: grid;
  grid-template-columns: 2.5rem minmax(0, 1fr) auto;
  gap: 1rem;
  align-items: center;
  padding-block: 1.25rem;
  border-block-start: 1px solid var(--line);
}

.step-install {
  grid-template-columns: 2.5rem minmax(0, 1fr);
  align-items: start;
}

@media (max-width: 640px) {
  .step {
    grid-template-columns: 2.2rem minmax(0, 1fr);
    align-items: start;
  }
  .step > .sq-btn {
    grid-column: 2;
    justify-self: start;
    margin-block-start: 0.5rem;
  }
}

.step-num {
  font-family: var(--vp-font-family-mono);
  font-size: 0.78rem;
  color: var(--fg-3);
  padding-block-start: 0.15rem;
}

.step-title {
  font-size: 0.92rem;
  font-weight: 600;
  color: var(--fg);
  margin-block-end: 0.25rem;
}

.step-desc {
  margin: 0;
  font-size: 0.86rem;
  line-height: 1.5;
  color: var(--fg-2);
}

.step-snippet {
  margin-block-start: 0.75rem;
  max-inline-size: 480px;
}

.step-snippet :deep(.is-wrap) {
  margin: 0;
  border-radius: 0;
}

/* ── Hairline Architectural Grid (Providers / Tools) ──────────────────── */
.cell-grid {
  display: grid;
  grid-template-columns: repeat(4, minmax(0, 1fr));
  border-inline-start: 1px solid var(--line);
  border-block-start: 1px solid var(--line);
}

@media (max-width: 720px) {
  .cell-grid {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
}

.grid-cell {
  display: flex;
  flex-direction: column;
  justify-content: center;
  gap: 0.25rem;
  padding: 1.35rem 1rem;
  border-inline-end: 1px solid var(--line);
  border-block-end: 1px solid var(--line);
  text-decoration: none;
  transition: background-color 120ms ease;
}

.grid-cell:hover {
  background: var(--tile);
}

.cell-name {
  font-size: 0.88rem;
  font-weight: 500;
  color: var(--fg);
}

.cell-sub {
  font-family: var(--vp-font-family-mono);
  font-size: 0.72rem;
  color: var(--fg-3);
}

/* ── Monospace Metrics ────────────────────────────────────────────────── */
.stats {
  display: grid;
  grid-template-columns: repeat(4, minmax(0, 1fr));
  gap: 1.5rem;
  margin-block-end: 2rem;
}

@media (max-width: 640px) {
  .stats {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
}

.stat-val {
  font-family: var(--vp-font-family-mono);
  font-size: clamp(1.85rem, 3.2vw, 2.5rem);
  font-weight: 400;
  line-height: 1.05;
  color: var(--fg);
  margin-block-end: 0.3rem;
}

.stat-label {
  font-size: 0.8rem;
  color: var(--fg-3);
}

.band-actions {
  display: flex;
  flex-wrap: wrap;
  gap: 0.5rem;
}

/* ── Native Media Lightbox ────────────────────────────────────────────── */
.lightbox {
  max-inline-size: min(94vw, 1360px);
  max-block-size: 92dvb;
  padding: 0;
  border: 1px solid var(--line-strong);
  border-radius: 0;
  background: #09090b;
  color: var(--fg);
  margin: auto;
}

.lightbox[open] {
  display: grid;
  grid-template-rows: auto auto minmax(0, 1fr) auto;
}

.lightbox::backdrop {
  background: rgba(5, 5, 7, 0.86);
  backdrop-filter: blur(4px);
}

.lb-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 1rem;
  padding: 0.75rem 1rem;
  border-block-end: 1px solid var(--line);
}

.lb-title {
  margin: 0;
  font-family: var(--vp-font-family-mono);
  font-size: 0.8rem;
  font-weight: 400;
  color: var(--fg-2);
}

.lb-close {
  border: 1px solid var(--line-strong);
  background: transparent;
  color: var(--fg-2);
  font-family: var(--vp-font-family-mono);
  font-size: 0.74rem;
  padding: 0.3rem 0.7rem;
  cursor: pointer;
}

.lb-close:hover {
  color: var(--fg);
  border-color: #464656;
}

.lb-strip {
  display: flex;
  flex-wrap: wrap;
  gap: 0.35rem;
  padding: 0.6rem 1rem;
  border-block-end: 1px solid var(--line);
  background: #0d0d11;
}

.lb-pill {
  border: 1px solid var(--line);
  background: transparent;
  color: var(--fg-3);
  font-family: var(--vp-font-family-mono);
  font-size: 0.72rem;
  padding: 0.28rem 0.6rem;
  cursor: pointer;
}

.lb-pill:hover {
  color: var(--fg-2);
  border-color: var(--line-strong);
}

.lb-pill.active {
  color: #09090b;
  background: #ececf0;
  border-color: #ececf0;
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
  max-block-size: 72dvb;
  inline-size: auto;
  block-size: auto;
}

.lb-caption {
  margin: 0;
  padding: 0.65rem 1rem;
  border-block-start: 1px solid var(--line);
  font-family: var(--vp-font-family-mono);
  font-size: 0.74rem;
  color: var(--fg-3);
}
</style>
