(() => {
  'use strict';

  const SLASH_COMMANDS = [
    { cmd: '/model',     desc: 'Switch active model', argHint: '<provider/model>' },
    { cmd: '/reasoning', desc: 'Set reasoning effort', argHint: '<effort>' },
    { cmd: '/compact',   desc: 'Compact older context', argHint: '[focus]' },
    { cmd: '/rename',    desc: 'Rename current chat', argHint: '<title>' },
    { cmd: '/provider',  desc: 'Connect, test, or disconnect providers', argHint: 'list|add|remove|test' },
    { cmd: '/clear',     desc: 'Start a fresh session', argHint: '' },
    { cmd: '/sessions',  desc: 'Toggle session sidebar', argHint: '' },
    { cmd: '/stats',     desc: 'Toggle context & stats card', argHint: '' },
    { cmd: '/help',      desc: 'Show shortcuts and commands', argHint: '' },
  ];

  const PAGE_LIMIT = 6;
  const PREF_WIDTH = 'glue.web.sidebarWidth';
  const PREF_GROUP = 'glue.web.groupBy';
  const PREF_DENSITY = 'glue.web.density';

  function loadPref(key, fallback) {
    try { return localStorage.getItem(key) || fallback; } catch { return fallback; }
  }
  function savePref(key, value) {
    try { localStorage.setItem(key, String(value)); } catch { /* ignore */ }
  }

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
    autoScroll: true,
    sidebarCollapsed: false,
    statsCollapsed: false,
    groupBy: loadPref(PREF_GROUP, 'workspace') === 'day' ? 'day' : 'workspace',
    density: loadPref(PREF_DENSITY, 'compact') === 'detailed' ? 'detailed' : 'compact',
    expandedByMode: { workspace: new Set(), day: new Set(['Today', 'Yesterday']) },
    expandedInitialized: false,
    expandedLimits: new Set(),
    editingRowId: null,
    confirmDeleteId: null,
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
  let suppressScrollSync = false;
  const STICKY_BOTTOM_EPSILON = 24;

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
    if (!state.expandedInitialized) {
      state.expandedInitialized = true;
      state.expandedByMode.workspace.add(state.workspaceName);
      const activeMeta = state.sessions.find((s) => s.id === state.activeSessionId);
      if (activeMeta?.workspace) state.expandedByMode.workspace.add(activeMeta.workspace);
    }
    if (boot.messages) state.messages = boot.messages;
    if (boot.touchedFiles) state.touchedFiles = boot.touchedFiles;
    renderAll();
  }

  async function renameSession(sessionId, title) {
    const clean = (title || '').trim();
    if (!sessionId || !clean) return;
    try {
      const res = await rpc('session.rename', { sessionId, title: clean });
      if (res.sessions) state.sessions = res.sessions;
      renderAll();
    } catch (err) {
      addNotice(`Could not rename session: ${err.message}`, true);
    }
  }

  async function deleteSession(sessionId) {
    if (state.busy || !sessionId) return;
    try {
      const wasActive = sessionId === state.activeSessionId;
      const res = await rpc('session.delete', { sessionId });
      if (res.sessions) state.sessions = res.sessions;
      if (wasActive) {
        state.activeSessionId = null;
        state.messages = [];
        state.touchedFiles = [];
        state.pendingApproval = null;
        activeAssistant = null;
        state.usage = { ...state.usage, input: 0, output: 0, cacheRead: 0, reasoning: 0, turns: 0, ctxUsed: 0 };
      }
      state.confirmDeleteId = null;
      renderAll();
    } catch (err) {
      addNotice(`Could not delete session: ${err.message}`, true);
    }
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
      state.autoScroll = true;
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
        break;
      }
      case 'turn.text': {
        const a = ensureAssistant();
        a.text += (p.text || '');
        renderTranscript();
        break;
      }
      case 'turn.tool_pending': {
        const a = ensureAssistant();
        if (!a.tools.find((t) => t.id === p.callId)) {
          a.tools.push({ id: p.callId, name: p.name, arg: '', status: 'pending', output: '', diff: null });
          renderTranscript();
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
    state.autoScroll = true;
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
      if (res.sessions) state.sessions = res.sessions;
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

  function shortSuffix(id) {
    const parts = String(id || '').split('-');
    return parts[parts.length - 1] || String(id || '').slice(-6);
  }

  function displaySessionTitle(s) {
    if (s.title && s.title.trim()) return { text: s.title.trim(), untitled: false };
    if (s.preview && s.preview.trim()) return { text: s.preview.trim(), untitled: false };
    const suffix = shortSuffix(s.id);
    return { text: `Untitled · ${suffix}`, untitled: true, suffix };
  }

  function dayBucketFor(iso) {
    if (!iso) return { key: 'Older', sortOrder: -1 };
    const d = new Date(iso);
    if (Number.isNaN(d.getTime())) return { key: 'Older', sortOrder: -1 };
    const now = new Date();
    const startOfToday = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
    const startOfDay = new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime();
    const diffDays = Math.round((startOfToday - startOfDay) / 86400000);
    if (diffDays <= 0) return { key: 'Today', sortOrder: startOfDay };
    if (diffDays === 1) return { key: 'Yesterday', sortOrder: startOfDay };
    const sameYear = d.getFullYear() === now.getFullYear();
    const key = d.toLocaleDateString(undefined, sameYear
      ? { month: 'short', day: 'numeric' }
      : { month: 'short', day: 'numeric', year: 'numeric' });
    return { key, sortOrder: startOfDay };
  }

  function groupIconSvg(mode) {
    if (mode === 'day') {
      return '<svg width="11" height="11" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.3" aria-hidden="true"><rect x="2.5" y="3" width="11" height="10.5" rx="1.5"/><path d="M2.5 6.5h11M5.5 1.8v2.2M10.5 1.8v2.2"/></svg>';
    }
    return '<svg width="12" height="12" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.3" aria-hidden="true"><path d="M2 4.5A1.5 1.5 0 0 1 3.5 3h3l1.5 1.5h4.5A1.5 1.5 0 0 1 14 6v6a1.5 1.5 0 0 1-1.5 1.5h-9A1.5 1.5 0 0 1 2 12V4.5z"/></svg>';
  }

  function renderSidebar() {
    const filter = $('sessionFilter').value.trim().toLowerCase();
    const mode = state.groupBy;
    const expandedSet = state.expandedByMode[mode];
    const grouped = new Map();
    const daySortKey = new Map();

    let ordered = [...state.sessions];
    if (mode === 'workspace') {
      ordered.sort((a, b) => {
        const aCur = (a.workspace || state.workspaceName) === state.workspaceName ? 0 : 1;
        const bCur = (b.workspace || state.workspaceName) === state.workspaceName ? 0 : 1;
        if (aCur !== bCur) return aCur - bCur;
        return (b.startTime || '').localeCompare(a.startTime || '');
      });
    } else {
      ordered.sort((a, b) => (b.startTime || '').localeCompare(a.startTime || ''));
    }

    let matchedCount = 0;
    for (const s of ordered) {
      const wsName = s.workspace || state.workspaceName;
      const dt = displaySessionTitle(s);
      const bucket = dayBucketFor(s.startTime);
      const hay = `${dt.text} ${wsName} ${s.modelRef || ''} ${bucket.key} ${s.id}`.toLowerCase();
      if (filter && !hay.includes(filter)) continue;
      matchedCount++;
      const key = mode === 'workspace' ? wsName : bucket.key;
      if (!grouped.has(key)) {
        grouped.set(key, []);
        daySortKey.set(key, bucket.sortOrder);
      }
      grouped.get(key).push(s);
    }

    $('subbarGroupLabel').textContent = mode === 'workspace' ? 'project' : 'day';
    $('subbarDensityLabel').textContent = state.density;
    $('subbarCountLabel').textContent = String(matchedCount);

    const list = $('sessionList');
    list.innerHTML = '';

    if (matchedCount === 0) {
      list.innerHTML = `<div class="sidebar-empty">${filter ? 'No matching sessions.' : 'No saved sessions yet.'}</div>`;
      return;
    }

    const entries = [...grouped.entries()];
    if (mode === 'day') {
      entries.sort((a, b) => (daySortKey.get(b[0]) ?? -1) - (daySortKey.get(a[0]) ?? -1));
    }

    for (const [key, items] of entries) {
      const isHighlight = mode === 'workspace' ? key === state.workspaceName : key === 'Today';
      const isOpen = filter ? true : expandedSet.has(key);
      const limitKey = `${mode}:${key}`;

      const group = document.createElement('div');
      group.className = 'tree-group' + (isOpen ? ' open' : '');

      const folderBtn = document.createElement('button');
      folderBtn.type = 'button';
      folderBtn.className = 'tree-folder' + (isHighlight ? ' is-current' : '');
      folderBtn.setAttribute('aria-expanded', String(isOpen));
      folderBtn.innerHTML = `
        <span class="tree-chev" aria-hidden="true">
          <svg width="9" height="9" viewBox="0 0 12 12" fill="none" stroke="currentColor" stroke-width="1.6">
            <path d="M4 2.5L8 6l-4 3.5" />
          </svg>
        </span>
        <span class="tree-folder-icon">${groupIconSvg(mode)}</span>
        <span class="tree-folder-name">${escapeHtml(key)}</span>
        ${mode === 'workspace' && isHighlight ? '<span class="tree-current-tag">cwd</span>' : ''}
        <span class="tree-count num">${items.length}</span>
      `;
      folderBtn.addEventListener('click', () => {
        if (expandedSet.has(key)) expandedSet.delete(key);
        else expandedSet.add(key);
        renderSidebar();
      });
      group.appendChild(folderBtn);

      const children = document.createElement('div');
      children.className = 'tree-children';

      const showAll = Boolean(filter) || state.expandedLimits.has(limitKey);
      const visible = showAll ? items : items.slice(0, PAGE_LIMIT);
      for (const s of visible) children.appendChild(buildSessionRow(s, mode));

      if (!showAll && items.length > PAGE_LIMIT) {
        const more = document.createElement('button');
        more.type = 'button';
        more.className = 'tree-more-btn';
        more.textContent = `Show ${items.length - PAGE_LIMIT} more…`;
        more.addEventListener('click', () => {
          state.expandedLimits.add(limitKey);
          renderSidebar();
        });
        children.appendChild(more);
      }

      group.appendChild(children);
      list.appendChild(group);
    }
  }

  function buildSessionRow(s, mode) {
    const wsName = s.workspace || state.workspaceName;
    const shortModel = (s.modelRef || '').split('/').pop() || '—';
    const dt = displaySessionTitle(s);
    const row = document.createElement('div');
    row.className = 'tree-row'
      + (s.id === state.activeSessionId ? ' active' : '')
      + (s.id === state.confirmDeleteId ? ' confirming-delete' : '');
    row.setAttribute('role', 'treeitem');
    row.title = `${dt.text}\n${wsName} · ${s.modelRef || '—'} · ${s.relativeTime || ''}`;

    if (state.editingRowId === s.id) {
      const inp = document.createElement('input');
      inp.type = 'text';
      inp.className = 'row-rename-input';
      inp.value = (s.title && s.title.trim()) || (s.preview && s.preview.trim()) || '';
      inp.placeholder = 'Chat title…';
      let settled = false;
      const finish = (save) => {
        if (settled) return;
        settled = true;
        const next = inp.value.trim();
        state.editingRowId = null;
        if (save && next && next !== (s.title || '').trim()) {
          renameSession(s.id, next);
        } else {
          renderSidebar();
        }
      };
      inp.addEventListener('keydown', (e) => {
        if (e.key === 'Enter') { e.preventDefault(); finish(true); }
        if (e.key === 'Escape') { e.preventDefault(); finish(false); }
      });
      inp.addEventListener('blur', () => finish(true));
      row.appendChild(inp);
      requestAnimationFrame(() => { inp.focus(); inp.select(); });
      return row;
    }

    const titleHtml = dt.untitled
      ? `Untitled <span class="untitled-id">· ${escapeHtml(dt.suffix)}</span>`
      : escapeHtml(dt.text);

    const main = document.createElement('div');
    main.className = 'tree-row-main';
    const rightIdleHtml = mode === 'day'
      ? `<span class="tree-row-right-idle"><span class="tree-row-ws-pill">${escapeHtml(wsName)}</span><span class="tree-row-time num">${escapeHtml(s.relativeTime || '')}</span></span>`
      : `<span class="tree-row-right-idle"><span class="tree-row-time num">${escapeHtml(s.relativeTime || '')}</span></span>`;
    main.innerHTML = `
      <span class="tree-row-title${dt.untitled ? ' untitled' : ''}">${titleHtml}</span>
      ${rightIdleHtml}
    `;

    const actions = document.createElement('span');
    actions.className = 'tree-row-actions';
    if (state.confirmDeleteId === s.id) {
      actions.innerHTML = `
        <span class="delete-confirm-label">Delete?</span>
        <button type="button" class="row-act-btn ok" data-act="confirm-del" title="Confirm delete" aria-label="Confirm delete">✓</button>
        <button type="button" class="row-act-btn" data-act="cancel-del" title="Cancel" aria-label="Cancel delete">✕</button>
      `;
    } else {
      actions.innerHTML = `
        <button type="button" class="row-act-btn" data-act="rename" title="Rename (double-click)" aria-label="Rename chat">
          <svg width="11" height="11" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.4" aria-hidden="true">
            <path d="M11.5 2.5l2 2-8.5 8.5H3v-2l8.5-8.5z" />
          </svg>
        </button>
        <button type="button" class="row-act-btn danger" data-act="delete" title="Delete session" aria-label="Delete session">
          <svg width="11" height="11" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" aria-hidden="true">
            <path d="M4.5 4.5l7 7M11.5 4.5l-7 7" />
          </svg>
        </button>
      `;
    }

    actions.addEventListener('click', (e) => {
      const btn = e.target.closest('button');
      if (!btn) return;
      e.stopPropagation();
      const act = btn.dataset.act;
      if (act === 'rename') {
        state.confirmDeleteId = null;
        state.editingRowId = s.id;
        renderSidebar();
      } else if (act === 'delete') {
        state.confirmDeleteId = s.id;
        renderSidebar();
      } else if (act === 'cancel-del') {
        state.confirmDeleteId = null;
        renderSidebar();
      } else if (act === 'confirm-del') {
        deleteSession(s.id);
      }
    });
    main.appendChild(actions);
    row.appendChild(main);

    const sub = document.createElement('div');
    sub.className = 'tree-row-sub';
    sub.innerHTML = `
      <span class="tree-row-sub-left">
        ${mode === 'day' ? `<span class="tree-row-ws-pill">${escapeHtml(wsName)}</span>` : ''}
        <span class="tree-row-model">${escapeHtml(shortModel)}</span>
      </span>
      <span class="tree-row-time num">${escapeHtml(s.relativeTime || '')}</span>
    `;
    row.appendChild(sub);

    row.addEventListener('click', () => {
      if (state.confirmDeleteId && state.confirmDeleteId !== s.id) {
        state.confirmDeleteId = null;
      }
      loadSession(s.id);
    });
    row.addEventListener('dblclick', (e) => {
      e.stopPropagation();
      state.confirmDeleteId = null;
      state.editingRowId = s.id;
      renderSidebar();
    });

    return row;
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
    $('crumbWorkspace').textContent = activeMeta?.workspace || state.workspaceName;
    $('crumbTitle').textContent = activeMeta ? displaySessionTitle(activeMeta).text : 'New session';
    $('crumbTitleBtn').disabled = !activeMeta;
    $('crumbTitleBtn').title = activeMeta ? 'Click to rename chat (F2)' : 'Send a message to start a session';
    $('topModelText').textContent = `${shortModel} · ${state.activeEffort}`;
    $('pillModel').textContent = state.activeModel || 'no model';
    $('pillEffort').textContent = `effort: ${state.activeEffort}`;
    $('pillApproval').textContent = state.approvalMode;
    updateTopDot();
    updateSendButton();

    const sc = $('transcriptScroll');
    const prevScrollTop = sc.scrollTop;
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

    // Sticky-to-bottom invariant: only follow new output when stickied at bottom.
    // Otherwise restore the exact scrollTop so reading history never jumps.
    applyScrollPosition(state.autoScroll ? sc.scrollHeight : prevScrollTop);
    updateScrollBottomButton();
  }

  function isAtBottom(sc) {
    return sc.scrollHeight - sc.scrollTop - sc.clientHeight <= STICKY_BOTTOM_EPSILON;
  }

  function applyScrollPosition(top) {
    const sc = $('transcriptScroll');
    suppressScrollSync = true;
    sc.scrollTop = top;
    requestAnimationFrame(() => { suppressScrollSync = false; });
  }

  function updateScrollBottomButton() {
    const sc = $('transcriptScroll');
    const scrollable = sc.scrollHeight - sc.clientHeight > STICKY_BOTTOM_EPSILON;
    $('scrollBottomBtn').classList.toggle('hidden', state.autoScroll || !scrollable);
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
    state.autoScroll = true;
    const sc = $('transcriptScroll');
    applyScrollPosition(sc.scrollHeight);
    updateScrollBottomButton();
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

  /* ─── Sidebar View Menu, Resize, Breadcrumb Rename ──────────────────── */
  function applyDensityClass() {
    document.body.classList.toggle('density-compact', state.density === 'compact');
    document.body.classList.toggle('density-detailed', state.density === 'detailed');
    $('viewMenu').querySelectorAll('[data-group]').forEach((b) => {
      const sel = b.dataset.group === state.groupBy;
      b.classList.toggle('selected', sel);
      b.setAttribute('aria-checked', String(sel));
    });
    $('viewMenu').querySelectorAll('[data-density]').forEach((b) => {
      const sel = b.dataset.density === state.density;
      b.classList.toggle('selected', sel);
      b.setAttribute('aria-checked', String(sel));
    });
  }

  function setSidebarWidth(px, persist = true) {
    const clamped = Math.max(200, Math.min(480, Math.round(px)));
    document.documentElement.style.setProperty('--sidebar-w', `${clamped}px`);
    $('widthBadge').textContent = `${clamped}px`;
    if (persist) savePref(PREF_WIDTH, clamped);
  }

  function positionViewMenuFallback(anchor) {
    if (CSS.supports && CSS.supports('position-area: block-end')) return;
    const rect = anchor.getBoundingClientRect();
    const menu = $('viewMenu');
    const menuW = 204;
    const left = Math.max(8, Math.min(window.innerWidth - menuW - 8, rect.right - menuW));
    const top = Math.min(window.innerHeight - 210, rect.bottom + 5);
    menu.style.left = `${left}px`;
    menu.style.top = `${top}px`;
  }

  function toggleViewMenu(anchor) {
    const menu = $('viewMenu');
    const trigger = anchor || $('viewMenuBtn');
    const isOpen = menu.matches(':popover-open');
    if (isOpen) {
      menu.hidePopover();
    } else {
      positionViewMenuFallback(trigger);
      try {
        menu.showPopover({ source: trigger });
      } catch (_) {
        menu.showPopover();
      }
    }
  }

  function startBreadcrumbRename() {
    const active = state.sessions.find((s) => s.id === state.activeSessionId);
    if (!active) return;
    const btn = $('crumbTitleBtn');
    const inp = $('crumbTitleInput');
    btn.classList.add('hidden');
    inp.classList.remove('hidden');
    inp.value = (active.title && active.title.trim()) || (active.preview && active.preview.trim()) || '';
    inp.placeholder = 'Chat title…';
    inp.focus();
    inp.select();
  }

  let breadcrumbRenameSettling = false;
  function finishBreadcrumbRename(save) {
    if (breadcrumbRenameSettling) return;
    const btn = $('crumbTitleBtn');
    const inp = $('crumbTitleInput');
    if (inp.classList.contains('hidden')) return;
    breadcrumbRenameSettling = true;
    const active = state.sessions.find((s) => s.id === state.activeSessionId);
    const next = inp.value.trim();
    inp.classList.add('hidden');
    btn.classList.remove('hidden');
    breadcrumbRenameSettling = false;
    if (save && active && next && next !== (active.title || '').trim()) {
      renameSession(active.id, next);
    }
  }

  /* ─── Event Wiring ──────────────────────────────────────────────────── */
  $('toggleSidebar').addEventListener('click', toggleSidebar);
  $('crumbWorkspace').addEventListener('click', toggleSidebar);
  $('crumbTitleBtn').addEventListener('click', startBreadcrumbRename);
  $('crumbTitleInput').addEventListener('keydown', (e) => {
    if (e.key === 'Enter') { e.preventDefault(); finishBreadcrumbRename(true); }
    if (e.key === 'Escape') { e.preventDefault(); finishBreadcrumbRename(false); }
  });
  $('crumbTitleInput').addEventListener('blur', () => finishBreadcrumbRename(true));

  $('viewMenuBtn').addEventListener('click', () => toggleViewMenu($('viewMenuBtn')));
  $('subbarViewTrigger').addEventListener('click', () => toggleViewMenu($('subbarViewTrigger')));
  $('viewMenu').addEventListener('toggle', (e) => {
    const open = e.newState === 'open';
    $('viewMenuBtn').setAttribute('aria-expanded', String(open));
    $('viewMenuBtn').classList.toggle('open', open);
  });
  $('viewMenu').addEventListener('click', (e) => {
    const item = e.target.closest('.view-menu-item');
    if (!item) return;
    if (item.dataset.group) {
      state.groupBy = item.dataset.group;
      savePref(PREF_GROUP, state.groupBy);
      applyDensityClass();
      renderSidebar();
    } else if (item.dataset.density) {
      state.density = item.dataset.density;
      savePref(PREF_DENSITY, state.density);
      applyDensityClass();
      renderSidebar();
    }
  });

  // Fallback arrow-key navigation inside the view menu when native focusgroup is unavailable
  if (!('focusGroup' in HTMLElement.prototype)) {
    const menuInner = $('viewMenu').querySelector('[focusgroup~="menu"]');
    if (menuInner) {
      menuInner.setAttribute('role', 'menu');
      menuInner.addEventListener('keydown', (e) => {
        if (!['ArrowDown', 'ArrowUp', 'Home', 'End'].includes(e.key)) return;
        const items = [...menuInner.querySelectorAll('button')];
        const cur = items.indexOf(document.activeElement);
        if (cur < 0) return;
        const next = e.key === 'Home' ? 0 : e.key === 'End' ? items.length - 1
          : (cur + (e.key === 'ArrowUp' ? -1 : 1) + items.length) % items.length;
        e.preventDefault();
        items[next].focus({ preventScroll: true });
      });
    }
  }

  $('collapseAllBtn').addEventListener('click', () => {
    const expandedSet = state.expandedByMode[state.groupBy];
    if (expandedSet.size > 0) {
      expandedSet.clear();
    } else {
      expandedSet.add(state.groupBy === 'workspace' ? state.workspaceName : 'Today');
    }
    renderSidebar();
  });

  const resizeHandle = $('resizeHandle');
  resizeHandle.addEventListener('pointerdown', (e) => {
    e.preventDefault();
    $('shell').classList.add('resizing');
    const onMove = (ev) => setSidebarWidth(ev.clientX, false);
    const onUp = (ev) => {
      $('shell').classList.remove('resizing');
      setSidebarWidth(ev.clientX, true);
      window.removeEventListener('pointermove', onMove);
      window.removeEventListener('pointerup', onUp);
    };
    window.addEventListener('pointermove', onMove);
    window.addEventListener('pointerup', onUp);
  });
  resizeHandle.addEventListener('dblclick', () => setSidebarWidth(272, true));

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
    } else if (e.key === 'F2' && state.activeSessionId) {
      e.preventDefault();
      startBreadcrumbRename();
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

  $('transcriptScroll').addEventListener('scroll', () => {
    if (suppressScrollSync) return;
    const sc = $('transcriptScroll');
    state.autoScroll = isAtBottom(sc);
    updateScrollBottomButton();
  }, { passive: true });
  $('scrollBottomBtn').addEventListener('click', scrollBottom);

  const savedWidth = Number(loadPref(PREF_WIDTH, '272'));
  if (Number.isFinite(savedWidth) && savedWidth >= 200) {
    setSidebarWidth(savedWidth, false);
  }
  applyDensityClass();
  connect();
})();
