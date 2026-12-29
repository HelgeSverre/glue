<script setup lang="ts">
import { useRoute } from "vitepress";
import { isNavActive, primaryNav } from "../nav";

const route = useRoute();

function active(href: string): boolean {
  return isNavActive(route.path, href);
}
</script>

<template>
  <ul class="glue-slash-list">
    <li v-for="item in primaryNav" :key="item.href">
      <a
        :href="item.href"
        class="glue-cmd-link"
        :class="{ active: active(item.href) }"
        :aria-current="active(item.href) ? 'page' : undefined"
      >
        <span class="glue-cmd-arrow" aria-hidden="true">▸</span>
        <span><span class="glue-cmd-slash">/</span>{{ item.slug }}</span>
      </a>
    </li>
  </ul>
</template>

<style scoped>
.glue-slash-list {
  list-style: none;
  margin: 0;
  padding: 0;
  display: flex;
  flex-direction: column;
  gap: 2px;
}

.glue-cmd-link {
  display: flex;
  align-items: center;
  gap: 0.5rem;
  padding: 0.4rem 0.55rem;
  font-family: var(--vp-font-family-mono);
  font-size: 0.8rem;
  line-height: 1.45;
  color: var(--vp-c-text-3);
  text-decoration: none;
  transition:
    color 110ms ease,
    background-color 110ms ease;
}

.glue-cmd-link:hover {
  color: var(--vp-c-text-2);
  background: rgba(255, 255, 255, 0.02);
}

.glue-cmd-link.active {
  color: var(--vp-c-text-1);
  background: #14141a;
}

.glue-cmd-arrow {
  inline-size: 0.65rem;
  font-size: 0.72rem;
  color: transparent;
  flex-shrink: 0;
}

.glue-cmd-link.active .glue-cmd-arrow {
  color: var(--glue-accent);
}

.glue-cmd-slash {
  color: var(--vp-c-text-3);
}

.glue-cmd-link.active .glue-cmd-slash {
  color: var(--vp-c-text-2);
}
</style>
