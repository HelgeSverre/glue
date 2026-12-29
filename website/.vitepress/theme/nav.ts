export interface SlashNavItem {
  slug: string;
  label: string;
  href: string;
}

export interface MetaNavItem {
  label: string;
  href: string;
}

export const primaryNav: SlashNavItem[] = [
  { slug: "docs", label: "Docs", href: "/docs/getting-started/installation" },
  { slug: "features", label: "Features", href: "/features" },
  { slug: "models", label: "Models", href: "/models" },
  { slug: "runtimes", label: "Runtimes", href: "/runtimes" },
  { slug: "web", label: "Web Tools", href: "/web" },
  { slug: "sessions", label: "Sessions", href: "/sessions" },
  { slug: "why", label: "Why", href: "/why" },
];

export const metaNav: MetaNavItem[] = [
  { label: "web-ui", href: "/docs/using-glue/web-ui" },
  { label: "changelog", href: "/changelog" },
  { label: "api", href: "/api/" },
  { label: "brand", href: "/brand" },
  { label: "badges", href: "/badges" },
];

export function isNavActive(currentPath: string, href: string): boolean {
  const path = currentPath.replace(/\.html$/, "").replace(/\/$/, "") || "/";
  const target = href.replace(/\/$/, "") || "/";
  if (target === "/docs/getting-started/installation") {
    return path.startsWith("/docs");
  }
  if (target === "/api") {
    return path === "/api" || path.startsWith("/api/");
  }
  return path === target;
}
