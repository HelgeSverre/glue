---
pageClass: page-marketing
title: Brand
description: Glue marks, lockups, color, typography, and usage notes.
sidebar: false
aside: false
outline: false
---

<script setup>
import { ref } from 'vue'

const copiedHex = ref(null)
const swatches = [
  { role: 'Accent', hex: '#FACC15', darkText: true },
  { role: 'Canvas', hex: '#09090B', darkText: false },
  { role: 'Surface', hex: '#0F0F13', darkText: false },
  { role: 'Border', hex: '#1D1D24', darkText: false },
  { role: 'Text', hex: '#ECECF0', darkText: true },
  { role: 'Muted', hex: '#9A9AA8', darkText: true },
  { role: 'Success', hex: '#4ADE80', darkText: true },
  { role: 'Error', hex: '#F87171', darkText: true },
]

async function copyHex(hex) {
  try {
    await navigator.clipboard.writeText(hex)
    copiedHex.value = hex
    setTimeout(() => { if (copiedHex.value === hex) copiedHex.value = null }, 1200)
  } catch {}
}
</script>

# Brand

Glue's visual identity stays out of the product's way. In prose, write **Glue**
(never all-caps). The CLI binary, wordmark, and logo lockup always render
lowercase **`glue`** in **JetBrains Mono** paired with the yellow drop mark.

## Logo lockups

Use the combined yellow drop mark + lowercase `glue` wordmark (`JetBrains Mono`,
semibold `600` in UI headers, bold `700` in display SVGs, `-0.01em` tracking)
consistently across marketing pages, docs, and apps.

<div class="b-grid">
  <figure class="b-tile b-dark">
    <img src="/brand/logo-dark-bg.svg" alt="Glue logo lockup for dark backgrounds" width="168" height="38" />
    <figcaption><a href="/brand/logo-dark-bg.svg">logo-dark-bg.svg</a></figcaption>
  </figure>
  <figure class="b-tile b-light">
    <img src="/brand/logo-light-bg.svg" alt="Glue logo lockup for light backgrounds" width="168" height="38" />
    <figcaption><a href="/brand/logo-light-bg.svg">logo-light-bg.svg</a></figcaption>
  </figure>
  <figure class="b-tile b-dark">
    <img src="/brand/logo-yellow.svg" alt="Glue logo lockup yellow" width="168" height="38" />
    <figcaption><a href="/brand/logo-yellow.svg">logo-yellow.svg</a></figcaption>
  </figure>
</div>

## Symbols & wordmarks

<div class="b-grid">
  <figure class="b-tile b-dark">
    <img src="/brand/symbol-yellow.svg" alt="Glue symbol yellow" width="64" height="64" />
    <figcaption><a href="/brand/symbol-yellow.svg">symbol-yellow.svg</a></figcaption>
  </figure>
  <figure class="b-tile b-light">
    <img src="/brand/symbol-dark.svg" alt="Glue symbol dark" width="64" height="64" />
    <figcaption><a href="/brand/symbol-dark.svg">symbol-dark.svg</a></figcaption>
  </figure>
  <figure class="b-tile b-dark">
    <img src="/brand/symbol-white.svg" alt="Glue symbol white" width="64" height="64" />
    <figcaption><a href="/brand/symbol-white.svg">symbol-white.svg</a></figcaption>
  </figure>
  <figure class="b-tile b-dark">
    <img src="/brand/wordmark-yellow.svg" alt="Glue wordmark yellow" height="32" />
    <figcaption><a href="/brand/wordmark-yellow.svg">wordmark-yellow.svg</a></figcaption>
  </figure>
  <figure class="b-tile b-light">
    <img src="/brand/wordmark-dark.svg" alt="Glue wordmark dark" height="32" />
    <figcaption><a href="/brand/wordmark-dark.svg">wordmark-dark.svg</a></figcaption>
  </figure>
  <figure class="b-tile b-dark">
    <img src="/brand/wordmark-white.svg" alt="Glue wordmark white" height="32" />
    <figcaption><a href="/brand/wordmark-white.svg">wordmark-white.svg</a></figcaption>
  </figure>
</div>

## Palette

Yellow is an **accent**, not decoration — reserved for focus states, marks, and
primary actions. Click any swatch to copy its hex value.

<div class="swatch-grid">
  <button
    v-for="s in swatches"
    :key="s.hex"
    type="button"
    class="swatch"
    @click="copyHex(s.hex)"
  >
    <span class="swatch-chip" :style="{ background: s.hex }" />
    <span class="swatch-meta">
      <strong>{{ s.role }}</strong>
      <code>{{ copiedHex === s.hex ? 'copied ✓' : s.hex }}</code>
    </span>
  </button>
</div>

## Typography & voice

- **JetBrains Mono** — logo wordmark (`glue`), display headlines, slash navigation, code, and terminal blocks.
- **Inter** — readable body copy and prose documentation.
- Say what Glue does; prefer commands and examples over hype. Avoid decorative left accent stripes.

<!--@include: ./generated/brand-tokens.md-->

<style scoped>
.b-grid {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  border-inline-start: 1px solid var(--vp-c-divider);
  border-block-start: 1px solid var(--vp-c-divider);
  margin: 1.5rem 0;
}

@media (max-width: 720px) {
  .b-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); }
}

.b-tile {
  margin: 0;
  border-inline-end: 1px solid var(--vp-c-divider);
  border-block-end: 1px solid var(--vp-c-divider);
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: space-between;
  padding: 2rem 1rem 0.85rem;
  gap: 1.5rem;
}

.b-dark { background: #0f0f13; }
.b-light { background: #f4f4f6; }

.b-tile img {
  display: block;
  max-width: 100%;
  height: auto;
}

.b-tile figcaption {
  font-family: var(--vp-font-family-mono);
  font-size: 0.7rem;
}

.b-light figcaption a { color: #18181b; }

.swatch-grid {
  display: grid;
  grid-template-columns: repeat(4, minmax(0, 1fr));
  border-inline-start: 1px solid var(--vp-c-divider);
  border-block-start: 1px solid var(--vp-c-divider);
  margin: 1.5rem 0;
}

@media (max-width: 720px) {
  .swatch-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); }
}

.swatch {
  display: flex;
  flex-direction: column;
  border: none;
  border-inline-end: 1px solid var(--vp-c-divider);
  border-block-end: 1px solid var(--vp-c-divider);
  background: #0f0f13;
  padding: 0;
  cursor: pointer;
  text-align: left;
}

.swatch-chip {
  display: block;
  inline-size: 100%;
  block-size: 56px;
  border-block-end: 1px solid var(--vp-c-divider);
}

.swatch-meta {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  padding: 0.65rem 0.75rem;
  gap: 0.5rem;
}

.swatch-meta strong {
  font-size: 0.8rem;
  font-weight: 500;
  color: var(--vp-c-text-1);
}

.swatch-meta code {
  font-family: var(--vp-font-family-mono);
  font-size: 0.72rem;
  color: var(--vp-c-text-3);
  background: transparent;
  padding: 0;
}
</style>
