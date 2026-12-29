// GENERATED — DO NOT EDIT.
// Source: packages/glue_harness/lib/src/share/html/share_page_template.html
//         packages/glue_harness/lib/src/share/html/share_page.css
// Regenerate with: dart run tool/gen_share_assets.dart
// ignore_for_file: lines_longer_than_80_chars

const String sharePageTemplate = r'''
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>{{page_title}}</title>
  <style>
{{styles}}
  </style>
</head>
<body>
<div class="share-page">
  {{header}}
  <div class="share-layout">
    <main class="share-shell">
      <div class="share-transcript">
        <div class="share-intro">
          <div class="share-intro-title">{{page_title}}</div>
          <div>{{intro_text}}</div>
        </div>
{{transcript_entries}}
      </div>
    </main>
    <aside class="share-outline">
      <div class="share-outline-title">outline</div>
{{outline_entries}}
    </aside>
  </div>
</div>
</body>
</html>
''';

const String sharePageStylesheet = r'''
:root {
  --bg: #0d0d0f;
  --fg: #e8e8ea;
  --dim: #8b8f98;
  --line: #1f2024;
  --panel: #121316;
  --accent: #facc15;
  --blue: #3b82f6;
  --green: #22c55e;
  --red: #ef4444;
  --cyan: #22d3ee;
  --purple: #a78bfa;
}

* { box-sizing: border-box; }
html, body {
  margin: 0;
  padding: 0;
  background: var(--bg);
  color: var(--fg);
}

body {
  font: 13px/1.65 ui-monospace, SFMono-Regular, Menlo, Consolas, "Liberation Mono", monospace;
}

a {
  color: inherit;
  text-decoration: none;
}

code, pre {
  font: inherit;
}

.share-page {
  min-height: 100vh;
}

.share-header {
  position: sticky;
  top: 0;
  z-index: 5;
  background: rgba(13, 13, 15, 0.96);
  border-bottom: 1px solid var(--line);
}

.share-header-inner,
.share-layout {
  width: min(1200px, calc(100vw - 24px));
  margin: 0 auto;
}

.share-header-inner {
  display: flex;
  align-items: center;
  gap: 16px;
  padding: 10px 0;
  white-space: nowrap;
  overflow: auto hidden;
  scrollbar-width: none;
}

.share-header-inner::-webkit-scrollbar { display: none; }

.share-brand {
  color: var(--accent);
  font-weight: 700;
  line-height: 1.15;
}

.share-meta {
  margin-left: auto;
  display: flex;
  align-items: center;
  gap: 14px;
  min-width: 0;
}

.share-meta-item {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  color: rgba(232, 232, 234, 0.7);
  min-width: 0;
  font-size: 12px;
  line-height: 1;
}

.share-meta-label {
  color: var(--dim);
}

.share-meta-icon {
  color: rgba(232, 232, 234, 0.7);
  width: 14px;
  height: 14px;
  flex: 0 0 14px;
}

.share-meta code,
.share-meta time {
  color: rgba(232, 232, 234, 0.7);
}

.share-layout {
  padding: 18px 0 28px;
  display: grid;
  grid-template-columns: minmax(0, 1fr) 220px;
  gap: 18px;
  align-items: start;
}

.share-shell {
  background: transparent;
  border: 1px solid var(--line);
  min-height: 80vh;
}

.share-transcript {
  padding: 14px 0 18px;
  overflow: auto;
  min-width: 0;
}

.share-intro {
  padding: 0 18px 12px;
  color: var(--dim);
  border-bottom: 1px solid var(--line);
  margin-bottom: 10px;
}

.share-intro-title {
  color: var(--fg);
  margin-bottom: 2px;
}

.share-entry {
  padding: 0 18px;
  margin: 0 0 10px;
}

.share-entry-anchor {
  color: #5f636b;
  display: inline-block;
  width: 44px;
  vertical-align: top;
}

.share-entry-content {
  display: inline-block;
  width: calc(100% - 48px);
  vertical-align: top;
}

.share-entry-label {
  font-weight: 700;
}

.share-entry-user .share-entry-label { color: var(--blue); }
.share-entry-assistant .share-entry-label { color: var(--accent); }
.share-entry-tool-call .share-entry-label { color: var(--accent); }
.share-entry-tool-result .share-entry-label { color: var(--green); }
.share-entry-error .share-entry-label { color: var(--red); }
.share-entry-subagent-group .share-entry-label,
.share-entry-subagent-message .share-entry-label { color: var(--purple); }
.share-entry-system .share-entry-label,
.share-entry-system .share-entry-body { color: var(--dim); }

.share-entry-body {
  white-space: pre-wrap;
  word-break: break-word;
  color: var(--fg);
  margin-left: 3ch;
}

.share-entry-body p,
.share-entry-body ul,
.share-entry-body ol,
.share-entry-body pre,
.share-entry-body blockquote {
  margin: 0 0 10px;
}

.share-entry-body ul,
.share-entry-body ol {
  padding-left: 2ch;
}

.share-entry-body code {
  color: var(--fg);
  background: var(--panel);
  padding: 0 0.25em;
}

.share-attachments {
  display: flex;
  flex-wrap: wrap;
  gap: 10px;
  margin-top: 8px;
  margin-left: 3ch;
}

.share-image-card {
  margin: 0;
  display: flex;
  flex-direction: column;
  max-width: min(100%, 560px);
  background: var(--panel);
  border: 1px solid var(--line);
  border-radius: 3px;
  overflow: hidden;
}

.share-image {
  display: block;
  max-width: 100%;
  max-height: 420px;
  width: auto;
  height: auto;
  object-fit: contain;
  background: #09090b;
}

.share-image-caption {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  gap: 10px;
  padding: 6px 9px;
  border-top: 1px solid var(--line);
  font-size: 11px;
  color: var(--dim);
}

.share-image-chip {
  display: inline-flex;
  align-items: baseline;
  gap: 8px;
  padding: 5px 9px;
  background: var(--panel);
  border: 1px solid var(--line);
  border-radius: 3px;
  font-size: 11px;
  color: var(--dim);
}

.share-image-name {
  color: var(--fg);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.share-image-meta {
  color: var(--dim);
  flex-shrink: 0;
}

.share-pre {
  margin-top: 6px;
  margin-left: 3ch;
  padding: 8px 10px;
  background: var(--panel);
  border: 1px solid var(--line);
  overflow: auto;
}

.share-tool-args,
.share-tool-result {
  color: var(--dim);
  white-space: pre-wrap;
  word-break: break-word;
}

.share-collapsible {
  margin-top: 6px;
  margin-left: 3ch;
}

.share-collapsible > summary {
  cursor: pointer;
  color: var(--dim);
  padding: 4px 0;
  user-select: none;
}

.share-collapsible > summary:hover {
  color: var(--fg);
}

.share-collapsible[open] > summary {
  margin-bottom: 4px;
}

.share-collapsible > .share-pre {
  margin-top: 0;
  margin-left: 0;
}

.share-tool-phase {
  margin-left: 1ch;
  color: var(--dim);
  font-weight: 400;
}

.share-tool-phase.running { color: var(--cyan); }
.share-tool-phase.error,
.share-tool-phase.denied { color: var(--red); }

.share-children {
  margin-left: 2ch;
  padding-left: 2ch;
  border-left: 1px solid #24262b;
  margin-top: 6px;
}

.share-outline {
  position: sticky;
  top: 46px;
  border-left: 1px solid var(--line);
  padding-left: 14px;
  color: var(--dim);
}

.share-outline-title {
  color: var(--fg);
  margin-bottom: 10px;
}

.share-outline a {
  display: block;
  padding: 2px 0;
  color: var(--dim);
}

.share-outline a:hover {
  color: var(--fg);
}

.share-outline .is-nested {
  padding-left: 2ch;
}

@media (max-width: 900px) {
  .share-layout {
    grid-template-columns: 1fr;
  }

  .share-outline {
    position: static;
    border-left: 0;
    border-top: 1px solid var(--line);
    padding: 12px 0 0;
  }
}
''';
