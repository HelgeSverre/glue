<script setup lang="ts">
import { computed } from "vue";
import { useData } from "vitepress";
import DefaultTheme from "vitepress/theme";
import MarketingShell from "./MarketingShell.vue";
import SlashRailNav from "./SlashRailNav.vue";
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
    <SplashAnnouncement />
    <MarketingShell>
      <Content />
    </MarketingShell>
  </template>
  <DefaultTheme.Layout v-else>
    <template #layout-top>
      <SplashAnnouncement />
    </template>
    <template #sidebar-nav-before>
      <div class="glue-doc-slash-head">
        <SlashRailNav />
      </div>
    </template>
    <template #sidebar-nav-after>
      <div class="glue-doc-slash-foot">
        <SlashRailFoot />
      </div>
    </template>
  </DefaultTheme.Layout>
</template>
