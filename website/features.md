---
title: Features
description: The shipping, experimental, and planned pieces of Glue — honestly labelled.
sidebar: false
aside: false
outline: false
pageClass: page-marketing
---

<div class="features-hero">

# Features

Every feature carries a status —
<FeatureStatus status="shipping" /> is in the binary today,
<FeatureStatus status="experimental" /> works but rough,
<FeatureStatus status="planned" /> not yet shipped.

</div>

## The important parts

These are the pieces that define Glue: a terminal agent that edits code, runs commands, keeps local sessions, and can operate the web.

<div class="feature-grid">

<article class="feature-card">
<div class="fc-icon">›</div>
<div class="fc-head">
<h3>Agent loop</h3>
<FeatureStatus status="shipping" />
</div>
<p>The core ReAct loop — prompt, reason, tool, result, next step. Streamed, interruptible, and fully logged.</p>
</article>

<article class="feature-card">
<div class="fc-icon">✎</div>
<div class="fc-head">
<h3>File editing</h3>
<FeatureStatus status="shipping" />
</div>
<p>Targeted patches, multi-file edits, new files. Every change lands in the transcript as a diff summary.</p>
</article>

<article class="feature-card">
<div class="fc-icon">⏵</div>
<div class="fc-head">
<h3>Command execution</h3>
<FeatureStatus status="shipping" />
</div>
<p>Run shell commands through your <code>$SHELL</code>. Output is captured, streamed back, and written to the session log.</p>
</article>

<article class="feature-card">
<div class="fc-icon">◐</div>
<div class="fc-head">
<h3>Web tools</h3>
<FeatureStatus status="shipping" />
</div>
<p>Fetch, search, extract, PDF OCR, browser automation. The CDP backend is <FeatureStatus status="experimental" />. <a href="/web">Web →</a></p>
</article>

<article class="feature-card">
<div class="fc-icon">⌘</div>
<div class="fc-head">
<h3>Sessions &amp; replay</h3>
<FeatureStatus status="shipping" />
</div>
<p>Append-only JSONL logs under <code>~/.glue/sessions/</code>. Resumable across runs, browsable and replayable in <code>glue web</code>, and exportable to HTML or Markdown via <code>/share</code>. <a href="/sessions">How it works →</a></p>
</article>

</div>

## Also ships with

Everything else you need to wire Glue into your setup.

<div class="feature-grid">

<article class="feature-card">
<div class="fc-icon">◆</div>
<div class="fc-head">
<h3>Models &amp; providers</h3>
<FeatureStatus status="shipping" />
</div>
<p>Curated catalog. <code>provider/model</code> IDs. <code>adapter: openai</code> for any compatible endpoint. Credentials stay out of project config. <a href="/models">Catalog →</a></p>
</article>

<article class="feature-card">
<div class="fc-icon">⌂</div>
<div class="fc-head">
<h3>Host runtime</h3>
<FeatureStatus status="shipping" />
</div>
<p>Commands run in your shell on your machine — fastest path, uses the tools you already have installed.</p>
</article>

<article class="feature-card">
<div class="fc-icon">⊟</div>
<div class="fc-head">
<h3>Docker sandbox</h3>
<FeatureStatus status="shipping" />
</div>
<p>Ephemeral containers for risky work. Workspace mounted in, container torn down with the session. Sandbox polish is <FeatureStatus status="experimental" />.</p>
</article>

<article class="feature-card">
<div class="fc-icon">☁</div>
<div class="fc-head">
<h3>Cloud runtimes</h3>
<FeatureStatus status="shipping" />
</div>
<p>Offload commands to a remote sandbox. Daytona, Sprites, and Modal are available today via the same <code>RuntimeFactory</code> adapter pattern. <a href="/runtimes">Runtimes →</a></p>
</article>

<article class="feature-card">
<div class="fc-icon">⇶</div>
<div class="fc-head">
<h3>Subagents</h3>
<FeatureStatus status="shipping" />
</div>
<p>Delegate a sub-task to a separate agent with its own context and tool set. Useful for parallel search or independent investigations.</p>
</article>

<article class="feature-card">
<div class="fc-icon">◇</div>
<div class="fc-head">
<h3>Skills</h3>
<FeatureStatus status="shipping" />
</div>
<p>Discoverable, runnable skill definitions the agent can invoke as first-class tools.</p>
</article>

<article class="feature-card">
<div class="fc-icon">⌁</div>
<div class="fc-head">
<h3>MCP integration</h3>
<FeatureStatus status="shipping" />
</div>
<p>Talk to any MCP server as a tool source. stdio, HTTP+SSE, and WebSocket transports. Bearer and OAuth 2.1 auth, namespaced tools, live status in the TUI.</p>
</article>

<article class="feature-card">
<div class="fc-icon">◫</div>
<div class="fc-head">
<h3>Local Web UI</h3>
<FeatureStatus status="shipping" />
</div>
<p>Run <code>glue web</code> to open a local browser workspace on port <code>4583</code> backed by the exact same harness — browse and replay sessions, review diffs, attach images, and manage providers.</p>
</article>

<article class="feature-card">
<div class="fc-icon">⇄</div>
<div class="fc-head">
<h3>ACP editor server</h3>
<FeatureStatus status="shipping" />
</div>
<p>Run <code>glue acp</code> to expose Glue over the Agent Client Protocol via stdio or WebSocket for ACP-capable editors. Add <code>--persist</code> to save editor runs to <code>~/.glue/sessions/</code>. <a href="/docs/advanced/acp-server">ACP guide →</a></p>
</article>

<article class="feature-card">
<div class="fc-icon">◒</div>
<div class="fc-head">
<h3>Context management</h3>
<FeatureStatus status="shipping" />
</div>
<p>Inspect live token budgets with <code>/context</code>, compact long threads on demand or automatically with <code>/compact</code>, and keep schemas lean with lazy <code>tool_search</code> / <code>call_tool</code> lookup.</p>
</article>

<article class="feature-card">
<div class="fc-icon">↺</div>
<div class="fc-head">
<h3>File checkpoints</h3>
<FeatureStatus status="shipping" />
</div>
<p>Every turn snapshots files before edits land. List checkpoints or roll back recent workspace edits cleanly with <code>/rewind</code> without touching git history.</p>
</article>

<article class="feature-card">
<div class="fc-icon">◲</div>
<div class="fc-head">
<h3>Multimodal image attachments</h3>
<FeatureStatus status="shipping" />
</div>
<p>Paste screenshots or attach PNG, JPEG, WebP, or GIF images from the TUI (<code>/paste</code> / <code>@image</code>), <code>glue web</code>, or ACP. Stored content-addressed per session and inlined in <code>/share</code> HTML exports.</p>
</article>

</div>

<style scoped>
.features-hero {
max-width: 700px;
margin: 0 0 3rem;
}

.features-hero h1 {
font-size: clamp(2.5rem, 5vw, 3.5rem);
line-height: 1.05;
letter-spacing: -0.025em;
margin: 0 0 1.25rem;
font-weight: 600;
}

.features-hero p {
font-size: 1.05rem;
line-height: 1.55;
color: var(--vp-c-text-2);
margin: 0;
max-width: none;
}

.feature-grid {
display: grid;
grid-template-columns: repeat(auto-fill, minmax(300px, 1fr));
gap: 1rem;
margin: 2rem 0 3rem;
}

h2 {
font-size: clamp(1.4rem, 2.5vw, 1.8rem);
line-height: 1.15;
letter-spacing: -0.02em;
font-weight: 600;
margin: 3rem 0 0;
border: none;
padding: 0;
color: var(--vp-c-text-1);
}

h2:first-of-type {
margin-top: 0;
}

h2 + p {
max-width: 680px;
color: var(--vp-c-text-2);
font-size: 1.05rem;
line-height: 1.55;
margin: 0.75rem 0 0;
}

.feature-card {
border: 1px solid var(--vp-c-divider);
border-radius: 10px;
padding: 1.5rem 1.5rem 1.35rem;
background: var(--vp-c-bg-soft, #16171A);
transition: border-color 150ms ease, transform 150ms ease, background 150ms ease;
min-height: 168px;
display: grid;
grid-template-rows: auto auto 1fr;
gap: 0.6rem;
}

.feature-card:hover {
border-color: color-mix(in srgb, var(--glue-accent) 35%, var(--vp-c-divider));
transform: translateY(-1px);
}

.fc-icon {
font-family: var(--vp-font-family-mono);
font-size: 1.6rem;
line-height: 1;
color: var(--glue-accent);
margin-bottom: 0.15rem;
}

.fc-head {
display: flex;
align-items: center;
gap: 0.6rem;
flex-wrap: wrap;
}

.fc-head h3 {
margin: 0;
font-size: 1.08rem;
font-weight: 600;
letter-spacing: -0.005em;
color: var(--vp-c-text-1);
border: none;
padding: 0;
}

.feature-card p {
margin: 0;
color: var(--vp-c-text-2);
font-size: 0.94rem;
line-height: 1.55;
max-width: none;
}

.feature-card p :deep(a) {
color: var(--glue-accent);
border-bottom: 1px dashed color-mix(in srgb, var(--glue-accent) 40%, transparent);
padding-bottom: 1px;
text-decoration: none;
}

.feature-card p :deep(a):hover {
border-bottom-style: solid;
}

.feature-card :deep(code) {
font-family: var(--vp-font-family-mono);
background: var(--vp-c-bg-alt);
padding: 0.1rem 0.35rem;
border-radius: 4px;
font-size: 0.85em;
}
</style>
