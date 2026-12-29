<script setup lang="ts">
import { useRoute } from "vitepress";
import { isNavActive, metaNav } from "../nav";

const route = useRoute();
const glueVersion = __GLUE_VERSION__;

function active(href: string): boolean {
  return isNavActive(route.path, href);
}
</script>

<template>
  <div class="glue-rail-foot">
    <ul class="glue-meta-list">
      <li v-for="item in metaNav" :key="item.href">
        <a
          :href="item.href"
          class="glue-meta-link"
          :class="{ active: active(item.href) }"
          :aria-current="active(item.href) ? 'page' : undefined"
        >
          {{ item.label }}
        </a>
      </li>
    </ul>

    <a href="/changelog" class="glue-version">{{ glueVersion }}</a>
  </div>
</template>

<style scoped>
.glue-rail-foot {
  border-block-start: 1px solid var(--vp-c-divider);
  padding-block-start: 0.9rem;
  display: flex;
  flex-direction: column;
  gap: 0.85rem;
}

.glue-meta-list {
  list-style: none;
  margin: 0;
  padding: 0;
  display: flex;
  flex-direction: column;
  gap: 0.2rem;
}

.glue-meta-link {
  display: block;
  padding: 0.16rem 0.55rem;
  font-family: var(--vp-font-family-mono);
  font-size: 0.72rem;
  line-height: 1.45;
  color: var(--vp-c-text-3);
  text-decoration: none;
  transition: color 110ms ease;
}

.glue-meta-link:hover {
  color: var(--vp-c-text-2);
}

.glue-meta-link.active {
  color: var(--vp-c-text-1);
}

.glue-version {
  display: inline-block;
  padding-inline: 0.55rem;
  font-family: var(--vp-font-family-mono);
  font-size: 0.68rem;
  color: var(--vp-c-text-3);
  opacity: 0.75;
  text-decoration: none;
  transition:
    color 110ms ease,
    opacity 110ms ease;
}

.glue-version:hover {
  color: var(--vp-c-text-1);
  opacity: 1;
}
</style>
