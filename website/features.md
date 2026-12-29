---
title: Features
description: What ships in the Glue binary — terminal UI, local Web UI, web tools, runtimes, MCP, skills, and ACP.
sidebar: false
aside: false
outline: false
pageClass: page-marketing
---

# Features

One compiled binary, no cloud account required. Everything below ships today
across macOS, Linux, and Windows.

<section class="f-band">
<div class="f-label">Core</div>
<div class="f-grid">

<div class="f-item">
<h3>Agent loop</h3>
<p>Streamed, interruptible ReAct loop with parallel tool execution and full local logging.</p>
</div>

<div class="f-item">
<h3>File editing</h3>
<p>Targeted find-and-replace, atomic multi-edit batches, and new files rendered inline as unified diffs.</p>
</div>

<div class="f-item">
<h3>Shell execution</h3>
<p>Run commands through your <code>$SHELL</code> or inside an isolated container with streamed output and background jobs.</p>
</div>

<div class="f-item">
<h3>Web tools</h3>
<p>Search, HTML/PDF fetch with vision OCR, and real Chrome automation over CDP across seven backends. <a href="/web">Web tools →</a></p>
</div>

<div class="f-item">
<h3>Sessions &amp; replay</h3>
<p>Append-only JSONL under <code>~/.glue/sessions/</code>, resumable from CLI or <code>glue web</code>, exportable via <code>/share</code>. <a href="/sessions">Sessions →</a></p>
</div>

<div class="f-item">
<h3>Models &amp; providers</h3>
<p>Five native adapters, <code>provider/model</code> IDs, reasoning effort controls, and <code>adapter: openai</code> overrides. <a href="/models">Catalog →</a></p>
</div>

</div>
</section>

<section class="f-band">
<div class="f-label">Workspace &amp; context</div>
<div class="f-grid">

<div class="f-item">
<h3>Local Web UI</h3>
<p>Browser workspace on port <code>4583</code> backed by the same harness, sessions, diffs, and provider auth. <a href="/docs/using-glue/web-ui">Web UI →</a></p>
</div>

<div class="f-item">
<h3>Context management</h3>
<p>Live <code>/context</code> breakdown, automatic and manual <code>/compact</code>, and lazy <code>tool_search</code> / <code>call_tool</code> lookup.</p>
</div>

<div class="f-item">
<h3>File checkpoints</h3>
<p>Pre-turn snapshots let you roll back workspace edits with <code>/rewind</code> without touching git history.</p>
</div>

<div class="f-item">
<h3>Multimodal images</h3>
<p>Paste or <code>@</code>-attach PNG, JPEG, WebP, or GIF images; stored in <code>attachments/</code> and inlined in <code>/share</code> HTML.</p>
</div>

<div class="f-item">
<h3>Subagents</h3>
<p>Delegate read-only investigations to single or parallel child agents with isolated context.</p>
</div>

<div class="f-item">
<h3>Skills</h3>
<p>Discover and invoke <code>agentskills.io</code> definitions via <code>/skills</code> with compact prompt indexes.</p>
</div>

</div>
</section>

<section class="f-band">
<div class="f-label">Runtimes &amp; protocols</div>
<div class="f-grid">

<div class="f-item">
<h3>Host runtime</h3>
<p>Default path — runs directly in your shell with zero container overhead.</p>
</div>

<div class="f-item">
<h3>Docker sandbox</h3>
<p>Ephemeral containers with your workspace mounted at <code>/workspace</code> and automatic teardown on exit.</p>
</div>

<div class="f-item">
<h3>Cloud runtimes</h3>
<p>Daytona, Sprites, and Modal adapters with local patch capture via <code>glue session apply</code>. <a href="/runtimes">Runtimes →</a></p>
</div>

<div class="f-item">
<h3>MCP integration</h3>
<p>Connect stdio, Streamable HTTP/SSE, and WebSocket MCP servers with Bearer and OAuth 2.1 authentication.</p>
</div>

<div class="f-item">
<h3>ACP editor server</h3>
<p>Serve Glue over stdio or WebSocket for ACP editors; pass <code>--persist</code> to save runs locally. <a href="/docs/advanced/acp-server">ACP →</a></p>
</div>

</div>
</section>

<style scoped>
.f-band {
  display: grid;
  grid-template-columns: 200px minmax(0, 1fr);
  gap: 2rem;
  padding-block: 2.75rem;
  border-block-start: 1px solid var(--vp-c-divider);
  margin-block-start: 2.25rem;
}

.f-band + .f-band {
  margin-block-start: 0;
}

@media (max-width: 760px) {
  .f-band {
    grid-template-columns: 1fr;
    gap: 1.25rem;
    padding-block: 2rem;
  }
}

.f-label {
  font-family: var(--vp-font-family-mono);
  font-size: 0.82rem;
  color: var(--vp-c-text-1);
  padding-block-start: 0.15rem;
}

.f-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 1.85rem 2.25rem;
}

@media (max-width: 620px) {
  .f-grid {
    grid-template-columns: 1fr;
    gap: 1.35rem;
  }
}

.f-item h3 {
  margin: 0 0 0.35rem;
  padding: 0;
  border: none;
  font-family: var(--vp-font-family-base);
  font-size: 0.94rem;
  font-weight: 600;
  color: var(--vp-c-text-1);
}

.f-item p {
  margin: 0;
  font-size: 0.88rem;
  line-height: 1.55;
  color: var(--vp-c-text-2);
  max-inline-size: none;
}

.f-item p :deep(a) {
  color: var(--vp-c-text-1);
  text-decoration: underline;
  text-underline-offset: 0.24em;
  text-decoration-color: var(--glue-border-strong);
}

.f-item p :deep(a:hover) {
  text-decoration-color: var(--glue-accent);
}
</style>
