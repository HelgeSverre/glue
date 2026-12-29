<script setup lang="ts">
import { computed, ref } from "vue";

type RuntimeId = "host" | "docker" | "daytona" | "sprites" | "modal";

interface RuntimeSpec {
  id: RuntimeId;
  name: string;
  tier: string;
  status: "shipping" | "experimental";
  statusNote?: string;
  tagline: string;
  whenToUse: string;
  isolation: string;
  persistence: string;
  requirements: string;
  guideHref: string;
  guideLabel: string;
  configTitle: string;
  config: string;
}

const runtimes: RuntimeSpec[] = [
  {
    id: "host",
    name: "Host",
    tier: "01 · local",
    status: "shipping",
    tagline: "Direct shell and local tools.",
    whenToUse:
      "Default for everyday coding — zero container overhead and direct access to your installed toolchains, git config, and local servers.",
    isolation: "None (runs as your user)",
    persistence: "Direct workspace edits",
    requirements: "None ($SHELL)",
    guideHref: "/docs/advanced/runtimes",
    guideLabel: "Runtimes guide",
    configTitle: "~/.glue/config.yaml",
    config: `runtime: host

shell:
  executable: zsh       # bash | zsh | fish | pwsh | sh
  mode: non_interactive # non_interactive | interactive | login`,
  },
  {
    id: "docker",
    name: "Docker",
    tier: "02 · container",
    status: "shipping",
    statusNote: "sandbox polish experimental",
    tagline: "Ephemeral container, workspace mounted.",
    whenToUse:
      "Untrusted dependencies, generated scripts, or messy experiments you don't want touching your host filesystem. Container tears down on exit.",
    isolation: "Local Linux container",
    persistence: "Workspace mounted at /workspace",
    requirements: "Docker daemon (falls back to host if stopped)",
    guideHref: "/docs/using-glue/docker-sandbox",
    guideLabel: "Docker sandbox guide",
    configTitle: "~/.glue/config.yaml",
    config: `runtime: docker

docker:
  image: ubuntu:24.04
  shell: sh
  fallback_to_host: true
  mounts:
    - /abs/path/to/shared:ro`,
  },
  {
    id: "daytona",
    name: "Daytona",
    tier: "03 · cloud",
    status: "shipping",
    tagline: "REST API cloud sandbox, US + EU regions.",
    whenToUse:
      "Fast general-purpose remote sandbox with snapshots and persistent FS. Bootstraps your repo via git clone and exports diffs on shutdown.",
    isolation: "Remote Daytona sandbox",
    persistence: "Git commits captured to runtime.mbox",
    requirements: "DAYTONA_API_KEY",
    guideHref: "/docs/using-glue/daytona",
    guideLabel: "Daytona guide",
    configTitle: "~/.glue/config.yaml",
    config: `runtime: daytona

daytona:
  api_key: env:DAYTONA_API_KEY
  # api_base_url: https://app-eu.daytona.io/api
  # snapshot: my-snapshot-id`,
  },
  {
    id: "sprites",
    name: "Sprites",
    tier: "04 · cloud",
    status: "shipping",
    tagline: "Persistent Fly.io VM that auto-sleeps.",
    whenToUse:
      "Long-lived named sandboxes that outlive individual sessions. Sleeps automatically when idle so you only pay for active wall-clock time.",
    isolation: "Remote Fly.io Sprite VM",
    persistence: "Named VM survives across sessions + runtime.mbox",
    requirements: "sprite CLI on $PATH + sprite login",
    guideHref: "/docs/using-glue/sprites",
    guideLabel: "Sprites guide",
    configTitle: "~/.glue/config.yaml",
    config: `runtime: sprites

sprites:
  # sprite_name: my-sandbox   # reuse across sessions
  # delete_on_close: false    # auto-sleeps when idle`,
  },
  {
    id: "modal",
    name: "Modal",
    tier: "05 · cloud",
    status: "shipping",
    tagline: "Modal sandbox with hard timeout cap.",
    whenToUse:
      "Reuse your existing Modal images and Python environments. Hard sandbox_timeout_seconds auto-terminates even on unclean exit.",
    isolation: "Remote Modal App sandbox",
    persistence: "Git commits captured to runtime.mbox",
    requirements: "modal CLI + Python modal package + modal token set",
    guideHref: "/docs/using-glue/modal",
    guideLabel: "Modal guide",
    configTitle: "~/.glue/config.yaml",
    config: `runtime: modal

modal:
  app_name: glue
  # image: python:3.12-slim
  sandbox_timeout_seconds: 1800`,
  },
];

const selectedId = ref<RuntimeId>("docker");
const copied = ref(false);

const selected = computed(
  () => runtimes.find((r) => r.id === selectedId.value) ?? runtimes[0],
);

async function copyConfig() {
  try {
    await navigator.clipboard.writeText(selected.value.config);
    copied.value = true;
    setTimeout(() => (copied.value = false), 1400);
  } catch {
    /* ignore */
  }
}

function onLadderKeydown(e: KeyboardEvent) {
  const idx = runtimes.findIndex((r) => r.id === selectedId.value);
  let next: number | null = null;
  if (e.key === "ArrowRight") next = (idx + 1) % runtimes.length;
  else if (e.key === "ArrowLeft")
    next = (idx - 1 + runtimes.length) % runtimes.length;
  else if (e.key === "Home") next = 0;
  else if (e.key === "End") next = runtimes.length - 1;
  if (next !== null) {
    e.preventDefault();
    selectedId.value = runtimes[next].id;
    document.getElementById(`rt-tab-${runtimes[next].id}`)?.focus();
  }
}

const matrixCaps = [
  "command_capture",
  "command_streaming",
  "background_jobs",
  "filesystem_read",
  "filesystem_write",
  "mount_host_paths",
  "browser_cdp",
  "artifacts",
  "secrets",
  "snapshots",
  "internet",
  "gpu",
];

const matrixRows = [
  {
    runtime: "host",
    status: "shipping" as const,
    notes: "Runs in your shell on your machine.",
    capabilities: {
      command_capture: "yes" as const,
      command_streaming: "yes" as const,
      background_jobs: "yes" as const,
      filesystem_read: "yes" as const,
      filesystem_write: "yes" as const,
      mount_host_paths: "yes" as const,
      browser_cdp: "partial" as const,
      artifacts: "yes" as const,
      secrets: "no" as const,
      snapshots: "no" as const,
      internet: "yes" as const,
      gpu: "yes" as const,
    },
  },
  {
    runtime: "docker",
    status: "shipping" as const,
    notes: "Ephemeral container; workspace mounted in.",
    capabilities: {
      command_capture: "yes" as const,
      command_streaming: "yes" as const,
      background_jobs: "partial" as const,
      filesystem_read: "yes" as const,
      filesystem_write: "yes" as const,
      mount_host_paths: "yes" as const,
      browser_cdp: "partial" as const,
      artifacts: "yes" as const,
      secrets: "no" as const,
      snapshots: "no" as const,
      internet: "yes" as const,
      gpu: "partial" as const,
    },
  },
  {
    runtime: "daytona",
    status: "shipping" as const,
    notes: "REST API; git clone into /workspace.",
    capabilities: {
      command_capture: "yes" as const,
      command_streaming: "yes" as const,
      background_jobs: "yes" as const,
      filesystem_read: "yes" as const,
      filesystem_write: "yes" as const,
      mount_host_paths: "no" as const,
      browser_cdp: "planned" as const,
      artifacts: "planned" as const,
      secrets: "no" as const,
      snapshots: "yes" as const,
      internet: "yes" as const,
      gpu: "planned" as const,
    },
  },
  {
    runtime: "sprites",
    status: "shipping" as const,
    notes: "Persistent Fly.io VM; auto-sleeps when idle.",
    capabilities: {
      command_capture: "yes" as const,
      command_streaming: "yes" as const,
      background_jobs: "yes" as const,
      filesystem_read: "yes" as const,
      filesystem_write: "yes" as const,
      mount_host_paths: "no" as const,
      browser_cdp: "planned" as const,
      artifacts: "planned" as const,
      secrets: "no" as const,
      snapshots: "yes" as const,
      internet: "yes" as const,
      gpu: "planned" as const,
    },
  },
  {
    runtime: "modal",
    status: "shipping" as const,
    notes: "Embedded Python sidecar; timeout-capped.",
    capabilities: {
      command_capture: "yes" as const,
      command_streaming: "yes" as const,
      background_jobs: "yes" as const,
      filesystem_read: "yes" as const,
      filesystem_write: "yes" as const,
      mount_host_paths: "no" as const,
      browser_cdp: "planned" as const,
      artifacts: "planned" as const,
      secrets: "no" as const,
      snapshots: "no" as const,
      internet: "yes" as const,
      gpu: "planned" as const,
    },
  },
];
</script>

<template>
  <main class="pg">
    <header class="pg-hero">
      <h1 class="pg-h1">Runtimes</h1>
      <p class="pg-lead">
        Every shell command and file edit routes through a pluggable
        <code>CommandExecutor</code> + <code>Workspace</code>. Switch between
        your host, Docker, or a cloud sandbox with one config key or
        <code>GLUE_RUNTIME</code>.
      </p>
      <p class="pg-source">
        Source:
        <a
          href="https://github.com/helgesverre/glue/blob/main/docs/reference/runtime-capabilities.yaml"
          target="_blank"
          rel="noreferrer"
          >docs/reference/runtime-capabilities.yaml</a
        >
      </p>
    </header>

    <!-- ─── Band 1: Interactive Runtime Ladder ────────────────────────── -->
    <section class="band">
      <div class="band-label">The ladder</div>
      <div class="band-body">
        <div
          class="ladder-tabs"
          role="tablist"
          aria-label="Choose a runtime"
          @keydown="onLadderKeydown"
        >
          <button
            v-for="rt in runtimes"
            :id="`rt-tab-${rt.id}`"
            :key="rt.id"
            type="button"
            role="tab"
            class="ladder-tab"
            :aria-selected="selectedId === rt.id"
            :tabindex="selectedId === rt.id ? 0 : -1"
            @click="selectedId = rt.id"
          >
            <span class="lt-tier">{{ rt.tier }}</span>
            <span class="lt-name">{{ rt.name }}</span>
            <span class="lt-sub">{{ rt.tagline }}</span>
          </button>
        </div>

        <div
          class="detail-box"
          role="tabpanel"
          :aria-labelledby="`rt-tab-${selected.id}`"
        >
          <div class="detail-info">
            <div class="detail-head">
              <h2 class="detail-title">{{ selected.name }}</h2>
              <FeatureStatus :status="selected.status" />
              <span v-if="selected.statusNote" class="detail-note">
                {{ selected.statusNote }}
              </span>
            </div>

            <p class="detail-when">{{ selected.whenToUse }}</p>

            <dl class="spec-dl">
              <div>
                <dt>Isolation</dt>
                <dd>{{ selected.isolation }}</dd>
              </div>
              <div>
                <dt>Files</dt>
                <dd>{{ selected.persistence }}</dd>
              </div>
              <div>
                <dt>Requires</dt>
                <dd>{{ selected.requirements }}</dd>
              </div>
            </dl>

            <a :href="selected.guideHref" class="sq-link">
              {{ selected.guideLabel }} →
            </a>
          </div>

          <div class="detail-code">
            <div class="code-bar">
              <span>{{ selected.configTitle }}</span>
              <button
                type="button"
                class="code-copy"
                :class="{ copied }"
                @click="copyConfig"
              >
                {{ copied ? "copied ✓" : "copy" }}
              </button>
            </div>
            <pre class="code-pre"><code>{{ selected.config }}</code></pre>
          </div>
        </div>
      </div>
    </section>

    <!-- ─── Band 2: Cloud Patch Sync Flow ─────────────────────────────── -->
    <section class="band">
      <div class="band-label">Cloud patches</div>
      <div class="band-body">
        <p class="band-lead">
          Remote sandboxes never mutate your local checkout behind your back.
          Review and apply changes explicitly after the session closes.
        </p>

        <ol class="flow">
          <li class="flow-step">
            <span class="flow-num">01</span>
            <div class="flow-title">Bootstrap &amp; run</div>
            <p class="flow-desc">
              Glue clones your repo into <code>/workspace</code> inside Daytona,
              Sprites, or Modal and runs the agent remotely.
            </p>
          </li>
          <li class="flow-step">
            <span class="flow-num">02</span>
            <div class="flow-title">Capture mbox</div>
            <p class="flow-desc">
              On shutdown, remote commits export to <code>runtime.mbox</code>
              inside your local session folder.
            </p>
          </li>
          <li class="flow-step">
            <span class="flow-num">03</span>
            <div class="flow-title">Review &amp; apply</div>
            <p class="flow-desc">
              Run <code>glue session diff &lt;id&gt;</code> to inspect, then
              <code>glue session apply &lt;id&gt;</code> via <code>git am</code>.
            </p>
          </li>
        </ol>

        <p class="band-foot">
          <a href="/docs/using-glue/session-patches">Session patches guide →</a>
        </p>
      </div>
    </section>

    <!-- ─── Band 3: Capability Matrix ─────────────────────────────────── -->
    <section class="band">
      <div class="band-label">Capability matrix</div>
      <div class="band-body">
        <p class="band-lead">
          What each runtime supports today. Cloud-provided browsers and remote
          artifact syncing are tracked separately.
        </p>
        <RuntimeMatrix
          :capabilities="matrixCaps"
          :rows="matrixRows"
          caption="Verified against docs/reference/runtime-capabilities.yaml."
        />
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

/* ── Editorial Bands ──────────────────────────────────────────────────── */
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
  margin: 0 0 1.75rem;
  font-size: 0.94rem;
  line-height: 1.6;
  color: var(--fg-2);
  max-inline-size: 60ch;
}

.band-foot {
  margin: 1.5rem 0 0;
  font-family: var(--vp-font-family-mono);
  font-size: 0.8rem;
}

.band-foot a,
.sq-link {
  color: var(--fg);
  text-decoration: underline;
  text-underline-offset: 0.24em;
  text-decoration-color: var(--line-strong);
  font-family: var(--vp-font-family-mono);
  font-size: 0.78rem;
}

.band-foot a:hover,
.sq-link:hover {
  text-decoration-color: var(--accent);
}

/* ── Interactive 5-column Ladder Strip ────────────────────────────────── */
.ladder-tabs {
  display: grid;
  grid-template-columns: repeat(5, minmax(0, 1fr));
  border-inline-start: 1px solid var(--line);
  border-block-start: 1px solid var(--line);
}

@media (max-width: 960px) {
  .ladder-tabs {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
}

@media (max-width: 520px) {
  .ladder-tabs {
    grid-template-columns: 1fr;
  }
}

.ladder-tab {
  position: relative;
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  gap: 0.25rem;
  padding: 1rem 0.9rem;
  border: none;
  border-inline-end: 1px solid var(--line);
  border-block-end: 1px solid var(--line);
  background: transparent;
  text-align: left;
  cursor: pointer;
  transition: background-color 120ms ease;
}

.ladder-tab:hover {
  background: var(--surface);
}

.ladder-tab[aria-selected="true"] {
  background: var(--surface);
}

.ladder-tab[aria-selected="true"]::after {
  content: "";
  position: absolute;
  inset: auto 0 0;
  border-block-end: 2px solid var(--accent);
}

.lt-tier {
  font-family: var(--vp-font-family-mono);
  font-size: 0.66rem;
  color: var(--fg-3);
}

.lt-name {
  font-family: var(--vp-font-family-mono);
  font-size: 0.92rem;
  font-weight: 600;
  color: var(--fg);
}

.lt-sub {
  font-size: 0.76rem;
  line-height: 1.4;
  color: var(--fg-3);
}

/* ── Detail Workbench Panel ───────────────────────────────────────────── */
.detail-box {
  display: grid;
  grid-template-columns: minmax(0, 1.05fr) minmax(0, 1fr);
  border: 1px solid var(--line);
  border-block-start: none;
  background: var(--surface);
}

@media (max-width: 860px) {
  .detail-box {
    grid-template-columns: 1fr;
  }
}

.detail-info {
  padding: 1.5rem;
  border-inline-end: 1px solid var(--line);
  display: flex;
  flex-direction: column;
  gap: 1rem;
}

@media (max-width: 860px) {
  .detail-info {
    border-inline-end: none;
    border-block-end: 1px solid var(--line);
  }
}

.detail-head {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 0.6rem;
}

.detail-title {
  margin: 0;
  font-family: var(--vp-font-family-mono);
  font-size: 1.15rem;
  font-weight: 500;
  color: var(--fg);
}

.detail-note {
  font-family: var(--vp-font-family-mono);
  font-size: 0.72rem;
  color: var(--fg-3);
}

.detail-when {
  margin: 0;
  font-size: 0.88rem;
  line-height: 1.55;
  color: var(--fg-2);
}

.spec-dl {
  margin: 0;
  border-block-start: 1px solid var(--line);
}

.spec-dl > div {
  display: grid;
  grid-template-columns: 5.5rem 1fr;
  gap: 0.75rem;
  padding-block: 0.55rem;
  border-block-end: 1px solid var(--line);
  font-size: 0.82rem;
}

.spec-dl dt {
  font-family: var(--vp-font-family-mono);
  font-size: 0.74rem;
  color: var(--fg-3);
}

.spec-dl dd {
  margin: 0;
  color: var(--fg-2);
}

.detail-code {
  display: flex;
  flex-direction: column;
  background: #0b0b0f;
  min-inline-size: 0;
}

.code-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 0.6rem 1rem;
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
  border-color: color-mix(in srgb, var(--glue-success) 40%, var(--line));
}

.code-pre {
  margin: 0;
  padding: 1.15rem 1rem;
  font-family: var(--vp-font-family-mono);
  font-size: 0.8rem;
  line-height: 1.7;
  color: var(--fg);
  overflow-x: auto;
  flex: 1;
}

/* ── 3-Step Cloud Patch Flow ──────────────────────────────────────────── */
.flow {
  list-style: none;
  margin: 0;
  padding: 0;
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  border-inline-start: 1px solid var(--line);
  border-block-start: 1px solid var(--line);
}

@media (max-width: 720px) {
  .flow {
    grid-template-columns: 1fr;
  }
}

.flow-step {
  padding: 1.25rem;
  border-inline-end: 1px solid var(--line);
  border-block-end: 1px solid var(--line);
}

.flow-num {
  display: block;
  font-family: var(--vp-font-family-mono);
  font-size: 0.72rem;
  color: var(--accent);
  margin-block-end: 0.45rem;
}

.flow-title {
  font-size: 0.92rem;
  font-weight: 600;
  color: var(--fg);
  margin-block-end: 0.35rem;
}

.flow-desc {
  margin: 0;
  font-size: 0.84rem;
  line-height: 1.55;
  color: var(--fg-2);
}
</style>
