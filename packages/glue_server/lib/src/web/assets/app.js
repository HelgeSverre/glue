(() => {
  'use strict';

  const SLASH_COMMANDS = [
    { cmd: '/model',     desc: 'Switch active model', argHint: '<provider/model>' },
    { cmd: '/reasoning', desc: 'Set reasoning effort', argHint: '<effort>' },
    { cmd: '/compact',   desc: 'Compact older context', argHint: '[focus]' },
    { cmd: '/provider',  desc: 'Connect, test, or disconnect providers', argHint: 'list|add|remove|test' },
    { cmd: '/clear',     desc: 'Start a fresh session', argHint: '' },
    { cmd: '/sessions',  desc: 'Toggle session sidebar', argHint: '' },
    { cmd: '/stats',     desc: 'Toggle context & stats card', argHint: '' },
    { cmd: '/help',      desc: 'Show shortcuts and commands', argHint: '' },
  ];

  const state = {
    connected: false,
    cwd: '',
    workspaceName: 'workspace',
    runtime: 'host',
    activeSessionId: null,
    activeModel: '',
    activeEffort: 'auto',
    activeEfforts: ['auto', 'off', 'low', 'medium', 'high'],
    providerConnected: true,
    providerId: '',
    approvalMode: 'confirm',
    busy: false,
    sidebarCollapsed: false,
    statsCollapsed: false,
    sessions: [],
    models: [],
    providers: [],
    messages: [],
    pendingApproval: null,
    usage: { input: 0, output: 0, cacheRead: 0, reasoning: 0, turns: 0, ctxUsed: 0, ctxLimit: 0, thresholdPct: 85 },
    touchedFiles: [],
    acOpen: false,
    acItems: [],
    acIndex: 0,
    activeAuthFlow: null,
    fileSearchTimer: null,
  };

  let ws = null;
  let nextId = 1;
  const pendingRpc = new Map();
  let reconnectDelay = 500;
  let activeAssistant = null;

  const $ = (id) => document.getElementById(id);

  /* ─── JSON-RPC over WebSocket ───────────────────────────────────────── */
  function connect() {
    const proto = location.protocol === 'https:' ? 'wss:' : 'ws:';
    ws = new WebSocket(`${proto}//${location.host}/ws`);
    setConnStatus(false, 'connecting…');

    ws.addEventListener('open', async () => {
      reconnectDelay = 500;
      setConnStatus(true, 'live');
      try {
        const boot = await rpc('bootstrap', {});
        applyBootstrap(boot);
      } catch (err) {
        addNotice(`Bootstrap failed: ${err.message || err}`, true);
      }
    });

    ws.addEventListener('message', (ev) => {
      let msg;
      try { msg = JSON.parse(ev.data); } catch { return; }
      if (msg.id !== undefined && (msg.result !== undefined || msg.error)) {
        const entry = pendingRpc.get(msg.id);
        if (!entry) return;
        pendingRpc.delete(msg.id);
        if (msg.error) entry.reject(new Error(msg.error.message || 'RPC error'));
        else entry.resolve(msg.result);
      } else if (msg.method) {
        handleNotification(msg.method, msg.params || {});
      }
    });

    ws.addEventListener('close', () => {
      setConnStatus(false, 'reconnecting…');
      for (const [, p] of pendingRpc) p.reject(new Error('Connection closed'));
      pendingRpc.clear();
      state.busy = false;
      updateSendButton();
      setTimeout(connect, reconnectDelay);
      reconnectDelay = Math.min(reconnectDelay * 1.6, 6000);
    });
  }

  function rpc(method, params) {
    if (!ws || ws.readyState !== WebSocket.OPEN) {
      return Promise.reject(new Error('Not connected to Glue server'));
    }
    const id = nextId++;
    ws.send(JSON.stringify({ jsonrpc: '2.0', id, method, params }));
    return new Promise((resolve, reject) => pendingRpc.set(id, { resolve, reject }));
  }

  function setConnStatus(ok, label) {
    state.connected = ok;
    const el = $('connLabel');
    el.textContent = label;
    el.className = 'conn-status ' + (ok ? 'live' : 'offline');
    updateTopDot();
  }

  function updateTopDot() {
    const dot = $('connDot');
    if (!state.connected) dot.className = 'dot-err';
    else if (!state.providerConnected) dot.className = 'dot-warn';
    else dot.className = 'dot-ok';
  }

  /* ─── Bootstrap & Session State ─────────────────────────────────────── */
  function applyBootstrap(boot) {
    state.cwd = boot.cwd || '';
    state.workspaceName = boot.workspaceName || 'workspace';
    state.runtime = boot.runtime || 'host';
    state.activeModel = boot.activeModel || '';
    state.activeEffort = boot.reasoningEffort || 'auto';
    state.activeEfforts = boot.supportedEfforts || ['auto'];
    state.providerConnected = boot.providerConnected !== false;
    state.providerId = (state.activeModel.split('/')[0]) || '';
    state.approvalMode = boot.approvalMode || 'confirm';
    state.models = boot.models || [];
    state.providers = boot.providers || [];
    state.sessions = boot.sessions || [];
    state.usage = { ...state.usage, ...(boot.usage || {}) };
    state.activeSessionId = boot.activeSessionId || null;
    if (boot.messages) state.messages = boot.messages;
    if (boot.touchedFiles) state.touchedFiles = boot.touchedFiles;
    renderAll();
  }

  async function loadSession(sessionId) {
    if (state.busy) return;
    try {
      const res = await rpc('session.load', { sessionId });
      state.activeSessionId = res.sessionId;
      state.activeModel = res.activeModel || state.activeModel;
      state.activeEffort = res.reasoningEffort || state.activeEffort;
      state.activeEfforts = res.supportedEfforts || state.activeEfforts;
      state.providerConnected = res.providerConnected !== false;
      state.providerId = state.activeModel.split('/')[0] || '';
      state.messages = res.messages || [];
      state.usage = { ...state.usage, ...(res.usage || {}) };
      state.touchedFiles = res.touchedFiles || [];
      state.pendingApproval = null;
      activeAssistant = null;
      renderAll();
      scrollBottom();
    } catch (err) {
      addNotice(`Could not load session: ${err.message}`, true);
    }
  }

  async function createNewSession() {
    if (state.busy) return;
    try {
      const res = await rpc('session.create', {});
      state.activeSessionId = res.sessionId || null;
      state.messages = [];
      state.pendingApproval = null;
      activeAssistant = null;
      state.touchedFiles = [];
      state.usage = { ...state.usage, input: 0, output: 0, cacheRead: 0, reasoning: 0, turns: 0, ctxUsed: 0, ...(res.usage || {}) };
      if (res.sessions) state.sessions = res.sessions;
      renderAll();
      $('composerInput').focus();
    } catch (err) {
      addNotice(`Could not create session: ${err.message}`, true);
    }
  }

  /* ─── Live Turn Notifications ───────────────────────────────────────── */
  function ensureAssistant() {
    if (!activeAssistant) {
      activeAssistant = { role: 'assistant', text: '', thought: '', thoughtStart: null, thoughtDuration: '', tools: [], streaming: true };
      state.messages.push(activeAssistant);
    }
    return activeAssistant;
  }

  function handleNotification(method, p) {
    switch (method) {
      case 'turn.thinking': {
        const a = ensureAssistant();
        if (!a.thoughtStart) a.thoughtStart = performance.now();
        a.thought += (p.text || '');
        a.thoughtDuration = ((performance.now() - a.thoughtStart) / 1000).toFixed(1) + 's';
        renderTranscript();
        scrollBottomIfNear();
        break;
      }
      case 'turn.text': {
        const a = ensureAssistant();
        a.text += (p.text || '');
        renderTranscript();
        scrollBottomIfNear();
        break;
      }
      case 'turn.tool_pending': {
        const a = ensureAssistant();
        if (!a.tools.find((t) => t.id === p.callId)) {
          a.tools.push({ id: p.callId, name: p.name, arg: '', status: 'pending', output: '', diff: null });
          renderTranscript();
          scrollBottomIfNear();
        }
        break;
      }
      case 'turn.tool_start': {
        const a = ensureAssistant();
        let t = a.tools.find((x) => x.id === p.callId);
        if (!t) {
          t = { id: p.callId, name: p.name, arg: '', status: 'running', output: '', diff: null };
          a.tools.push(t);
        }
        t.name = p.name || t.name;
        t.arg = p.summary || '';
        t.status = 'running';
        if (p.filePath && !state.touchedFiles.includes(p.filePath)) {
          state.touchedFiles.push(p.filePath);
          renderStats();
        }
        renderTranscript();
        scrollBottomIfNear();
        break;
      }
      case 'turn.tool_result': {
        const a = ensureAssistant();
        let t = a.tools.find((x) => x.id === p.callId);
        if (!t) {
          t = { id: p.callId, name: p.name || 'tool', arg: '', status: 'done', output: '', diff: null };
          a.tools.push(t);
        }
        t.status = p.success ? 'ok' : 'err';
        t.output = p.content || '';
        t.diff = p.diff || null;
        if (state.pendingApproval && state.pendingApproval.callId === p.callId) {
          state.pendingApproval = null;
        }
        renderTranscript();
        scrollBottomIfNear();
        break;
      }
      case 'turn.permission_request': {
        state.pendingApproval = {
          requestId: p.requestId,
          callId: p.callId,
          tool: p.name,
          command: p.summary || JSON.stringify(p.arguments || {}),
        };
        renderTranscript();
        scrollBottom();
        break;
      }
      case 'turn.usage': {
        state.usage = { ...state.usage, ...p };
        renderStats();
        break;
      }
      case 'turn.compacted': {
        addNotice(p.summary || 'Context compacted');
        if (p.usage) state.usage = { ...state.usage, ...p.usage };
        renderStats();
        break;
      }
      case 'turn.notice': {
        addNotice(p.message || '', p.kind === 'error');
        break;
      }
      case 'turn.error': {
        if (activeAssistant) activeAssistant.streaming = false;
        activeAssistant = null;
        state.busy = false;
        state.pendingApproval = null;
        addNotice(p.message || 'Turn failed', true);
        if (p.authRequired && p.providerId) {
          state.providerConnected = false;
          updateTopDot();
        }
        renderAll();
        scrollBottom();
        break;
      }
      case 'turn.done': {
        if (activeAssistant) activeAssistant.streaming = false;
        activeAssistant = null;
        state.busy = false;
        state.pendingApproval = null;
        if (p.usage) state.usage = { ...state.usage, ...p.usage };
        if (p.sessions) state.sessions = p.sessions;
        if (p.sessionId) state.activeSessionId = p.sessionId;
        renderAll();
        scrollBottom();
        break;
      }
      case 'session.updated': {
        if (p.sessions) state.sessions = p.sessions;
        if (p.sessionId) state.activeSessionId = p.sessionId;
        if (p.activeModel) {
          state.activeModel = p.activeModel;
          state.providerId = state.activeModel.split('/')[0] || '';
        }
        if (p.reasoningEffort) state.activeEffort = p.reasoningEffort;
        if (p.supportedEfforts) state.activeEfforts = p.supportedEfforts;
        if (typeof p.providerConnected === 'boolean') state.providerConnected = p.providerConnected;
        if (p.providers) state.providers = p.providers;
        if (p.usage) state.usage = { ...state.usage, ...p.usage };
        renderAll();
        break;
      }
      case 'provider.auth.progress': {
        handleAuthProgress(p);
        break;
      }
    }
  }

  function addNotice(text, isError = false) {
    if (!text) return;
    state.messages.push({ role: 'notice', text, isError });
    renderTranscript();
    scrollBottom();
  }

  /* ─── Sending Prompts & Slash Commands ──────────────────────────────── */
  async function submitComposer() {
    if (state.busy) {
      await cancelTurn();
      return;
    }
    const input = $('composerInput');
    const raw = input.value.trim();
    if (!raw) return;
    input.value = '';
    autoResize(input);
    closeAc();

    if (raw.startsWith('/')) {
      await executeSlash(raw);
      return;
    }

    state.messages.push({ role: 'user', text: raw });
    state.busy = true;
    activeAssistant = null;
    renderAll();
    scrollBottom();

    try {
      await rpc('turn.send', {
        sessionId: state.activeSessionId,
        text: raw,
        approvalMode: state.approvalMode,
      });
    } catch (err) {
      state.busy = false;
      if (activeAssistant) activeAssistant.streaming = false;
      activeAssistant = null;
      addNotice(err.message || String(err), true);
      updateSendButton();
    }
  }

  async function cancelTurn() {
    if (!state.busy) return;
    try {
      await rpc('turn.cancel', { sessionId: state.activeSessionId });
    } catch (_) {
      // ignore cancel errors if socket closed
    }
  }

  async function executeSlash(raw) {
    const [cmd, ...rest] = raw.slice(1).split(/\s+/);
    const arg = rest.join(' ').trim();
    switch (cmd.toLowerCase()) {
      case 'sessions':
        toggleSidebar();
        return;
      case 'stats':
        toggleStats();
        return;
      case 'clear':
        await createNewSession();
        return;
      case 'help':
        addNotice('Shortcuts: ⌘B sidebar · ⌘. context card · ⌘N new session · Esc stop · / commands · @ files');
        return;
      case 'provider': {
        const sub = rest[0]?.toLowerCase() || 'list';
        const target = rest[1] || '';
        if (sub === 'list' || sub === 'ls') {
          await openProvidersModal();
          return;
        }
        if (sub === 'add') {
          await openProvidersModal(target || null);
          return;
        }
        break;
      }
    }

    try {
      const res = await rpc('command.run', {
        sessionId: state.activeSessionId,
        command: raw,
      });
      if (res.activeModel) {
        state.activeModel = res.activeModel;
        state.providerId = state.activeModel.split('/')[0] || '';
      }
      if (res.reasoningEffort) state.activeEffort = res.reasoningEffort;
      if (res.supportedEfforts) state.activeEfforts = res.supportedEfforts;
      if (typeof res.providerConnected === 'boolean') state.providerConnected = res.providerConnected;
      if (res.providers) state.providers = res.providers;
      if (res.usage) state.usage = { ...state.usage, ...res.usage };
      if (res.message) addNotice(res.message, res.ok === false);
      renderAll();
    } catch (err) {
      addNotice(err.message || String(err), true);
    }
  }

  async function replyPermission(decision) {
    const req = state.pendingApproval;
    if (!req) return;
    state.pendingApproval = null;
    if (decision === 'always') state.approvalMode = 'auto';
    renderTranscript();
    $('pillApproval').textContent = state.approvalMode;
    try {
      await rpc('permission.reply', {
        requestId: req.requestId,
        decision,
      });
    } catch (err) {
      addNotice(`Permission reply failed: ${err.message}`, true);
    }
  }

  /* ─── Provider Management & Auth Modal (API Key + OAuth Device Flow) ── */
  async function openProvidersModal(directAddProviderId = null) {
    try {
      const res = await rpc('provider.list', {});
      state.providers = res.providers || state.providers;
    } catch (_) {
      // keep cached provider list
    }
    const dialog = $('providerDialog');
    if (!dialog.open) dialog.showModal();
    if (directAddProviderId) {
      await startProviderAuth(directAddProviderId);
    } else {
      renderProviderListModal();
    }
  }

  function renderProviderListModal() {
    state.activeAuthFlow = null;
    $('providerDialogTitle').textContent = 'Providers';
    const body = $('providerDialogBody');
    body.innerHTML = '';

    for (const p of state.providers) {
      const row = document.createElement('div');
      row.className = 'prov-row';
      const statusText = p.authKind === 'none'
        ? 'local'
        : p.connected
        ? 'connected'
        : (p.authKind === 'oauth' ? 'oauth' : (p.envVar ? `$${p.envVar}` : 'not connected'));
      const statusClass = (p.connected || p.authKind === 'none') ? 'ok' : 'dim';

      row.innerHTML = `
        <div class="prov-info">
          <span class="prov-name">${escapeHtml(p.name)} <span style="color:var(--text-muted)">${escapeHtml(p.id)}</span></span>
          <span class="prov-sub">${escapeHtml(statusText)}</span>
        </div>
        <div class="prov-actions">
          <span class="status-tag ${statusClass}">${escapeHtml(p.connected || p.authKind === 'none' ? 'ready' : 'disconnected')}</span>
        </div>
      `;

      const actions = row.querySelector('.prov-actions');
      if (p.authKind !== 'none') {
        const connectBtn = document.createElement('button');
        connectBtn.type = 'button';
        connectBtn.className = p.connected ? 'btn' : 'btn btn-primary';
        connectBtn.textContent = p.connected ? 'Update' : 'Connect';
        connectBtn.addEventListener('click', () => startProviderAuth(p.id));
        actions.appendChild(connectBtn);

        if (p.connected) {
          const rmBtn = document.createElement('button');
          rmBtn.type = 'button';
          rmBtn.className = 'btn btn-quiet';
          rmBtn.textContent = 'Remove';
          rmBtn.addEventListener('click', async () => {
            await rpc('provider.remove', { providerId: p.id });
            const res = await rpc('provider.list', {});
            state.providers = res.providers || [];
            renderProviderListModal();
          });
          actions.appendChild(rmBtn);
        }
      }
      body.appendChild(row);
    }
  }

  async function startProviderAuth(providerId) {
    const body = $('providerDialogBody');
    body.innerHTML = '<div class="auth-status">Starting auth flow…</div>';
    try {
      const flow = await rpc('provider.auth.start', { providerId });
      state.activeAuthFlow = flow;
      $('providerDialogTitle').textContent = `Connect ${flow.providerName || providerId}`;

      if (flow.kind === 'api_key') {
        renderApiKeyAuth(flow);
      } else if (flow.kind === 'device_code') {
        renderDeviceCodeAuth(flow);
      } else {
        body.innerHTML = `<div class="auth-status err">${escapeHtml(flow.message || 'Unsupported auth flow')}</div>`;
      }
    } catch (err) {
      body.innerHTML = `<div class="auth-status err">${escapeHtml(err.message || String(err))}</div>
        <div class="modal-foot"><button class="btn" type="button" id="authBackBtn">Back</button></div>`;
      $('authBackBtn')?.addEventListener('click', renderProviderListModal);
    }
  }

  function renderApiKeyAuth(flow) {
    const body = $('providerDialogBody');
    const helpHtml = flow.helpUrl
      ? `<div>Get a key at <a href="${escapeHtml(flow.helpUrl)}" target="_blank" rel="noopener noreferrer">${escapeHtml(flow.helpUrl)}</a></div>`
      : '';
    const envHtml = flow.envPresent
      ? `<div class="auth-status ok">$${escapeHtml(flow.envVar)} is already set in your environment. Leave blank to keep using it, or paste a key to save in ~/.glue/credentials.json.</div>`
      : (flow.envVar ? `<div class="auth-status">Saved securely to ~/.glue/credentials.json (or set $${escapeHtml(flow.envVar)}).</div>` : '');

    body.innerHTML = `
      <form id="apiKeyForm" class="auth-box">
        ${helpHtml}
        <input id="apiKeyInput" class="auth-input" type="password" autocomplete="off" spellcheck="false" placeholder="${flow.envPresent ? 'Leave blank to keep env var' : 'Paste API key…'}" />
        ${envHtml}
        <div id="apiKeyStatus" class="auth-status"></div>
        <div class="modal-foot">
          <button class="btn btn-quiet" type="button" id="authBackBtn">Back</button>
          <button class="btn btn-primary" type="submit">Save key</button>
        </div>
      </form>
    `;
    $('authBackBtn').addEventListener('click', renderProviderListModal);
    const keyInput = $('apiKeyInput');
    keyInput.focus();

    $('apiKeyForm').addEventListener('submit', async (e) => {
      e.preventDefault();
      const value = keyInput.value.trim();
      if (!value && !flow.envPresent) {
        $('apiKeyStatus').textContent = 'Enter an API key first.';
        $('apiKeyStatus').className = 'auth-status err';
        return;
      }
      try {
        const res = await rpc('provider.auth.submit', {
          providerId: flow.providerId,
          apiKey: value,
        });
        if (res.providers) state.providers = res.providers;
        if (typeof res.providerConnected === 'boolean') state.providerConnected = res.providerConnected;
        updateTopDot();
        renderAll();
        addNotice(res.message || `Connected to ${flow.providerName}.`);
        $('providerDialog').close();
      } catch (err) {
        $('apiKeyStatus').textContent = err.message || String(err);
        $('apiKeyStatus').className = 'auth-status err';
      }
    });
  }

  function renderDeviceCodeAuth(flow) {
    const body = $('providerDialogBody');
    body.innerHTML = `
      <div class="auth-box">
        <div>1. Open <a href="${escapeHtml(flow.verificationUri)}" target="_blank" rel="noopener noreferrer">${escapeHtml(flow.verificationUri)}</a></div>
        <div>2. Enter this code to authorize Glue:</div>
        <div class="device-code-box">
          <span class="device-code-value">${escapeHtml(flow.userCode)}</span>
          <button id="copyCodeBtn" class="btn" type="button">Copy</button>
        </div>
        <div id="deviceAuthStatus" class="auth-status">Waiting for browser authorization…</div>
        <div class="modal-foot">
          <button id="cancelDeviceBtn" class="btn btn-quiet" type="button">Cancel</button>
        </div>
      </div>
    `;
    $('copyCodeBtn').addEventListener('click', () => {
      navigator.clipboard?.writeText(flow.userCode);
      $('copyCodeBtn').textContent = 'Copied';
      setTimeout(() => { if ($('copyCodeBtn')) $('copyCodeBtn').textContent = 'Copy'; }, 1500);
    });
    $('cancelDeviceBtn').addEventListener('click', async () => {
      await rpc('provider.auth.cancel', { flowId: flow.flowId }).catch(() => {});
      renderProviderListModal();
    });
  }

  function handleAuthProgress(p) {
    if (!state.activeAuthFlow || p.flowId !== state.activeAuthFlow.flowId) return;
    const status = $('deviceAuthStatus');
    if (p.status === 'polling') {
      if (status) status.textContent = 'Waiting for browser authorization…';
    } else if (p.status === 'succeeded') {
      if (status) {
        status.textContent = `Connected to ${state.activeAuthFlow.providerName}.`;
        status.className = 'auth-status ok';
      }
      if (p.providers) state.providers = p.providers;
      if (typeof p.providerConnected === 'boolean') state.providerConnected = p.providerConnected;
      updateTopDot();
      renderAll();
      addNotice(`Connected to ${state.activeAuthFlow.providerName}.`);
      setTimeout(() => {
        if ($('providerDialog').open) $('providerDialog').close();
      }, 700);
    } else if (p.status === 'failed') {
      if (status) {
        status.textContent = p.reason || 'Authorization failed.';
        status.className = 'auth-status err';
      }
    }
  }

  /* ─── Safe HTML-Escaped Markdown Renderer ───────────────────────────── */
  function escapeHtml(str) {
    return String(str).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  }

  function renderInline(raw) {
    let s = escapeHtml(raw);
    s = s.replace(/`([^`]+)`/g, '<code>$1</code>');
    s = s.replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>');
    s = s.replace(/(^|[^*])\*([^*]+)\*/g, '$1<em>$2</em>');
    s = s.replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)/g, '<a href="$2" target="_blank" rel="noopener noreferrer">$1</a>');
    return s;
  }

  function renderMarkdown(md) {
    const blocks = [];
    const fenceRe = /```([a-zA-Z0-9_+-]*)\n([\s\S]*?)```/g;
    let last = 0;
    let m;
    while ((m = fenceRe.exec(md)) !== null) {
      if (m.index > last) blocks.push({ type: 'text', body: md.slice(last, m.index) });
      blocks.push({ type: 'code', lang: m[1] || 'text', body: m[2].replace(/\n$/, '') });
      last = fenceRe.lastIndex;
    }
    if (last < md.length) blocks.push({ type: 'text', body: md.slice(last) });

    return blocks.map((blk) => {
      if (blk.type === 'code') {
        const escaped = escapeHtml(blk.body);
        return `<div class="code-block"><div class="code-head"><span>${escapeHtml(blk.lang)}</span><button class="code-copy" type="button" data-copy="1">Copy</button></div><pre class="code-pre"><code>${escaped}</code></pre></div>`;
      }
      const lines = blk.body.split('\n');
      const out = [];
      let inUl = false;
      let inOl = false;
      let para = [];

      const flushPara = () => {
        if (!para.length) return;
        out.push(`<p>${renderInline(para.join('\n')).replace(/\n/g, '<br>')}</p>`);
        para = [];
      };
      const closeLists = () => {
        if (inUl) { out.push('</ul>'); inUl = false; }
        if (inOl) { out.push('</ol>'); inOl = false; }
      };

      for (const line of lines) {
        if (!line.trim()) {
          flushPara();
          closeLists();
          continue;
        }
        const h = line.match(/^(#{1,3})\s+(.*)$/);
        if (h) {
          flushPara(); closeLists();
          const lvl = h[1].length;
          out.push(`<h${lvl}>${renderInline(h[2])}</h${lvl}>`);
          continue;
        }
        const bq = line.match(/^>\s?(.*)$/);
        if (bq) {
          flushPara(); closeLists();
          out.push(`<blockquote>${renderInline(bq[1])}</blockquote>`);
          continue;
        }
        const ul = line.match(/^\s*[-*]\s+(.*)$/);
        if (ul) {
          flushPara();
          if (inOl) { out.push('</ol>'); inOl = false; }
          if (!inUl) { out.push('<ul>'); inUl = true; }
          out.push(`<li>${renderInline(ul[1])}</li>`);
          continue;
        }
        const ol = line.match(/^\s*\d+\.\s+(.*)$/);
        if (ol) {
          flushPara();
          if (inUl) { out.push('</ul>'); inUl = false; }
          if (!inOl) { out.push('<ol>'); inOl = true; }
          out.push(`<li>${renderInline(ol[1])}</li>`);
          continue;
        }
        closeLists();
        para.push(line);
      }
      flushPara();
      closeLists();
      return out.join('');
    }).join('');
  }

  /* ─── Rendering ─────────────────────────────────────────────────────── */
  function fmtTok(n) {
    if (!n) return '0';
    if (n >= 1000000) return (n / 1000000).toFixed(n % 1000000 === 0 ? 0 : 2) + 'M';
    if (n >= 1000) return (n / 1000).toFixed(1) + 'k';
    return String(n);
  }

  function renderSidebar() {
    const filter = $('sessionFilter').value.trim().toLowerCase();
    const grouped = new Map();
    for (const s of state.sessions) {
      const hay = `${s.title || ''} ${s.workspace || ''} ${s.modelRef || ''}`.toLowerCase();
      if (filter && !hay.includes(filter)) continue;
      const wsName = s.workspace || state.workspaceName;
      if (!grouped.has(wsName)) grouped.set(wsName, []);
      grouped.get(wsName).push(s);
    }

    const list = $('sessionList');
    list.innerHTML = '';
    for (const [wsName, items] of grouped) {
      const group = document.createElement('div');
      group.className = 'ws-group';
      group.innerHTML = `<div class="ws-label"><span>${escapeHtml(wsName)}</span><span>${items.length}</span></div>`;
      for (const s of items) {
        const btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'session-row' + (s.id === state.activeSessionId ? ' active' : '');
        const shortModel = (s.modelRef || '').split('/').pop() || '—';
        btn.innerHTML = `
          <span class="session-row-title">${escapeHtml(s.title || s.id)}</span>
          <span class="session-row-meta">
            <span>${escapeHtml(shortModel)}</span>
            <span>·</span>
            <span>${escapeHtml(s.relativeTime || '')}</span>
          </span>
        `;
        btn.addEventListener('click', () => loadSession(s.id));
        group.appendChild(btn);
      }
      list.appendChild(group);
    }
  }

  function renderStats() {
    const u = state.usage;
    const pct = u.ctxLimit > 0 ? Math.min(100, Math.round((u.ctxUsed / u.ctxLimit) * 100)) : 0;
    const pctText = (pct === 0 && u.ctxUsed > 0) ? '<1%' : `${pct}%`;

    $('topCtxPct').textContent = pctText;
    const fill = $('topCtxFill');
    fill.style.width = `${Math.max(u.ctxUsed > 0 ? 3 : 0, pct)}%`;
    fill.classList.toggle('warn', pct >= 70);

    const limitLabel = u.ctxLimit > 0 ? fmtTok(u.ctxLimit) : '—';
    $('pillSummary').textContent = `${pctText} · ${fmtTok(u.ctxUsed)} / ${limitLabel}`;
    $('statCtxCount').textContent = `${fmtTok(u.ctxUsed)} / ${limitLabel}`;
    $('segUsed').style.width = `${pct}%`;
    $('ctxThreshold').style.insetInlineStart = `${u.thresholdPct || 85}%`;
    $('statCompactHint').textContent = `auto-compact @ ${u.thresholdPct || 85}%`;

    $('statTok').textContent = `${fmtTok(u.input)} · ${fmtTok(u.output)}`;
    $('statCache').textContent = fmtTok(u.cacheRead);
    $('statThink').textContent = u.reasoning ? `${fmtTok(u.reasoning)} tok` : '0';
    $('statTurns').textContent = String(u.turns || 0);
    $('statProvider').textContent = state.providerId || '—';
    $('statReasoning').textContent = state.activeEffort || 'auto';
    $('statRuntime').textContent = state.runtime || 'host';

    $('statFileCount').textContent = String(state.touchedFiles.length);
    $('statFiles').innerHTML = state.touchedFiles.slice(-8).map((fp) => {
      const base = fp.split('/').pop();
      return `<div class="file-item"><span class="file-name" title="${escapeHtml(fp)}">${escapeHtml(base)}</span></div>`;
    }).join('') || '<div class="file-item" style="color:var(--text-muted)">none yet</div>';

    $('statsCard').classList.toggle('hidden', state.statsCollapsed);
    $('statsPill').classList.toggle('hidden', !state.statsCollapsed);
    $('toggleStats').classList.toggle('active', !state.statsCollapsed);
  }

  function renderTranscript() {
    const activeMeta = state.sessions.find((s) => s.id === state.activeSessionId);
    const shortModel = (state.activeModel || '').split('/').pop() || '—';
    $('crumbWorkspace').textContent = state.workspaceName;
    $('crumbTitle').textContent = activeMeta?.title || 'New session';
    $('topModelText').textContent = `${shortModel} · ${state.activeEffort}`;
    $('pillModel').textContent = state.activeModel || 'no model';
    $('pillEffort').textContent = `effort: ${state.activeEffort}`;
    $('pillApproval').textContent = state.approvalMode;
    updateTopDot();
    updateSendButton();

    const root = $('transcript');
    root.innerHTML = '';

    const intro = document.createElement('div');
    intro.className = 'session-intro';
    intro.innerHTML = `<span class="brand-dot" style="inline-size:5px;block-size:5px"></span><strong>${escapeHtml(state.workspaceName)}</strong><span>·</span><span>${escapeHtml(state.activeModel || '—')}</span>`;
    root.appendChild(intro);

    if (!state.providerConnected && state.providerId) {
      const banner = document.createElement('div');
      banner.className = 'auth-banner';
      banner.innerHTML = `<span>Not connected to <strong>${escapeHtml(state.providerId)}</strong>. Connect an API key or OAuth account, or switch models with <code>/model</code>.</span>`;
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'btn btn-primary';
      btn.textContent = `Connect ${state.providerId}`;
      btn.addEventListener('click', () => openProvidersModal(state.providerId));
      banner.appendChild(btn);
      root.appendChild(banner);
    }

    if (!state.messages.length) {
      const empty = document.createElement('div');
      empty.className = 'empty-state';
      empty.innerHTML = `<div class="empty-state-title">Ready in ${escapeHtml(state.cwd || state.workspaceName)}</div><div>Send a prompt, type <code>/</code> for commands, or <code>@</code> to reference workspace files.</div>`;
      root.appendChild(empty);
    }

    for (const m of state.messages) {
      if (m.role === 'notice') {
        const n = document.createElement('div');
        n.className = 'notice-row' + (m.isError ? ' error' : '');
        n.textContent = m.text;
        root.appendChild(n);
        continue;
      }

      if (m.role === 'user') {
        const el = document.createElement('div');
        el.className = 'msg-user';
        el.innerHTML = `<div class="msg-user-label"><span class="prompt-glyph">›</span><span>you</span></div><div>${escapeHtml(m.text)}</div>`;
        root.appendChild(el);
        continue;
      }

      const el = document.createElement('div');
      el.className = 'msg-assistant';

      if (m.thought) {
        const d = document.createElement('details');
        d.className = 'disclosure';
        d.innerHTML = `
          <summary>
            <span class="chev">▸</span>
            <span>Thought</span>
            <span class="tool-meta">${escapeHtml(m.thoughtDuration || '')}</span>
          </summary>
          <div class="disclosure-body thought-body">${escapeHtml(m.thought)}</div>
        `;
        el.appendChild(d);
      }

      if (m.tools && m.tools.length) {
        for (const t of m.tools) {
          const d = document.createElement('details');
          d.className = 'disclosure';
          const statusClass = t.status === 'ok' ? 'ok' : t.status === 'err' ? 'err' : '';
          const statusLabel = t.status === 'running' ? 'running…' : t.status === 'pending' ? 'pending' : t.status;
          let bodyHtml = `<pre style="margin:0">${escapeHtml(t.output || (t.status === 'running' ? 'Running…' : ''))}</pre>`;
          if (t.diff && t.diff.length) {
            bodyHtml = t.diff.map((l) => `<span class="diff-line ${escapeHtml(l.t)}">${escapeHtml(l.s)}</span>`).join('');
          }
          d.innerHTML = `
            <summary>
              <span class="chev">▸</span>
              <span class="tool-name">${escapeHtml(t.name)}</span>
              <span class="tool-arg">${escapeHtml(t.arg || '')}</span>
              <span class="tool-meta ${statusClass}">${escapeHtml(statusLabel)}</span>
            </summary>
            <div class="disclosure-body">${bodyHtml}</div>
          `;
          el.appendChild(d);
        }
      }

      if (m.text || m.streaming) {
        const prose = document.createElement('div');
        prose.className = 'prose';
        prose.innerHTML = renderMarkdown(m.text || '') + (m.streaming ? '<span class="streaming-cursor"></span>' : '');
        prose.querySelectorAll('[data-copy="1"]').forEach((btn) => {
          btn.addEventListener('click', () => {
            const code = btn.closest('.code-block')?.querySelector('code')?.textContent || '';
            navigator.clipboard?.writeText(code);
            btn.textContent = 'Copied';
            setTimeout(() => { btn.textContent = 'Copy'; }, 1200);
          });
        });
        el.appendChild(prose);
      }

      root.appendChild(el);
    }

    if (state.pendingApproval) {
      const req = state.pendingApproval;
      const card = document.createElement('div');
      card.className = 'approval-card';
      card.innerHTML = `
        <div class="approval-head">
          <span class="brand-dot" style="inline-size:5px;block-size:5px"></span>
          <span>Approval required · <strong style="color:var(--text-primary)">${escapeHtml(req.tool)}</strong></span>
        </div>
        <div class="approval-cmd">${escapeHtml(req.command)}</div>
        <div class="approval-actions">
          <button class="btn btn-primary" type="button" data-act="allow">Allow</button>
          <button class="btn" type="button" data-act="always">Always for session</button>
          <button class="btn btn-quiet" type="button" data-act="deny">Deny</button>
        </div>
      `;
      card.querySelectorAll('button').forEach((b) => {
        b.addEventListener('click', () => replyPermission(b.dataset.act));
      });
      root.appendChild(card);
    }
  }

  function updateSendButton() {
    const btn = $('sendBtn');
    btn.classList.toggle('busy', state.busy);
    btn.title = state.busy ? 'Stop (Esc)' : 'Send';
    btn.setAttribute('aria-label', state.busy ? 'Stop' : 'Send');
    $('sendIcon').classList.toggle('hidden', state.busy);
    $('stopIcon').classList.toggle('hidden', !state.busy);
  }

  function renderAll() {
    renderSidebar();
    renderTranscript();
    renderStats();
  }

  function scrollBottom() {
    const sc = $('transcriptScroll');
    sc.scrollTop = sc.scrollHeight;
  }

  function scrollBottomIfNear() {
    const sc = $('transcriptScroll');
    if (sc.scrollHeight - sc.scrollTop - sc.clientHeight < 140) {
      sc.scrollTop = sc.scrollHeight;
    }
  }

  /* ─── Slash Command & @File Autocomplete ────────────────────────────── */
  function updateAutocomplete() {
    const val = $('composerInput').value;

    const atMatch = val.match(/(?:^|\s)@([^\s]*)$/);
    if (atMatch) {
      const q = atMatch[1];
      clearTimeout(state.fileSearchTimer);
      state.fileSearchTimer = setTimeout(async () => {
        try {
          const res = await rpc('files.search', { query: q });
          const files = res.files || [];
          const prefix = val.slice(0, val.length - q.length);
          const items = files.map((f) => ({
            label: '@' + f,
            insert: prefix + f + ' ',
            desc: '',
            tag: 'file',
            runDirect: false,
          }));
          showAc('Files', items);
        } catch (_) {
          closeAc();
        }
      }, 60);
      return;
    }

    if (!val.startsWith('/')) {
      closeAc();
      return;
    }

    const parts = val.slice(1).split(/\s+/);
    const cmdName = parts[0].toLowerCase();

    if (parts.length === 1) {
      const items = SLASH_COMMANDS
        .filter((c) => c.cmd.slice(1).startsWith(cmdName))
        .map((c) => ({
          label: c.cmd,
          insert: c.argHint ? c.cmd + ' ' : c.cmd,
          desc: c.desc,
          tag: c.argHint,
          runDirect: !c.argHint,
        }));
      showAc('Slash commands', items);
      return;
    }

    const argQuery = parts.slice(1).join(' ').toLowerCase();
    if (cmdName === 'model') {
      const items = state.models
        .filter((m) => (m.ref + ' ' + m.name).toLowerCase().includes(argQuery))
        .slice(0, 30)
        .map((m) => ({
          label: m.ref,
          insert: `/model ${m.ref}`,
          desc: m.ctx ? `${fmtTok(m.ctx)} ctx` : m.name,
          tag: m.recommended ? 'recommended' : '',
          runDirect: true,
        }));
      showAc('Models', items);
      return;
    }

    if (cmdName === 'reasoning') {
      const items = state.activeEfforts
        .filter((e) => e.startsWith(argQuery))
        .map((e) => ({
          label: e,
          insert: `/reasoning ${e}`,
          desc: `Set reasoning effort to ${e}`,
          tag: state.activeEffort === e ? 'active' : '',
          runDirect: true,
        }));
      showAc('Reasoning effort', items);
      return;
    }

    if (cmdName === 'provider') {
      const items = [
        { label: '/provider list', insert: '/provider list', desc: 'Open providers modal', tag: '', runDirect: true },
        ...state.providers
          .filter((p) => p.authKind !== 'none')
          .map((p) => ({
            label: `/provider add ${p.id}`,
            insert: `/provider add ${p.id}`,
            desc: `Connect ${p.name} (${p.authKind === 'oauth' ? 'OAuth' : 'API key'})`,
            tag: p.connected ? 'connected' : '',
            runDirect: true,
          })),
      ].filter((x) => x.label.toLowerCase().includes(argQuery));
      showAc('Providers', items);
      return;
    }

    closeAc();
  }

  function showAc(title, items) {
    if (!items.length) return closeAc();
    state.acOpen = true;
    state.acItems = items;
    state.acIndex = Math.min(state.acIndex, items.length - 1);
    $('acTitle').textContent = title;
    const list = $('acList');
    list.innerHTML = '';
    items.forEach((item, idx) => {
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'ac-item' + (idx === state.acIndex ? ' selected' : '');
      btn.innerHTML = `
        <span class="ac-cmd">${escapeHtml(item.label)}</span>
        <span class="ac-desc">${escapeHtml(item.desc)}</span>
        ${item.tag ? `<span class="ac-tag">${escapeHtml(item.tag)}</span>` : ''}
      `;
      btn.addEventListener('mouseenter', () => { state.acIndex = idx; highlightAc(); });
      btn.addEventListener('mousedown', (e) => { e.preventDefault(); applyAcItem(item, true); });
      list.appendChild(btn);
    });
    $('acMenu').classList.add('open');
  }

  function highlightAc() {
    const nodes = $('acList').querySelectorAll('.ac-item');
    nodes.forEach((n, i) => n.classList.toggle('selected', i === state.acIndex));
    nodes[state.acIndex]?.scrollIntoView({ block: 'nearest' });
  }

  function closeAc() {
    state.acOpen = false;
    state.acItems = [];
    state.acIndex = 0;
    $('acMenu').classList.remove('open');
  }

  function applyAcItem(item, executeIfDirect) {
    const input = $('composerInput');
    input.value = item.insert;
    autoResize(input);
    if (executeIfDirect && item.runDirect) {
      closeAc();
      submitComposer();
    } else {
      input.focus();
      updateAutocomplete();
    }
  }

  function autoResize(el) {
    el.style.blockSize = 'auto';
    el.style.blockSize = Math.min(180, el.scrollHeight) + 'px';
  }

  function toggleSidebar() {
    state.sidebarCollapsed = !state.sidebarCollapsed;
    $('shell').classList.toggle('sidebar-collapsed', state.sidebarCollapsed);
    $('toggleSidebar').classList.toggle('active', !state.sidebarCollapsed);
  }

  function toggleStats() {
    state.statsCollapsed = !state.statsCollapsed;
    renderStats();
  }

  /* ─── Event Wiring ──────────────────────────────────────────────────── */
  $('toggleSidebar').addEventListener('click', toggleSidebar);
  $('crumbWorkspace').addEventListener('click', toggleSidebar);
  $('toggleStats').addEventListener('click', toggleStats);
  $('collapseStatsBtn').addEventListener('click', toggleStats);
  $('statsPill').addEventListener('click', toggleStats);
  $('sessionFilter').addEventListener('input', renderSidebar);
  $('newSessionBtn').addEventListener('click', createNewSession);
  $('openProvidersBtn').addEventListener('click', () => openProvidersModal());
  $('closeProviderDialog').addEventListener('click', () => {
    if (state.activeAuthFlow?.flowId) {
      rpc('provider.auth.cancel', { flowId: state.activeAuthFlow.flowId }).catch(() => {});
    }
    $('providerDialog').close();
  });

  $('quickCompactBtn').addEventListener('click', () => executeSlash('/compact'));
  $('topModelBtn').addEventListener('click', () => {
    $('composerInput').value = '/model ';
    $('composerInput').focus();
    updateAutocomplete();
  });
  $('pillModel').addEventListener('click', () => {
    $('composerInput').value = '/model ';
    $('composerInput').focus();
    updateAutocomplete();
  });
  $('pillEffort').addEventListener('click', () => {
    $('composerInput').value = '/reasoning ';
    $('composerInput').focus();
    updateAutocomplete();
  });
  $('pillApproval').addEventListener('click', () => {
    state.approvalMode = state.approvalMode === 'confirm' ? 'auto' : 'confirm';
    $('pillApproval').textContent = state.approvalMode;
  });

  const input = $('composerInput');
  input.addEventListener('input', () => {
    autoResize(input);
    updateAutocomplete();
  });
  input.addEventListener('keydown', (e) => {
    if (state.acOpen) {
      if (e.key === 'ArrowDown') { e.preventDefault(); state.acIndex = (state.acIndex + 1) % state.acItems.length; return highlightAc(); }
      if (e.key === 'ArrowUp') { e.preventDefault(); state.acIndex = (state.acIndex - 1 + state.acItems.length) % state.acItems.length; return highlightAc(); }
      if (e.key === 'Tab') { e.preventDefault(); return applyAcItem(state.acItems[state.acIndex], false); }
      if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); return applyAcItem(state.acItems[state.acIndex], true); }
      if (e.key === 'Escape') { e.preventDefault(); return closeAc(); }
    }
    if (e.key === 'Enter' && !e.shiftKey) {
      e.preventDefault();
      submitComposer();
    }
  });
  $('sendBtn').addEventListener('click', submitComposer);

  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape' && state.busy) {
      e.preventDefault();
      cancelTurn();
    } else if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'b') {
      e.preventDefault();
      toggleSidebar();
    } else if ((e.metaKey || e.ctrlKey) && e.key === '.') {
      e.preventDefault();
      toggleStats();
    } else if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'n') {
      e.preventDefault();
      createNewSession();
    }
  });

  connect();
})();
