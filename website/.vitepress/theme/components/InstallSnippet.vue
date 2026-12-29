<script setup lang="ts">
import { ref } from "vue";

const command = "curl -fsSL https://getglue.dev/install.sh | sh";
const copied = ref(false);

async function copy() {
  try {
    await navigator.clipboard.writeText(command);
    copied.value = true;
    setTimeout(() => (copied.value = false), 1400);
  } catch {
    /* clipboard blocked — ignore */
  }
}
</script>

<template>
  <div class="is-wrap">
    <pre class="is-code"><span class="is-prompt" aria-hidden="true">$</span><code>{{ command }}</code></pre>
    <button
      class="is-copy"
      :class="{ 'is-copied': copied }"
      type="button"
      @click="copy"
      :aria-label="copied ? 'Copied' : 'Copy install command'"
    >
      {{ copied ? "copied" : "copy" }}
    </button>
  </div>
</template>

<style scoped>
.is-wrap {
  display: flex;
  align-items: stretch;
  border: 1px solid var(--vp-c-divider);
  border-radius: 6px;
  background: var(--glue-surface);
  color: var(--glue-term-fg);
  font-family: var(--vp-font-family-mono);
  overflow: hidden;
  margin: 0.75rem 0;
  transition: border-color 140ms ease;
}

.is-wrap:hover {
  border-color: var(--glue-border-strong);
}

.is-code {
  flex: 1;
  display: flex;
  align-items: center;
  gap: 0.6rem;
  margin: 0;
  padding: 0.75rem 1rem;
  background: transparent;
  color: inherit;
  font-size: 13px;
  line-height: 1.4;
  white-space: pre;
  overflow-x: auto;
}

.is-prompt {
  color: var(--glue-accent);
  user-select: none;
  flex-shrink: 0;
}

.is-copy {
  border: none;
  border-inline-start: 1px solid var(--vp-c-divider);
  background: transparent;
  color: var(--vp-c-text-3);
  padding: 0 0.95rem;
  font-family: var(--vp-font-family-mono);
  font-size: 12px;
  cursor: pointer;
  flex-shrink: 0;
  transition:
    color 120ms ease,
    background-color 120ms ease;
}

.is-copy:hover {
  color: var(--vp-c-text-1);
  background: var(--vp-c-bg-soft);
}

.is-copy.is-copied {
  color: var(--glue-success);
}
</style>
