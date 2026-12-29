---
title: Features
description: The shipping, experimental, and planned pieces of Glue — honestly labelled.
sidebar: false
aside: false
outline: false
pageClass: page-marketing
---

# Features

Every feature carries a status —
<FeatureStatus status="shipping" /> is in the binary today,
<FeatureStatus status="experimental" /> works with rough edges,
<FeatureStatus status="planned" /> is not yet shipped.

<section class="f-band">
<div class="f-label">Core</div>
<div class="f-grid">

<div class="f-item">
<div class="f-head"><h3>Agent loop</h3><FeatureStatus status="shipping" /></div>
<p>Streamed, interruptible ReAct loop with parallel tool execution and full local logging.</p>
</div>

<div class="f-item">
<div class="f-head"><h3>File editing</h3><FeatureStatus status="shipping" /></div>
<p>Targeted find-and-replace, multi-edit batches, and new files rendered inline as diffs.</p>
</div>

<div class="f-item">
<div class="f-head"><h3>Shell execution</h3><FeatureStatus status="shipping" /></div>
<p>Run commands through your <code>$SHELL</code> or inside an ephemeral container with streamed output.</p>
</div>

<div class="f-item">
<div class="f-head"><h3>Web tools</h3><FeatureStatus status="shipping" /></div>
<p>Search, HTML/PDF fetch with vision OCR, and Chrome over CDP (<FeatureStatus status="experimental" />). <a href="/web">Web →</a></p>
</div>

<div class="f-item">
<div class="f-head"><h3>Sessions &amp; replay</h3><FeatureStatus status="shipping" /></div>
<p>Append-only JSONL under <code>~/.glue/sessions/</code>, resumable from CLI or <code>glue web</code>, exportable via <code>/share</code>. <a href="/sessions">Sessions →</a></p>
</div>

<div class="f-item">
<div class="f-head"><h3>Models &amp; providers</h3><FeatureStatus status="shipping" /></div>
<p>Five native adapters, <code>provider/model</code> IDs, reasoning effort controls, and <code>adapter: openai</code> overrides. <a href="/models">Catalog →</a></p>
</div>

</div>
</section>

<section class="f-band">
<div class="f-label">Workspace &amp; context</div>
<div class="f-grid">

<div class="f-item">
<div class="f-head"><h3>Local Web UI</h3><FeatureStatus status="shipping" /></div>
<p>Browser workspace on port <code>4583</code> backed by the same harness, sessions, diffs, and auth. <a href="/docs/using-glue/web-ui">Web UI →</a></p>
</div>

<div class="f-item">
<div class="f-head"><h3>Context management</h3><FeatureStatus status="shipping" /></div>
<p>Live <code>/context</code> breakdown, automatic &amp; manual <code>/compact</code>, and lazy <code>tool_search</code> / <code>call_tool</code> lookup.</p>
</div>

<div class="f-item">
<div class="f-head"><h3>File checkpoints</h3><FeatureStatus status="shipping" /></div>
<p>Pre-turn snapshots let you roll back workspace edits with <code>/rewind</code> without touching git.</p>
</div>

<div class="f-item">
<div class="f-head"><h3>Multimodal images</h3><FeatureStatus status="shipping" /></div>
<p>Paste or <code>@</code>-attach PNG/JPEG/WebP/GIF images; stored in <code>attachments/</code> and inlined in <code>/share</code> HTML.</p>
</div>

<div class="f-item">
<div class="f-head"><h3>Subagents</h3><FeatureStatus status="shipping" /></div>
<p>Delegate read-only investigations to single or parallel child agents with isolated context.</p>
</div>

<div class="f-item">
<div class="f-head"><h3>Skills</h3><FeatureStatus status="shipping" /></div>
<p>Discover and invoke <code>agentskills.io</code> definitions via <code>/skills</code> with compact prompt indexes.</p>
</div>

</div>
</section>

<section class="f-band">
<div class="f-label">Runtimes &amp; protocols</div>
<div class="f-grid">

<div class="f-item">
<div class="f-head"><h3>Host runtime</h3><FeatureStatus status="shipping" /></div>
<p>Default path — runs directly in your shell with zero container overhead.</p>
</div>

<div class="f-item">
<div class="f-head"><h3>Docker sandbox</h3><FeatureStatus status="shipping" /></div>
<p>Ephemeral containers with workspace mounted in. Sandbox polish is <FeatureStatus status="experimental" />.</p>
</div>

<div class="f-item">
<div class="f-head"><h3>Cloud runtimes</h3><FeatureStatus status="shipping" /></div>
<p>Daytona, Sprites, and Modal adapters with patch capture via <code>glue session apply</code>. <a href="/runtimes">Runtimes →</a></p>
</div>

<div class="f-item">
<div class="f-head"><h3>MCP integration</h3><FeatureStatus status="shipping" /></div>
<p>stdio, Streamable HTTP/SSE, and WebSocket transports with Bearer and OAuth 2.1 auth.</p>
</div>

<div class="f-item">
<div class="f-head"><h3>ACP editor server</h3><FeatureStatus status="shipping" /></div>
<p>Serve Glue over stdio or WebSocket for ACP editors; pass <code>--persist</code> to save runs. <a href="/docs/advanced/acp-server">ACP →</a></p>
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

.f-head {
  display: flex;
  align-items: center;
  gap: 0.55rem;
  flex-wrap: wrap;
  margin-block-end: 0.35rem;
}

.f-head h3 {
  margin: 0;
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
