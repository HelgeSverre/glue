import type { Theme } from "vitepress";
import DefaultTheme from "vitepress/theme";
import "./custom.css";

import Layout from "./components/Layout.vue";
import TerminalDemo from "./components/TerminalDemo.vue";
import ModelTable from "./components/ModelTable.vue";
import RuntimeMatrix from "./components/RuntimeMatrix.vue";
import FeatureStatus from "./components/FeatureStatus.vue";
import ConfigSnippet from "./components/ConfigSnippet.vue";
import InstallSnippet from "./components/InstallSnippet.vue";
import Home from "./components/Home.vue";
import RuntimesPage from "./components/pages/RuntimesPage.vue";
import WebToolsPage from "./components/pages/WebToolsPage.vue";
import ModelsPage from "./components/pages/ModelsPage.vue";
import SessionsPage from "./components/pages/SessionsPage.vue";
import BadgesPage from "./components/pages/BadgesPage.vue";

const theme: Theme = {
  extends: DefaultTheme,
  Layout,
  enhanceApp({ app }) {
    app.component("TerminalDemo", TerminalDemo);
    app.component("ModelTable", ModelTable);
    app.component("RuntimeMatrix", RuntimeMatrix);
    app.component("FeatureStatus", FeatureStatus);
    app.component("ConfigSnippet", ConfigSnippet);
    app.component("InstallSnippet", InstallSnippet);
    app.component("Home", Home);
    app.component("RuntimesPage", RuntimesPage);
    app.component("WebToolsPage", WebToolsPage);
    app.component("ModelsPage", ModelsPage);
    app.component("SessionsPage", SessionsPage);
    app.component("BadgesPage", BadgesPage);
  },
};

export default theme;
