<script setup lang="ts">
import { computed, ref, watch } from "vue";
import { useData, useRoute } from "vitepress";
import SlashRailNav from "./SlashRailNav.vue";
import SlashRailFoot from "./SlashRailFoot.vue";
import { isNavActive, metaNav } from "../nav";

const { frontmatter } = useData();
const route = useRoute();
const menuOpen = ref(false);

const isCustomPage = computed(
  () =>
    frontmatter.value.pageClass === "page-home" ||
    frontmatter.value.layout === "page",
);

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
        <img src="/brand/symbol-yellow.svg" alt="" width="18" height="18" />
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
          {{ menuOpen ? "close" : "/menu" }}
        </button>
      </div>
    </header>

    <nav
      v-if="menuOpen"
      id="ms-mobile-drawer"
      class="ms-mobile-drawer"
      aria-label="Site navigation"
    >
      <SlashRailNav />
      <ul class="ms-mobile-meta">
        <li v-for="item in metaNav" :key="item.href">
          <a
            :href="item.href"
            class="ms-mobile-meta-link"
            :class="{ active: isNavActive(route.path, item.href) }"
          >
            {{ item.label }}
          </a>
        </li>
      </ul>
    </nav>

    <!-- Desktop fixed slash-command rail (>= 960px) -->
    <aside class="ms-rail" aria-label="Site navigation">
      <div class="ms-rail-top">
        <div class="ms-brand-row">
          <a href="/" class="ms-brand" aria-label="Glue home">
            <img src="/brand/symbol-yellow.svg" alt="" width="18" height="18" />
            <span>glue</span>
          </a>
        </div>

        <nav class="ms-rail-nav" aria-label="Primary">
          <SlashRailNav />
        </nav>
      </div>

      <SlashRailFoot />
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

/* ── Desktop slash-command rail ───────────────────────────────────────── */
.ms-rail {
  position: fixed;
  inset-block: var(--vp-layout-top-height, 3rem) 0;
  inset-inline-start: 0;
  inline-size: var(--glue-rail-width, 240px);
  padding: 0 0.9rem 1.35rem 1.15rem;
  display: flex;
  flex-direction: column;
  justify-content: space-between;
  gap: 2rem;
  overflow-y: auto;
  z-index: 20;
  background: #0a0a0d;
  border-inline-end: 1px solid var(--vp-c-divider);
}

.ms-rail-top {
  display: flex;
  flex-direction: column;
  gap: 0.75rem;
}

.ms-brand-row {
  block-size: var(--vp-nav-height, 56px);
  display: flex;
  align-items: center;
}

.ms-brand {
  display: inline-flex;
  align-items: center;
  gap: 0.55rem;
  padding-inline-start: 0.45rem;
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

.ms-corner-gh {
  position: fixed;
  inset-block-start: calc(var(--vp-layout-top-height, 3rem) + 1rem);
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
  margin-inline-start: var(--glue-rail-width, 240px);
  padding-inline: clamp(1.5rem, 4vw, 3.5rem);
  padding-block: 1.75rem 5rem;
}

.ms-inner {
  max-inline-size: 1080px;
}

/* Editorial typography for markdown custom pages (/features, /brand, /badges...) */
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

@media (max-width: 959px) {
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
    block-size: var(--vp-nav-height, 56px);
    padding-inline: 1.25rem;
    background: color-mix(in srgb, var(--glue-canvas) 94%, transparent);
    backdrop-filter: blur(8px);
    border-block-end: 1px solid var(--vp-c-divider);
  }

  .ms-mobile-bar .ms-brand {
    padding-inline-start: 0;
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
    gap: 1.25rem;
    padding: 1rem 1.25rem;
    background: #0a0a0d;
    border-block-end: 1px solid var(--vp-c-divider);
  }

  .ms-mobile-meta {
    list-style: none;
    margin: 0;
    padding: 0;
    display: flex;
    flex-direction: column;
    gap: 0.25rem;
  }

  .ms-mobile-meta-link {
    display: block;
    padding: 0.2rem 0.55rem;
    font-family: var(--vp-font-family-mono);
    font-size: 0.74rem;
    color: var(--vp-c-text-3);
    text-decoration: none;
  }

  .ms-mobile-meta-link.active,
  .ms-mobile-meta-link:hover {
    color: var(--vp-c-text-1);
  }

  .ms-main {
    margin-inline-start: 0;
    padding-inline: 1.25rem;
    padding-block: 1.75rem 3.5rem;
  }
}
</style>
