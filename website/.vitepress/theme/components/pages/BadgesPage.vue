<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref, watch } from "vue";
import rawBadges from "../../../../public/badges/badges.json";

interface BadgeItem {
  id: string;
  file: string;
  pngFile?: string;
  label: string;
  message: string;
  category: "status" | "brand" | "reverse";
  style: "sm" | "md" | "lg";
  variant?: "square" | "rounded";
  width?: number;
  height?: number;
}

type SizeMode = "sm" | "md" | "lg";
type ShapeMode = "square" | "rounded";
type AssetExt = "svg" | "png";
type CopyFormat = "markdown" | "html" | "img" | "url";
type CanvasMode = "dark" | "light" | "split";

const BADGE_URL_BASE = "https://getglue.dev/badges";
const LINK_TARGET = "https://getglue.dev";

function persisted<T extends string>(key: string, initial: T) {
  const v = ref<T>(initial);
  onMounted(() => {
    try {
      const saved = localStorage.getItem(key) as T | null;
      if (saved) v.value = saved;
    } catch {
      /* private mode */
    }
    watch(v, (n) => {
      try {
        localStorage.setItem(key, n);
      } catch {
        /* private mode */
      }
    });
  });
  return v;
}

const badges = rawBadges as BadgeItem[];

const selectedStyle = persisted<SizeMode>("badges:style", "sm");
const selectedVariant = persisted<ShapeMode>("badges:variant", "square");
const selectedExt = persisted<AssetExt>("badges:ext", "svg");
const selectedFormat = persisted<CopyFormat>("badges:format", "markdown");
const selectedCanvas = persisted<CanvasMode>("badges:canvas", "dark");
const query = ref("");

const activeBadgeKey = ref<string>("status|Glue|agent-ready");
const copySuccessId = ref<string | null>(null);
const copiedBar = ref(false);

let copyTimer: ReturnType<typeof setTimeout> | null = null;
let barTimer: ReturnType<typeof setTimeout> | null = null;

onBeforeUnmount(() => {
  if (copyTimer) clearTimeout(copyTimer);
  if (barTimer) clearTimeout(barTimer);
});

const categories: Array<{
  id: BadgeItem["category"];
  label: string;
  desc: string;
}> = [
  {
    id: "status",
    label: "Status",
    desc: "Capability and build-state badges for READMEs and docs.",
  },
  {
    id: "brand",
    label: "Brand",
    desc: "Attribution and editorial badges.",
  },
  {
    id: "reverse",
    label: "Reverse",
    desc: "Inverted yellow-leading variants for high contrast on dark canvases.",
  },
];

function badgeKey(b: BadgeItem): string {
  return `${b.category}|${b.label}|${b.message}`;
}

function fileFor(b: BadgeItem): string {
  return selectedExt.value === "png" && b.pngFile ? b.pngFile : b.file;
}

function escAttr(s: string): string {
  return String(s)
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/"/g, "&quot;");
}

function escMd(s: string): string {
  return String(s).replace(/([[\]])/g, "\\$1");
}

function formatSnippet(b: BadgeItem): string {
  const url = `${BADGE_URL_BASE}/${fileFor(b)}`;
  const alt = `${b.label} ${b.message}`;
  switch (selectedFormat.value) {
    case "html":
      return `<a href="${LINK_TARGET}"><img src="${url}" alt="${escAttr(alt)}"></a>`;
    case "img":
      return `<img src="${url}" alt="${escAttr(alt)}">`;
    case "url":
      return url;
    case "markdown":
    default:
      return `[![${escMd(alt)}](${url})](${LINK_TARGET})`;
  }
}

const filteredBadges = computed(() => {
  const q = query.value.trim().toLowerCase();
  return badges.filter((b) => {
    if (b.style !== selectedStyle.value) return false;
    if ((b.variant || "square") !== selectedVariant.value) return false;
    if (!q) return true;
    return `${b.label} ${b.message} ${b.category}`.toLowerCase().includes(q);
  });
});

function badgesForCategory(cat: BadgeItem["category"]): BadgeItem[] {
  return filteredBadges.value.filter((b) => b.category === cat);
}

const visibleCategories = computed(() =>
  categories.filter((c) => badgesForCategory(c.id).length > 0),
);

const activeBadge = computed<BadgeItem | null>(() => {
  const exact = filteredBadges.value.find(
    (b) => badgeKey(b) === activeBadgeKey.value,
  );
  if (exact) return exact;
  return filteredBadges.value[0] ?? null;
});

const activeSnippet = computed(() =>
  activeBadge.value ? formatSnippet(activeBadge.value) : "",
);

async function copyBadge(b: BadgeItem) {
  activeBadgeKey.value = badgeKey(b);
  try {
    await navigator.clipboard.writeText(formatSnippet(b));
  } catch {
    /* clipboard unavailable */
  }
  copySuccessId.value = b.id;
  if (copyTimer) clearTimeout(copyTimer);
  copyTimer = setTimeout(() => {
    copySuccessId.value = null;
    copyTimer = null;
  }, 1400);
}

async function copyActiveSnippet() {
  if (!activeBadge.value) return;
  try {
    await navigator.clipboard.writeText(activeSnippet.value);
  } catch {
    /* clipboard unavailable */
  }
  copiedBar.value = true;
  if (barTimer) clearTimeout(barTimer);
  barTimer = setTimeout(() => {
    copiedBar.value = false;
    barTimer = null;
  }, 1400);
}
</script>

<template>
  <main class="pg">
    <header class="pg-hero">
      <h1 class="pg-h1">Badges</h1>
      <p class="pg-lead">
        Static SVG and PNG badges hosted at <code>getglue.dev/badges/</code>.
        Pick a size, shape, and snippet format — click any badge to copy.
      </p>
    </header>

    <!-- ─── Unified Obsidian Control Bar ──────────────────────────────── -->
    <section class="controls" aria-label="Badge options">
      <div class="ctrl-cell ctrl-wide">
        <span class="ctrl-label">Size</span>
        <div class="seg" role="group" aria-label="Size">
          <button
            v-for="opt in [
              { id: 'sm', label: 'sm', sub: '20' },
              { id: 'md', label: 'md', sub: '24' },
              { id: 'lg', label: 'lg', sub: '32' },
            ]"
            :key="opt.id"
            type="button"
            class="seg-btn"
            :class="{ active: selectedStyle === opt.id }"
            @click="selectedStyle = opt.id as SizeMode"
          >
            {{ opt.label }}<span class="seg-sub">{{ opt.sub }}</span>
          </button>
        </div>
      </div>

      <div class="ctrl-cell">
        <span class="ctrl-label">Shape</span>
        <div class="seg" role="group" aria-label="Shape">
          <button
            type="button"
            class="seg-btn"
            :class="{ active: selectedVariant === 'square' }"
            @click="selectedVariant = 'square'"
          >
            square
          </button>
          <button
            type="button"
            class="seg-btn"
            :class="{ active: selectedVariant === 'rounded' }"
            @click="selectedVariant = 'rounded'"
          >
            rounded
          </button>
        </div>
      </div>

      <div class="ctrl-cell">
        <span class="ctrl-label">Asset</span>
        <div class="seg" role="group" aria-label="File type">
          <button
            type="button"
            class="seg-btn"
            :class="{ active: selectedExt === 'svg' }"
            @click="selectedExt = 'svg'"
          >
            svg
          </button>
          <button
            type="button"
            class="seg-btn"
            :class="{ active: selectedExt === 'png' }"
            @click="selectedExt = 'png'"
          >
            png
          </button>
        </div>
      </div>

      <div class="ctrl-cell ctrl-wide">
        <span class="ctrl-label">Format</span>
        <div class="seg" role="group" aria-label="Copy format">
          <button
            v-for="opt in [
              { id: 'markdown', label: 'md' },
              { id: 'html', label: 'html' },
              { id: 'img', label: '<img>' },
              { id: 'url', label: 'url' },
            ]"
            :key="opt.id"
            type="button"
            class="seg-btn"
            :class="{ active: selectedFormat === opt.id }"
            @click="selectedFormat = opt.id as CopyFormat"
          >
            {{ opt.label }}
          </button>
        </div>
      </div>

      <div class="ctrl-cell ctrl-wide">
        <span class="ctrl-label">Canvas</span>
        <div class="seg" role="group" aria-label="Preview background">
          <button
            v-for="bg in ['dark', 'light', 'split']"
            :key="bg"
            type="button"
            class="seg-btn"
            :class="{ active: selectedCanvas === bg }"
            @click="selectedCanvas = bg as CanvasMode"
          >
            {{ bg }}
          </button>
        </div>
      </div>

      <div class="ctrl-cell ctrl-search">
        <label class="ctrl-label" for="badge-filter">Filter</label>
        <input
          id="badge-filter"
          v-model="query"
          type="search"
          class="filter-input"
          placeholder="agent-ready, passing…"
        />
      </div>
    </section>

    <!-- ─── Live Selected Snippet Bar ─────────────────────────────────── -->
    <section
      v-if="activeBadge"
      class="snippet-bar"
      aria-label="Selected badge snippet"
    >
      <div class="snippet-head">
        <span class="snippet-title">
          <span class="snippet-dot" aria-hidden="true" />
          {{ activeBadge.label }} · {{ activeBadge.message }}
          <span class="snippet-dims"
            >{{ activeBadge.width }}×{{ activeBadge.height }} ·
            {{ selectedExt }}</span
          >
        </span>
        <div class="snippet-actions">
          <a
            :href="`/badges/${fileFor(activeBadge)}`"
            :download="fileFor(activeBadge)"
            class="sn-btn"
          >
            Download .{{ selectedExt }}
          </a>
          <button
            type="button"
            class="sn-btn sn-btn-primary"
            @click="copyActiveSnippet"
          >
            {{ copiedBar ? "Copied ✓" : "Copy snippet" }}
          </button>
        </div>
      </div>
      <pre class="snippet-code"><code>{{ activeSnippet }}</code></pre>
    </section>

    <!-- ─── Categorized Badge Grids ───────────────────────────────────── -->
    <section
      v-for="cat in visibleCategories"
      :key="cat.id"
      class="badge-band"
    >
      <div class="band-head">
        <div class="band-title-row">
          <h2 class="band-title">{{ cat.label }}</h2>
          <span class="band-count">{{ badgesForCategory(cat.id).length }}</span>
        </div>
        <p class="band-desc">{{ cat.desc }}</p>
      </div>

      <div class="badge-grid">
        <button
          v-for="badge in badgesForCategory(cat.id)"
          :key="badgeKey(badge)"
          type="button"
          class="badge-tile"
          :class="{
            selected: activeBadge && badgeKey(activeBadge) === badgeKey(badge),
            copied: copySuccessId === badge.id,
          }"
          @click="copyBadge(badge)"
          @mouseenter="activeBadgeKey = badgeKey(badge)"
        >
          <span
            class="tile-stage"
            :class="`canvas-${selectedCanvas}`"
          >
            <template v-if="selectedCanvas === 'split'">
              <span class="split-half split-dark">
                <img
                  :src="`/badges/${fileFor(badge)}`"
                  :alt="`${badge.label} ${badge.message}`"
                  :width="badge.width"
                  :height="badge.height"
                  loading="lazy"
                />
              </span>
              <span class="split-half split-light">
                <img
                  :src="`/badges/${fileFor(badge)}`"
                  :alt="''"
                  :width="badge.width"
                  :height="badge.height"
                  loading="lazy"
                  aria-hidden="true"
                />
              </span>
            </template>
            <template v-else>
              <img
                :src="`/badges/${fileFor(badge)}`"
                :alt="`${badge.label} ${badge.message}`"
                :width="badge.width"
                :height="badge.height"
                loading="lazy"
              />
            </template>
          </span>

          <span class="tile-foot">
            <span class="tile-name">
              <span class="tile-label">{{ badge.label }}</span>
              <span class="tile-sep" aria-hidden="true">/</span>
              <span class="tile-msg">{{ badge.message }}</span>
            </span>
            <span v-if="copySuccessId === badge.id" class="tile-copied">
              copied ✓
            </span>
            <span v-else class="tile-dims">
              {{ badge.width }}×{{ badge.height }}
            </span>
          </span>
        </button>
      </div>
    </section>

    <p v-if="visibleCategories.length === 0" class="empty-state">
      No badges match <code>{{ query }}</code>.
      <button type="button" class="clear-btn" @click="query = ''">
        Clear filter
      </button>
    </p>
  </main>
</template>

<style scoped>
.pg {
  color: var(--vp-c-text-1);
}

.pg-hero {
  margin-block-end: 2rem;
}

.pg-h1 {
  font-family: var(--vp-font-family-mono);
  font-size: clamp(2rem, 4vw, 3.15rem);
  font-weight: 400;
  line-height: 1.08;
  letter-spacing: -0.03em;
  color: #f4f4f6;
  margin: 0 0 1rem;
}

.pg-lead {
  font-size: 1rem;
  line-height: 1.6;
  color: var(--vp-c-text-2);
  max-inline-size: 62ch;
  margin: 0;
}

.pg-lead code {
  font-family: var(--vp-font-family-mono);
  font-size: 0.88em;
  color: var(--vp-c-text-1);
}

/* ── Control bar ──────────────────────────────────────────────────────── */
.controls {
  display: flex;
  flex-wrap: wrap;
  border-inline-start: 1px solid var(--vp-c-divider);
  border-block-start: 1px solid var(--vp-c-divider);
  background: var(--glue-surface);
  margin-block-end: 1.25rem;
}

.ctrl-cell {
  display: flex;
  flex-direction: column;
  gap: 0.45rem;
  padding: 0.7rem 0.9rem;
  border-inline-end: 1px solid var(--vp-c-divider);
  border-block-end: 1px solid var(--vp-c-divider);
  min-inline-size: 0;
  flex: 0 1 auto;
}

.ctrl-search {
  flex: 1 1 180px;
}

@media (max-width: 720px) {
  .controls {
    display: grid;
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }

  .ctrl-wide,
  .ctrl-search {
    grid-column: 1 / -1;
  }

  .seg {
    display: flex;
    inline-size: 100%;
  }

  .seg-btn {
    flex: 1 1 0;
    justify-content: center;
    padding-inline: 0.35rem;
  }
}

.ctrl-label {
  font-family: var(--vp-font-family-mono);
  font-size: 0.64rem;
  letter-spacing: 0.08em;
  text-transform: uppercase;
  color: var(--vp-c-text-3);
}

.seg {
  display: inline-flex;
  border: 1px solid var(--vp-c-divider);
  background: #0a0a0d;
}

.seg-btn {
  display: inline-flex;
  align-items: baseline;
  gap: 0.25rem;
  border: 0;
  border-inline-end: 1px solid var(--vp-c-divider);
  background: transparent;
  padding: 0.3rem 0.6rem;
  font-family: var(--vp-font-family-mono);
  font-size: 0.74rem;
  color: var(--vp-c-text-3);
  cursor: pointer;
  transition:
    color 110ms ease,
    background-color 110ms ease;
}

.seg-btn:last-child {
  border-inline-end: 0;
}

.seg-btn:hover {
  color: var(--vp-c-text-1);
  background: rgba(255, 255, 255, 0.02);
}

.seg-btn.active {
  background: #14141a;
  color: var(--glue-accent);
  font-weight: 500;
}

.seg-sub {
  font-size: 0.64rem;
  opacity: 0.65;
}

.filter-input {
  inline-size: 100%;
  min-inline-size: 0;
  border: 1px solid var(--vp-c-divider);
  background: #0a0a0d;
  color: var(--vp-c-text-1);
  padding: 0.3rem 0.6rem;
  font-family: var(--vp-font-family-mono);
  font-size: 0.74rem;
  line-height: 1.4;
}

.filter-input::placeholder {
  color: var(--vp-c-text-3);
}

.filter-input:focus {
  outline: none;
  border-color: var(--glue-border-strong);
}

/* ── Live snippet preview ─────────────────────────────────────────────── */
.snippet-bar {
  border: 1px solid var(--vp-c-divider);
  background: #0c0c10;
  margin-block-end: 2.5rem;
}

.snippet-head {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 0.75rem;
  padding: 0.55rem 0.85rem;
  border-block-end: 1px solid var(--vp-c-divider);
  background: var(--glue-surface);
}

.snippet-title {
  display: inline-flex;
  align-items: center;
  gap: 0.5rem;
  font-family: var(--vp-font-family-mono);
  font-size: 0.74rem;
  color: var(--vp-c-text-1);
}

.snippet-dot {
  inline-size: 6px;
  block-size: 6px;
  background: var(--glue-accent);
  flex-shrink: 0;
}

.snippet-dims {
  color: var(--vp-c-text-3);
  font-size: 0.68rem;
}

.snippet-actions {
  display: inline-flex;
  align-items: center;
  gap: 0.45rem;
}

.sn-btn {
  display: inline-flex;
  align-items: center;
  padding: 0.28rem 0.65rem;
  border: 1px solid var(--vp-c-divider);
  background: #0a0a0d;
  color: var(--vp-c-text-2);
  font-family: var(--vp-font-family-mono);
  font-size: 0.72rem;
  text-decoration: none;
  cursor: pointer;
  transition:
    color 110ms ease,
    border-color 110ms ease,
    background-color 110ms ease;
}

.sn-btn:hover {
  color: var(--vp-c-text-1);
  border-color: var(--glue-border-strong);
}

.sn-btn-primary {
  background: var(--vp-c-text-1);
  border-color: var(--vp-c-text-1);
  color: #09090b;
  font-weight: 600;
}

.sn-btn-primary:hover {
  background: var(--glue-accent);
  border-color: var(--glue-accent);
  color: #09090b;
}

.snippet-code {
  margin: 0;
  padding: 0.75rem 0.85rem;
  overflow-x: auto;
  font-family: var(--vp-font-family-mono);
  font-size: 0.74rem;
  line-height: 1.5;
  color: var(--vp-c-text-2);
}

.snippet-code code {
  font-family: inherit;
  background: transparent;
  padding: 0;
  white-space: pre;
}

/* ── Category bands & collapsed hairline grid ─────────────────────────── */
.badge-band {
  margin-block-end: 2.75rem;
}

.band-head {
  display: flex;
  flex-wrap: wrap;
  align-items: baseline;
  justify-content: space-between;
  gap: 0.5rem 1.5rem;
  margin-block-end: 0.85rem;
}

.band-title-row {
  display: inline-flex;
  align-items: baseline;
  gap: 0.55rem;
}

.band-title {
  font-family: var(--vp-font-family-mono);
  font-size: 0.96rem;
  font-weight: 500;
  letter-spacing: -0.01em;
  color: #f4f4f6;
  margin: 0;
}

.band-count {
  font-family: var(--vp-font-family-mono);
  font-size: 0.72rem;
  color: var(--vp-c-text-3);
}

.band-desc {
  font-size: 0.82rem;
  color: var(--vp-c-text-3);
  margin: 0;
}

.badge-grid {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  border-inline-start: 1px solid var(--vp-c-divider);
  border-block-start: 1px solid var(--vp-c-divider);
}

@media (max-width: 980px) {
  .badge-grid {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
}

@media (max-width: 600px) {
  .badge-grid {
    grid-template-columns: 1fr;
  }
}

.badge-tile {
  display: flex;
  flex-direction: column;
  min-inline-size: 0;
  padding: 0;
  border: 0;
  border-inline-end: 1px solid var(--vp-c-divider);
  border-block-end: 1px solid var(--vp-c-divider);
  background: var(--glue-surface);
  text-align: left;
  cursor: pointer;
  transition: background-color 110ms ease;
}

.badge-tile:hover {
  background: #131319;
}

.badge-tile.selected .tile-foot {
  background: #14141a;
}

.badge-tile.copied .tile-foot {
  background: rgba(74, 222, 128, 0.08);
}

.tile-stage {
  display: flex;
  align-items: center;
  justify-content: center;
  min-block-size: 86px;
  padding: 1.15rem 1rem;
  inline-size: 100%;
  overflow: hidden;
}

.tile-stage.canvas-dark {
  background: #0f0f13;
}

.tile-stage.canvas-light {
  background: #f4f4f6;
}

.tile-stage.canvas-split {
  display: flex;
  flex-direction: column;
  padding: 0;
  min-block-size: 108px;
}

.split-half {
  display: flex;
  align-items: center;
  justify-content: center;
  inline-size: 100%;
  flex: 1;
  padding: 0.7rem 0.85rem;
}

.split-dark {
  background: #0f0f13;
}

.split-light {
  background: #f4f4f6;
}

.tile-stage img {
  display: block;
  max-inline-size: 100%;
  width: auto;
  height: auto;
  image-rendering: -webkit-optimize-contrast;
}

.tile-foot {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 0.65rem;
  padding: 0.55rem 0.8rem;
  border-block-start: 1px solid var(--vp-c-divider);
  background: #0b0b0f;
  inline-size: 100%;
  min-inline-size: 0;
  transition: background-color 110ms ease;
}

.tile-name {
  display: inline-flex;
  align-items: baseline;
  gap: 0.3rem;
  font-family: var(--vp-font-family-mono);
  font-size: 0.72rem;
  min-inline-size: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.tile-label {
  color: var(--vp-c-text-3);
}

.tile-sep {
  color: var(--vp-c-text-3);
  opacity: 0.5;
}

.tile-msg {
  color: var(--vp-c-text-1);
}

.tile-dims {
  font-family: var(--vp-font-family-mono);
  font-size: 0.66rem;
  color: var(--vp-c-text-3);
  flex-shrink: 0;
}

.tile-copied {
  font-family: var(--vp-font-family-mono);
  font-size: 0.68rem;
  color: var(--glue-success);
  font-weight: 500;
  flex-shrink: 0;
}

.empty-state {
  font-family: var(--vp-font-family-mono);
  font-size: 0.82rem;
  color: var(--vp-c-text-3);
  padding: 2rem 0;
}

.clear-btn {
  margin-inline-start: 0.5rem;
  border: 1px solid var(--vp-c-divider);
  background: transparent;
  color: var(--vp-c-text-1);
  padding: 0.2rem 0.55rem;
  font-family: inherit;
  font-size: 0.74rem;
  cursor: pointer;
}
</style>
