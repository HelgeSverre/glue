<script setup lang="ts">
import { onMounted, ref } from "vue";

const STORAGE_KEY = "glue:splash-card-dismissed";
const visible = ref(false);

onMounted(() => {
  try {
    if (localStorage.getItem(STORAGE_KEY) !== "1") {
      visible.value = true;
    }
  } catch {
    visible.value = true;
  }
});

function dismiss() {
  visible.value = false;
  try {
    localStorage.setItem(STORAGE_KEY, "1");
  } catch {
    /* private mode */
  }
}
</script>

<template>
  <Transition name="sp-fade">
    <aside
      v-if="visible"
      class="sp-card"
      aria-label="Splash announcement"
    >
      <a
        href="https://splash.computer"
        class="sp-link"
        target="_blank"
        rel="noreferrer"
      >
        <span class="sp-head">
          <span class="sp-dot" aria-hidden="true" />
          <span class="sp-title">Meet Splash</span>
          <span class="sp-arrow" aria-hidden="true">↗</span>
        </span>
        <span class="sp-desc">Run coding agents side by side.</span>
      </a>
      <button
        type="button"
        class="sp-close"
        aria-label="Dismiss announcement"
        title="Dismiss"
        @click="dismiss"
      >
        ×
      </button>
    </aside>
  </Transition>
</template>

<style scoped>
.sp-card {
  position: fixed;
  inset-block-end: 1.25rem;
  inset-inline-end: 1.25rem;
  z-index: 40;
  display: flex;
  align-items: flex-start;
  gap: 0.5rem;
  max-inline-size: 268px;
  padding: 0.7rem 0.75rem 0.72rem 0.85rem;
  background: #0f0f13;
  border: 1px solid var(--glue-border-strong, #2a2a34);
  border-radius: 2px;
  box-shadow: 0 10px 28px rgba(0, 0, 0, 0.55);
}

.sp-link {
  display: flex;
  flex-direction: column;
  gap: 0.22rem;
  flex: 1 1 auto;
  min-inline-size: 0;
  text-decoration: none;
  color: inherit;
}

.sp-head {
  display: inline-flex;
  align-items: center;
  gap: 0.45rem;
  font-family: var(--vp-font-family-mono);
  font-size: 0.76rem;
  font-weight: 600;
  color: var(--vp-c-text-1, #ececf0);
}

.sp-dot {
  inline-size: 6px;
  block-size: 6px;
  background: var(--glue-accent, #facc15);
  flex-shrink: 0;
}

.sp-arrow {
  color: var(--vp-c-text-3, #6c6c7a);
  font-weight: 400;
  transition:
    color 120ms ease,
    transform 120ms ease;
}

.sp-link:hover .sp-title {
  color: var(--glue-accent, #facc15);
}

.sp-link:hover .sp-arrow {
  color: var(--glue-accent, #facc15);
  transform: translate(1px, -1px);
}

.sp-desc {
  font-size: 0.76rem;
  line-height: 1.4;
  color: var(--vp-c-text-2, #a0a0ae);
}

.sp-close {
  flex-shrink: 0;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  inline-size: 20px;
  block-size: 20px;
  margin-block-start: -2px;
  margin-inline-end: -3px;
  border: 0;
  background: transparent;
  color: var(--vp-c-text-3, #6c6c7a);
  font-family: var(--vp-font-family-mono);
  font-size: 0.95rem;
  line-height: 1;
  cursor: pointer;
  transition: color 120ms ease;
}

.sp-close:hover {
  color: var(--vp-c-text-1, #ececf0);
}

.sp-fade-enter-active,
.sp-fade-leave-active {
  transition:
    opacity 160ms ease,
    transform 160ms ease;
}

.sp-fade-enter-from,
.sp-fade-leave-to {
  opacity: 0;
  transform: translateY(6px);
}

@media (max-width: 640px) {
  .sp-card {
    inset-block-end: 0.75rem;
    inset-inline: 0.75rem;
    max-inline-size: none;
  }
}

@media (prefers-reduced-motion: reduce) {
  .sp-fade-enter-active,
  .sp-fade-leave-active {
    transition: none;
  }
}
</style>
