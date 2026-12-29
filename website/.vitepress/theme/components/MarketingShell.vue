<script setup lang="ts">
import { computed, ref, watch } from "vue";
import { useData, useRoute } from "vitepress";

const { frontmatter } = useData();
const route = useRoute();
const menuOpen = ref(false);

const isCustomPage = computed(
  () =>
    frontmatter.value.pageClass === "page-home" ||
    frontmatter.value.layout === "page",
);

const primaryNav = [
  { idx: "1", label: "Docs", href: "/docs/getting-started/installation" },
  { idx: "2", label: "Features", href: "/features" },
  { idx: "3", label: "Models", href: "/models" },
  { idx: "4", label: "Runtimes", href: "/runtimes" },
  { idx: "5", label: "Web Tools", href: "/web" },
  { idx: "6", label: "Sessions", href: "/sessions" },
  { idx: "7", label: "Why", href: "/why" },
];

const metaNav = [
  { label: "Web UI", href: "/docs/using-glue/web-ui" },
  { label: "Changelog", href: "/changelog" },
  { label: "API", href: "/api/" },
  { label: "Brand", href: "/brand" },
  { label: "Badges", href: "/badges" },
];

function isActive(href: string): boolean {
  const path = route.path.replace(/\.html$/, "").replace(/\/$/, "") || "/";
  const target = href.replace(/\/$/, "") || "/";
  if (target === "/docs/getting-started/installation") {
    return path.startsWith("/docs");
  }
  return path === target;
}

watch(
  () => route.path,
  () => {
    menuOpen.value = false;
  },
);
</script>

<template>
  <div class="ms-root">
    <!-- Mobile sticky header (< 960px) -->
    <header class="ms-mobile-bar">
      <a href="/" class="ms-brand" aria-label="Glue home">
        <img src="/brand/symbol-yellow.svg" alt="" width="20" height="20" />
        <span>glue</span>
      </a>
      <div class="ms-mobile-right">
        <a
          href="https://github.com/helgesverre/glue"
          class="ms-gh"
          aria-label="GitHub repository"
          target="_blank"
          rel="noreferrer"
        >
          <svg viewBox="0 0 24 24" width="18" height="18" fill="currentColor" aria-hidden="true">
            <path d="M12 .3a12 12 0 0 0-3.8 23.4c.6.1.8-.3.8-.6v-2c-3.3.7-4-1.6-4-1.6-.6-1.4-1.4-1.8-1.4-1.8-1-.7.1-.7.1-.7 1.2.1 1.8 1.2 1.8 1.2 1 1.8 2.8 1.3 3.5 1 .1-.8.4-1.3.7-1.6-2.7-.3-5.5-1.3-5.5-6 0-1.2.5-2.3 1.3-3.1-.1-.4-.6-1.6.1-3.2 0 0 1-.3 3.3 1.2a11.5 11.5 0 0 1 6 0c2.3-1.5 3.3-1.2 3.3-1.2.7 1.6.2 2.8.1 3.2.8.8 1.3 1.9 1.3 3.2 0 4.6-2.8 5.6-5.5 5.9.4.4.8 1.1.8 2.2v3.3c0 .3.2.7.8.6A12 12 0 0 0 12 .3" />
          </svg>
        </a>
        <button
          type="button"
          class="ms-menu-btn"
          :aria-expanded="menuOpen"
          aria-controls="ms-mobile-drawer"
          @click="menuOpen = !menuOpen"
        >
          {{ menuOpen ? "Close" : "Menu" }}
        </button>
      </div>
    </header>

    <nav
      v-if="menuOpen"
      id="ms-mobile-drawer"
      class="ms-mobile-drawer"
      aria-label="Site navigation"
    >
      <ul class="ms-nav-list">
        <li v-for="item in primaryNav" :key="item.href">
          <a
            :href="item.href"
            class="ms-nav-link"
            :class="{ active: isActive(item.href) }"
          >
            <span class="ms-idx">[{{ item.idx }}]</span>
            <span>{{ item.label }}</span>
          </a>
        </li>
      </ul>
      <ul class="ms-nav-list ms-nav-meta">
        <li v-for="item in metaNav" :key="item.href">
          <a
            :href="item.href"
            class="ms-nav-link"
            :class="{ active: isActive(item.href) }"
          >
            <span class="ms-idx">[ ]</span>
            <span>{{ item.label }}</span>
          </a>
        </li>
      </ul>
    </nav>

    <!-- Desktop fixed left rail (>= 960px) -->
    <aside class="ms-rail" aria-label="Site navigation">
      <div class="ms-rail-top">
        <a href="/" class="ms-brand" aria-label="Glue home">
          <img src="/brand/symbol-yellow.svg" alt="" width="20" height="20" />
          <span>glue</span>
        </a>

        <nav class="ms-rail-nav" aria-label="Primary">
          <ul class="ms-nav-list">
            <li v-for="item in primaryNav" :key="item.href">
              <a
                :href="item.href"
                class="ms-nav-link"
                :class="{ active: isActive(item.href) }"
              >
                <span class="ms-idx">[{{ item.idx }}]</span>
                <span>{{ item.label }}</span>
              </a>
            </li>
          </ul>
        </nav>
      </div>

      <div class="ms-rail-foot">
        <ul class="ms-nav-list ms-nav-meta">
          <li v-for="item in metaNav" :key="item.href">
            <a
              :href="item.href"
              class="ms-nav-link"
              :class="{ active: isActive(item.href) }"
            >
              <span class="ms-idx">[ ]</span>
              <span>{{ item.label }}</span>
            </a>
          </li>
        </ul>
        <div class="ms-copy">© {{ new Date().getFullYear() }} Glue</div>
      </div>
    </aside>

    <!-- Desktop top-right GitHub anchor -->
    <a
      href="https://github.com/helgesverre/glue"
      class="ms-corner-gh"
      aria-label="Glue on GitHub"
      target="_blank"
      rel="noreferrer"
    >
      <svg viewBox="0 0 24 24" width="20" height="20" fill="currentColor" aria-hidden="true">
        <path d="M12 .3a12 12 0 0 0-3.8 23.4c.6.1.8-.3.8-.6v-2c-3.3.7-4-1.6-4-1.6-.6-1.4-1.4-1.8-1.4-1.8-1-.7.1-.7.1-.7 1.2.1 1.8 1.2 1.8 1.2 1 1.8 2.8 1.3 3.5 1 .1-.8.4-1.3.7-1.6-2.7-.3-5.5-1.3-5.5-6 0-1.2.5-2.3 1.3-3.1-.1-.4-.6-1.6.1-3.2 0 0 1-.3 3.3 1.2a11.5 11.5 0 0 1 6 0c2.3-1.5 3.3-1.2 3.3-1.2.7 1.6.2 2.8.1 3.2.8.8 1.3 1.9 1.3 3.2 0 4.6-2.8 5.6-5.5 5.9.4.4.8 1.1.8 2.2v3.3c0 .3.2.7.8.6A12 12 0 0 0 12 .3" />
      </svg>
    </a>

    <!-- Main editorial canvas -->
    <div class="ms-main">
      <div v-if="isCustomPage" class="ms-inner ms-inner-home">
        <slot />
      </div>
      <article v-else class="ms-inner ms-doc vp-doc">
        <slot />
      </article>
    </div>
  </div>
</template>

<style scoped>
.ms-root {
  min-block-size: 100dvb;
  background: var(--glue-canvas);
  color: var(--vp-c-text-1);
  padding-block-start: var(--vp-layout-top-height, 3rem);
}

/* ── Desktop left rail ────────────────────────────────────────────────── */
.ms-rail {
  position: fixed;
  inset-block: var(--vp-layout-top-height, 3rem) 0;
  inset-inline-start: 0;
  inline-size: 210px;
  padding: 2rem 1.25rem 1.5rem 1.75rem;
  display: flex;
  flex-direction: column;
  justify-content: space-between;
  gap: 2rem;
  overflow-y: auto;
  z-index: 20;
}

.ms-rail-top {
  display: flex;
  flex-direction: column;
  gap: 2.25rem;
}

.ms-brand {
  display: inline-flex;
  align-items: center;
  gap: 0.6rem;
  font-family: var(--vp-font-family-mono);
  font-size: 0.92rem;
  font-weight: 600;
  color: var(--vp-c-text-1);
  text-decoration: none;
  letter-spacing: -0.01em;
}

.ms-brand img {
  display: block;
}

.ms-nav-list {
  list-style: none;
  margin: 0;
  padding: 0;
  display: flex;
  flex-direction: column;
  gap: 0.42rem;
}

.ms-nav-link {
  display: inline-flex;
  align-items: baseline;
  gap: 0.55rem;
  font-family: var(--vp-font-family-mono);
  font-size: 0.78rem;
  line-height: 1.5;
  color: var(--vp-c-text-3);
  text-decoration: none;
  transition: color 120ms ease;
}

.ms-nav-link:hover {
  color: var(--vp-c-text-1);
}

.ms-nav-link.active {
  color: var(--vp-c-text-1);
}

.ms-nav-link.active .ms-idx {
  color: var(--glue-accent);
}

.ms-idx {
  color: var(--vp-c-text-3);
  font-variant-numeric: tabular-nums;
}

.ms-nav-meta .ms-nav-link {
  font-size: 0.74rem;
}

.ms-rail-foot {
  display: flex;
  flex-direction: column;
  gap: 1.15rem;
}

.ms-copy {
  font-family: var(--vp-font-family-mono);
  font-size: 0.68rem;
  color: var(--vp-c-text-3);
  opacity: 0.75;
}

.ms-corner-gh {
  position: fixed;
  inset-block-start: calc(var(--vp-layout-top-height, 3rem) + 1.85rem);
  inset-inline-end: 2rem;
  color: var(--vp-c-text-2);
  display: inline-flex;
  padding: 0.25rem;
  z-index: 20;
  transition: color 120ms ease;
}

.ms-corner-gh:hover {
  color: var(--vp-c-text-1);
}

/* ── Main column ──────────────────────────────────────────────────────── */
.ms-main {
  margin-inline-start: 210px;
  padding-inline: clamp(1.5rem, 4vw, 3.5rem);
  padding-block: 1.75rem 5rem;
}

.ms-inner {
  max-inline-size: 1080px;
}

/* Editorial typography for markdown custom pages (/features, /models, /why...) */
.ms-doc :deep(h1) {
  font-family: var(--vp-font-family-mono);
  font-size: clamp(2rem, 4vw, 3.15rem);
  font-weight: 400;
  line-height: 1.08;
  letter-spacing: -0.03em;
  color: #f4f4f6;
  margin: 0 0 1.25rem;
}

.ms-doc :deep(h2:not([class])) {
  font-family: var(--vp-font-family-mono);
  font-size: clamp(1.15rem, 2vw, 1.45rem);
  font-weight: 500;
  letter-spacing: -0.02em;
  margin-block-start: 3.25rem;
  padding-block-start: 1.75rem;
  border-block-start: 1px solid var(--vp-c-divider);
}

.ms-doc :deep(h3:not([class])) {
  font-family: var(--vp-font-family-mono);
  font-size: 0.98rem;
  font-weight: 600;
  letter-spacing: -0.01em;
}

.ms-doc :deep(p:not([class])),
.ms-doc :deep(ul:not([class])),
.ms-doc :deep(ol:not([class])) {
  max-inline-size: 68ch;
}

.ms-doc :deep(div[class*="language-"]) {
  border-radius: 2px;
}

/* ── Mobile header & drawer (< 960px) ─────────────────────────────────── */
.ms-mobile-bar,
.ms-mobile-drawer {
  display: none;
}

@media (max-width: 960px) {
  .ms-rail,
  .ms-corner-gh {
    display: none;
  }

  .ms-mobile-bar {
    position: sticky;
    inset-block-start: var(--vp-layout-top-height, 3rem);
    z-index: 25;
    display: flex;
    align-items: center;
    justify-content: space-between;
    padding: 0.85rem 1.25rem;
    background: color-mix(in srgb, var(--glue-canvas) 94%, transparent);
    backdrop-filter: blur(8px);
    border-block-end: 1px solid var(--vp-c-divider);
  }

  .ms-mobile-right {
    display: flex;
    align-items: center;
    gap: 0.85rem;
  }

  .ms-gh {
    color: var(--vp-c-text-2);
    display: inline-flex;
  }

  .ms-menu-btn {
    border: 1px solid var(--vp-c-divider);
    background: transparent;
    color: var(--vp-c-text-1);
    font-family: var(--vp-font-family-mono);
    font-size: 0.74rem;
    padding: 0.3rem 0.65rem;
    cursor: pointer;
  }

  .ms-mobile-drawer {
    display: grid;
    grid-template-columns: repeat(2, minmax(0, 1fr));
    gap: 1.5rem;
    padding: 1.25rem;
    background: var(--glue-surface);
    border-block-end: 1px solid var(--vp-c-divider);
  }

  .ms-main {
    margin-inline-start: 0;
    padding-inline: 1.25rem;
    padding-block: 1.75rem 3.5rem;
  }
}
</style>
