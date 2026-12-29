<script setup lang="ts">
import { computed } from "vue";
import { useData } from "vitepress";
import DefaultTheme from "vitepress/theme";
import MarketingShell from "./MarketingShell.vue";
import SlashRailFoot from "./SlashRailFoot.vue";
import SplashAnnouncement from "./SplashAnnouncement.vue";

const { frontmatter } = useData();

const isMarketing = computed(() => {
  const cls = frontmatter.value.pageClass;
  return cls === "page-home" || cls === "page-marketing";
});
</script>

<template>
  <template v-if="isMarketing">
    <MarketingShell>
      <Content />
    </MarketingShell>
    <SplashAnnouncement />
  </template>
  <DefaultTheme.Layout v-else>
    <template #sidebar-nav-after>
      <div class="glue-doc-slash-foot">
        <SlashRailFoot />
      </div>
    </template>
    <template #layout-bottom>
      <SplashAnnouncement />
    </template>
  </DefaultTheme.Layout>
</template>
