<script setup lang="ts">
defineProps<{
  status: "shipping" | "experimental" | "planned";
  label?: string;
}>();
</script>

<template>
  <span class="fs-pill" :data-status="status" :title="`Status: ${status}`">
    <span class="fs-dot" aria-hidden="true" />
    <span class="fs-label">{{ label ?? status }}</span>
  </span>
</template>

<style scoped>
.fs-pill {
  display: inline-flex;
  align-items: center;
  gap: 0.35rem;
  padding: 0.08rem 0.42rem;
  border-radius: 2px;
  font-family: var(--vp-font-family-mono);
  font-size: 0.7rem;
  font-weight: 500;
  line-height: 1.4;
  border: 1px solid var(--vp-c-divider);
  background: var(--glue-surface);
  color: var(--vp-c-text-2);
  vertical-align: baseline;
  text-transform: lowercase;
}

.fs-dot {
  inline-size: 5px;
  block-size: 5px;
  border-radius: 50%;
  background: currentColor;
}

.fs-pill[data-status="shipping"] {
  color: var(--glue-success);
  border-color: color-mix(in srgb, var(--glue-success) 26%, var(--vp-c-divider));
}

.fs-pill[data-status="experimental"] {
  color: var(--glue-accent);
  border-color: color-mix(in srgb, var(--glue-accent) 28%, var(--vp-c-divider));
}

.fs-pill[data-status="planned"] {
  color: var(--vp-c-text-3);
}
</style>
