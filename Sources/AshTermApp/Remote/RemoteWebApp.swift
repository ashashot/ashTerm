// The phone app ashTerm serves: one page, no build step, no outside requests.
// Added to the home screen it opens full screen like an app.
enum RemoteWebApp {
    static let manifest = #"""
    {
      "name": "ashTerm Remote",
      "short_name": "ashTerm",
      "start_url": "/",
      "display": "standalone",
      "background_color": "#000000",
      "theme_color": "#000000",
      "icons": [{ "src": "/icon.png", "sizes": "180x180", "type": "image/png" }]
    }
    """#

    static let html = #"""
    <!DOCTYPE html>
    <html lang="en">
    <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover, interactive-widget=resizes-content">
    <meta name="apple-mobile-web-app-capable" content="yes">
    <meta name="mobile-web-app-capable" content="yes">
    <meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
    <meta name="apple-mobile-web-app-title" content="ashTerm">
    <meta name="theme-color" content="#f2f2f7" media="(prefers-color-scheme: light)">
    <meta name="theme-color" content="#000000" media="(prefers-color-scheme: dark)">
    <link rel="manifest" href="/manifest.webmanifest">
    <link rel="apple-touch-icon" href="/apple-touch-icon.png">
    <title>ashTerm</title>
    <style>
    :root {
      --bg: #f2f2f7; --card: #ffffff; --text: #000; --muted: #6e6e73; --line: rgba(60,60,67,.18);
      --accent: #0a84ff; --mine: #0a84ff; --mine-text: #fff; --theirs: #e9e9eb; --ok: #30a14e; --bad: #ff3b30;
      --warn: #ff9f0a; --term: #1c1c1e; --term-text: #e5e5e7;
      --top: env(safe-area-inset-top); --bottom: env(safe-area-inset-bottom);
    }
    @media (prefers-color-scheme: dark) {
      :root { --bg: #000; --card: #1c1c1e; --text: #fff; --muted: #98989f; --line: rgba(84,84,88,.6);
        --theirs: #26262a; --term: #0d0d0f; }
    }
    * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
    html, body { margin: 0; height: 100%; background: var(--bg); color: var(--text);
      font: 16px/1.35 -apple-system, BlinkMacSystemFont, "SF Pro Text", system-ui, sans-serif; }
    body { display: flex; flex-direction: column; overflow: hidden; }
    button { font: inherit; color: inherit; background: none; border: 0; padding: 0; cursor: pointer; }
    header { padding: calc(var(--top) + 10px) 16px 10px; display: flex; align-items: center; gap: 8px;
      background: color-mix(in srgb, var(--bg) 85%, transparent); backdrop-filter: blur(20px);
      -webkit-backdrop-filter: blur(20px); border-bottom: .5px solid var(--line); min-height: 52px; }
    header h1 { font-size: 17px; font-weight: 600; margin: 0; flex: 1; text-align: center;
      white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
    header .side { width: 72px; display: flex; }
    header .side.right { justify-content: flex-end; }
    .back { color: var(--accent); font-size: 17px; }
    .dot { width: 8px; height: 8px; border-radius: 50%; background: var(--ok); display: inline-block; }
    .dot.off { background: var(--bad); }
    main { flex: 1; overflow-y: auto; -webkit-overflow-scrolling: touch; }
    nav { display: flex; border-top: .5px solid var(--line); padding-bottom: var(--bottom);
      background: color-mix(in srgb, var(--bg) 85%, transparent); backdrop-filter: blur(20px);
      -webkit-backdrop-filter: blur(20px); }
    nav button { flex: 1; padding: 8px 0 6px; font-size: 11px; color: var(--muted); display: flex;
      flex-direction: column; align-items: center; gap: 2px; position: relative; }
    nav button.active { color: var(--accent); }
    nav svg { width: 26px; height: 26px; }
    .badge { position: absolute; top: 3px; left: calc(50% + 6px); background: var(--bad); color: #fff;
      font-size: 11px; font-weight: 600; border-radius: 9px; min-width: 18px; height: 18px; padding: 0 5px;
      display: flex; align-items: center; justify-content: center; }
    .list { margin: 16px; background: var(--card); border-radius: 12px; overflow: hidden; }
    .row { display: flex; align-items: center; gap: 12px; padding: 12px 16px; width: 100%; text-align: left;
      border-bottom: .5px solid var(--line); }
    .row:last-child { border-bottom: 0; }
    .row:active { background: var(--line); }
    .row .body { flex: 1; min-width: 0; }
    .row .title { font-weight: 600; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
    .row .sub { color: var(--muted); font-size: 14px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
    .row .meta { color: var(--muted); font-size: 13px; text-align: right; flex-shrink: 0; }
    .avatar { width: 40px; height: 40px; border-radius: 50%; background: var(--accent); color: #fff;
      display: flex; align-items: center; justify-content: center; font-weight: 600; flex-shrink: 0; }
    .pill { display: inline-block; font-size: 12px; padding: 1px 7px; border-radius: 9px; background: var(--line); color: var(--muted); }
    .pill.attention { background: var(--warn); color: #000; }
    .pill.working { background: color-mix(in srgb, var(--accent) 25%, transparent); color: var(--accent); }
    .empty { text-align: center; color: var(--muted); padding: 64px 32px; }
    .empty h2 { color: var(--text); font-size: 20px; margin: 0 0 8px; }
    .section-title { margin: 20px 32px -8px; font-size: 13px; color: var(--muted); text-transform: uppercase; }
    .card { margin: 16px; background: var(--card); border-radius: 12px; padding: 14px 16px; }
    .card .title { font-weight: 600; }
    .card .q { margin: 8px 0 12px; }
    .card .meta { color: var(--muted); font-size: 13px; }
    .actions { display: flex; gap: 10px; }
    .btn { flex: 1; padding: 11px; border-radius: 10px; font-weight: 600; text-align: center; }
    .btn.ok { background: var(--ok); color: #fff; }
    .btn.bad { background: color-mix(in srgb, var(--bad) 15%, transparent); color: var(--bad); }
    .btn.plain { background: var(--line); }
    .btn:disabled { opacity: .4; }
    .chat { padding: 12px 12px 4px; display: flex; flex-direction: column; gap: 10px; }
    .msg { max-width: 85%; display: flex; flex-direction: column; }
    .msg.mine { align-self: flex-end; align-items: flex-end; }
    .msg .who { font-size: 12px; color: var(--muted); margin: 0 6px 3px; }
    .msg .bubble { padding: 8px 12px; border-radius: 18px; background: var(--theirs); white-space: pre-wrap;
      word-wrap: break-word; overflow-wrap: anywhere; user-select: text; -webkit-user-select: text; }
    .msg.mine .bubble { background: var(--mine); color: var(--mine-text); }
    .msg .status { font-size: 11px; color: var(--muted); margin: 3px 6px 0; }
    .composer { border-top: .5px solid var(--line); padding: 8px 10px calc(8px + var(--bottom)); background: var(--bg); }
    .composer select { width: 100%; margin-bottom: 8px; font: inherit; font-size: 15px; padding: 6px 8px;
      border-radius: 8px; border: .5px solid var(--line); background: var(--card); color: var(--text); }
    .composer .line { display: flex; gap: 8px; align-items: flex-end; }
    .composer textarea, .composer input { flex: 1; font: inherit; font-size: 16px; padding: 8px 14px; border-radius: 20px;
      border: .5px solid var(--line); background: var(--card); color: var(--text); resize: none; max-height: 140px; outline: none; }
    .send { width: 36px; height: 36px; border-radius: 50%; background: var(--accent); color: #fff;
      display: flex; align-items: center; justify-content: center; flex-shrink: 0; }
    .send:disabled { opacity: .35; }
    .screen { margin: 0; padding: 10px; background: var(--term); color: var(--term-text); font: 11px/1.25 ui-monospace, Menlo, monospace;
      white-space: pre; overflow-x: auto; min-height: 100%; user-select: text; -webkit-user-select: text; }
    .keys { display: flex; gap: 6px; overflow-x: auto; padding: 0 0 8px; }
    .keys button { padding: 6px 12px; border-radius: 8px; background: var(--card); border: .5px solid var(--line);
      font-size: 14px; flex-shrink: 0; font-family: ui-monospace, Menlo, monospace; }
    .notice { font-size: 13px; color: var(--muted); text-align: center; padding: 4px 0 8px; }
    .toast { position: fixed; left: 16px; right: 16px; bottom: calc(80px + var(--bottom)); background: var(--text); color: var(--bg);
      padding: 12px 16px; border-radius: 12px; font-size: 15px; opacity: 0; transition: opacity .2s; pointer-events: none; }
    .toast.show { opacity: .92; }
    .hidden { display: none !important; }
    </style>
    </head>
    <body>
    <header>
      <div class="side"><button id="back" class="back hidden">‹ Back</button></div>
      <h1 id="title">ashTerm</h1>
      <div class="side right"><span id="conn" class="dot off" title="Connection"></span></div>
    </header>
    <main id="main"></main>
    <div id="composer"></div>
    <nav id="nav">
      <button data-tab="chats" class="active">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M21 12a8 8 0 0 1-11.6 7.1L4 20l1-4.4A8 8 0 1 1 21 12z"/></svg>
        Chats</button>
      <button data-tab="approvals">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3l8 3v6c0 4.5-3.4 8.3-8 9-4.6-.7-8-4.5-8-9V6l8-3z"/><path d="M8.5 12l2.5 2.5 4.5-5"/></svg>
        Approvals<span id="badge" class="badge hidden"></span></button>
      <button data-tab="sessions">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="4" width="18" height="16" rx="3"/><path d="M7 9l3 3-3 3M12 15h5"/></svg>
        Sessions</button>
    </nav>
    <div id="toast" class="toast"></div>
    <script>
    "use strict";
    const $ = (id) => document.getElementById(id);
    const KEY = "ashterm.token";

    // The pairing link carries the token in the fragment; keep it and clear the address bar.
    (function pair() {
      const match = location.hash.match(/token=([A-Za-z0-9_-]+)/);
      if (match) {
        localStorage.setItem(KEY, match[1]);
        history.replaceState(null, "", location.pathname);
      }
    })();

    let state = null;
    let view = { tab: "chats" };     // { tab, project?, session? }
    let chat = { project: null, messages: [], to: "" };
    let screenText = "";
    let timer = null;

    function token() { return localStorage.getItem(KEY); }

    async function api(path, body) {
      const options = { headers: { "Authorization": "Bearer " + token() } };
      if (body !== undefined) {
        options.method = "POST";
        options.headers["Content-Type"] = "application/json";
        options.body = JSON.stringify(body);
      }
      let response;
      try {
        response = await fetch(path, options);
      } catch (error) {
        setOnline(false);
        throw error;
      }
      setOnline(true);
      if (response.status === 401) {
        localStorage.removeItem(KEY);
        render();
        throw new Error("not paired");
      }
      if (response.status === 204) return null;
      const data = await response.json();
      if (!response.ok) throw new Error(data.error || ("Error " + response.status));
      return data;
    }

    function setOnline(online) { $("conn").classList.toggle("off", !online); }

    function toast(text) {
      const element = $("toast");
      element.textContent = text;
      element.classList.add("show");
      clearTimeout(toast.timer);
      toast.timer = setTimeout(() => element.classList.remove("show"), 2600);
    }

    function el(tag, attributes, ...children) {
      const node = document.createElement(tag);
      for (const [key, value] of Object.entries(attributes || {})) {
        if (key === "class") node.className = value;
        else if (key.startsWith("on")) node.addEventListener(key.slice(2), value);
        else if (value !== undefined && value !== null && value !== false) node.setAttribute(key, value);
      }
      for (const child of children.flat()) {
        if (child === null || child === undefined || child === false) continue;
        node.append(child instanceof Node ? child : document.createTextNode(String(child)));
      }
      return node;
    }

    function ago(iso) {
      const seconds = Math.max(0, (Date.now() - new Date(iso).getTime()) / 1000);
      if (seconds < 60) return "now";
      if (seconds < 3600) return Math.floor(seconds / 60) + "m";
      if (seconds < 86400) return Math.floor(seconds / 3600) + "h";
      return new Date(iso).toLocaleDateString(undefined, { month: "short", day: "numeric" });
    }

    function time(iso) {
      const date = new Date(iso);
      const today = new Date().toDateString() === date.toDateString();
      return today ? date.toLocaleTimeString(undefined, { hour: "2-digit", minute: "2-digit" })
                   : date.toLocaleString(undefined, { month: "short", day: "numeric", hour: "2-digit", minute: "2-digit" });
    }

    function initials(name) { return (name || "?").replace(/[^\p{L}\p{N}]+/gu, " ").trim().slice(0, 2).toUpperCase() || "?"; }

    function nearBottom(element) { return element.scrollHeight - element.scrollTop - element.clientHeight < 80; }

    // MARK: Rendering

    function render() {
      const main = $("main"), composer = $("composer");
      composer.replaceChildren();
      if (!token()) {
        $("title").textContent = "ashTerm";
        $("back").classList.add("hidden");
        $("nav").classList.add("hidden");
        main.replaceChildren(el("div", { class: "empty" },
          el("h2", {}, "Pair with your Mac"),
          el("p", {}, "On the Mac open ashTerm → Settings → Remote, turn on phone access and scan the QR code with this phone's camera.")));
        return;
      }
      $("nav").classList.remove("hidden");
      for (const button of document.querySelectorAll("nav button")) {
        button.classList.toggle("active", button.dataset.tab === view.tab);
      }
      const waiting = state ? state.approvals.length : 0;
      $("badge").textContent = waiting;
      $("badge").classList.toggle("hidden", waiting === 0);
      $("back").classList.toggle("hidden", !(view.project || view.session));

      if (view.project) return renderChat(main, composer);
      if (view.session) return renderSession(main, composer);
      $("title").textContent = { chats: "Chats", approvals: "Approvals", sessions: "Sessions" }[view.tab];
      if (!state) { main.replaceChildren(el("div", { class: "empty" }, "Connecting…")); return; }
      if (view.tab === "chats") renderProjects(main);
      if (view.tab === "approvals") renderApprovals(main);
      if (view.tab === "sessions") renderSessions(main);
    }

    function renderProjects(main) {
      if (!state.projects.length) {
        main.replaceChildren(el("div", { class: "empty" }, el("h2", {}, "No rooms yet"),
          el("p", {}, "Add agents to a project's room in ashTerm to chat with them here.")));
        return;
      }
      main.replaceChildren(el("div", { class: "list" }, state.projects.map((project) => {
        const last = project.lastMessage;
        const working = project.agents.filter((a) => a.activity === "working").length;
        const sub = last ? (last.mine ? "You: " : last.from.split(" · ")[0] + ": ") + last.text
                         : project.agents.length + " agents";
        return el("button", { class: "row", onclick: () => openProject(project.path) },
          el("div", { class: "avatar" }, initials(project.name)),
          el("div", { class: "body" },
            el("div", { class: "title" }, project.name),
            el("div", { class: "sub" }, sub)),
          el("div", { class: "meta" },
            last ? el("div", {}, ago(last.date)) : null,
            project.waiting ? el("span", { class: "pill attention" }, project.waiting + " waiting")
              : working ? el("span", { class: "pill working" }, working + " working") : null));
      })));
    }

    function renderApprovals(main) {
      if (!state.approvals.length) {
        main.replaceChildren(el("div", { class: "empty" }, el("h2", {}, "Nothing to approve"),
          el("p", {}, "Agents that ask for permission appear here.")));
        return;
      }
      main.replaceChildren(...state.approvals.map((approval) => el("div", { class: "card" },
        el("div", { class: "title" }, approval.title),
        el("div", { class: "meta" }, [approval.room, "waiting " + ago(approval.since)].filter(Boolean).join(" · ")),
        el("div", { class: "q" }, approval.question || "The agent is waiting for you."),
        el("div", { class: "actions" },
          approval.canAnswer ? [
            el("button", { class: "btn ok", onclick: (e) => answer(approval, true, e.currentTarget) }, "Approve"),
            el("button", { class: "btn bad", onclick: (e) => answer(approval, false, e.currentTarget) }, "Reject"),
          ] : null,
          el("button", { class: "btn plain", onclick: () => openSession(approval.sessionID) }, "Open")))));
    }

    function renderSessions(main) {
      if (!state.sessions.length) {
        main.replaceChildren(el("div", { class: "empty" }, el("h2", {}, "No sessions"), el("p", {}, "Nothing is open in ashTerm.")));
        return;
      }
      const labels = { needsAttention: ["needs you", "attention"], waitingForInput: ["waiting", ""], working: ["working", "working"] };
      main.replaceChildren(el("div", { class: "list" }, state.sessions.map((session) => {
        const [text, kind] = labels[session.status] || [null, ""];
        return el("button", { class: "row", onclick: () => openSession(session.id) },
          el("div", { class: "body" },
            el("div", { class: "title" }, session.title),
            el("div", { class: "sub" }, session.detail || session.directory)),
          text ? el("span", { class: "pill " + kind }, text) : null);
      })));
    }

    function currentProject() { return state && state.projects.find((p) => p.path === view.project); }

    function renderChat(main, composer) {
      const project = currentProject();
      $("title").textContent = project ? project.name : "Chat";
      const scroller = main;
      const stick = !scroller.firstChild || nearBottom(scroller) || renderChat.force;
      renderChat.force = false;
      const messages = chat.project === view.project ? chat.messages : [];
      if (!messages.length) {
        main.replaceChildren(el("div", { class: "empty" }, el("h2", {}, "No messages yet"),
          el("p", {}, "Letters between agents and your messages to them appear here.")));
      } else {
        main.replaceChildren(el("div", { class: "chat" }, messages.map((message) => el("div", { class: "msg" + (message.mine ? " mine" : "") },
          el("div", { class: "who" }, message.from + " → " + message.to.join(", ") + " · " + time(message.date)),
          el("div", { class: "bubble" }, message.text),
          message.status ? el("div", { class: "status" }, message.status) : null))));
      }
      if (stick) scroller.scrollTop = scroller.scrollHeight;

      if (!project) return;
      const select = el("select", { onchange: (e) => { chat.to = e.target.value; } },
        el("option", { value: "" }, "Everyone"),
        project.rooms.map((room) => el("optgroup", { label: room.name },
          project.rooms.length > 1 ? el("option", { value: "room:" + room.id }, "Whole room “" + room.name + "”") : null,
          project.agents.filter((a) => a.roomID === room.id).map((agent) =>
            el("option", { value: "agent:" + agent.id }, agent.title + " · " + agent.name + " (" + agent.activity + ")")))));
      select.value = chat.to;
      const input = el("textarea", { rows: 1, placeholder: "Message the agents…", enterkeyhint: "send" });
      input.value = renderChat.draft || "";
      const send = el("button", { class: "send", "aria-label": "Send" }, svgSend());
      const update = () => {
        renderChat.draft = input.value;
        input.style.height = "auto";
        input.style.height = Math.min(input.scrollHeight, 140) + "px";
        send.disabled = !input.value.trim();
      };
      input.addEventListener("input", update);
      send.addEventListener("click", () => sendMessage(input, send));
      composer.replaceChildren(el("div", { class: "composer" }, select, el("div", { class: "line" }, input, send)));
      update();
    }

    function svgSend() {
      const ns = "http://www.w3.org/2000/svg";
      const svg = document.createElementNS(ns, "svg");
      svg.setAttribute("viewBox", "0 0 24 24"); svg.setAttribute("width", "18"); svg.setAttribute("height", "18");
      const path = document.createElementNS(ns, "path");
      path.setAttribute("d", "M12 19V5M5 12l7-7 7 7");
      path.setAttribute("stroke", "currentColor"); path.setAttribute("stroke-width", "2.4");
      path.setAttribute("fill", "none"); path.setAttribute("stroke-linecap", "round"); path.setAttribute("stroke-linejoin", "round");
      svg.append(path);
      return svg;
    }

    function renderSession(main, composer) {
      const session = state && state.sessions.find((s) => s.id === view.session);
      $("title").textContent = session ? session.title : "Session";
      const stick = !main.firstChild || nearBottom(main);
      main.replaceChildren(el("pre", { class: "screen" }, screenText || "…"));
      if (stick) main.scrollTop = main.scrollHeight;

      if (!state || !state.allowsTyping) {
        composer.replaceChildren(el("div", { class: "composer" },
          el("div", { class: "notice" }, "Read only. Allow typing in ashTerm → Settings → Remote.")));
        return;
      }
      const keys = [["Esc", "esc"], ["↑", "up"], ["↓", "down"], ["⏎", "enter"], ["Tab", "tab"], ["⇧Tab", "shift-tab"],
                    ["^C", "ctrl-c"], ["1", "1"], ["2", "2"], ["3", "3"], ["y", "y"], ["n", "n"]];
      const input = el("input", { type: "text", placeholder: "Type a line…", enterkeyhint: "send",
        autocapitalize: "off", autocorrect: "off", spellcheck: "false" });
      input.value = renderSession.draft || "";
      input.addEventListener("input", () => { renderSession.draft = input.value; });
      const submit = async () => {
        const text = input.value;
        if (!text.trim()) return press("enter");
        try {
          await api("/api/session/input", { id: view.session, text });
          input.value = ""; renderSession.draft = "";
          setTimeout(refreshScreen, 500);
        } catch (error) { toast(error.message); }
      };
      input.addEventListener("keydown", (e) => { if (e.key === "Enter") { e.preventDefault(); submit(); } });
      const send = el("button", { class: "send", "aria-label": "Send", onclick: submit }, svgSend());
      composer.replaceChildren(el("div", { class: "composer" },
        el("div", { class: "keys" }, keys.map(([label, key]) => el("button", { onclick: () => press(key) }, label))),
        el("div", { class: "line" }, input, send)));
    }

    // MARK: Actions

    async function refreshState() {
      try {
        state = await api("/api/state");
        if (!view.project && !view.session) render();
        else updateChrome();
      } catch (error) { /* shown by the connection dot */ }
    }

    function updateChrome() {
      const waiting = state ? state.approvals.length : 0;
      $("badge").textContent = waiting;
      $("badge").classList.toggle("hidden", waiting === 0);
    }

    async function refreshChat() {
      if (!view.project) return;
      try {
        const data = await api("/api/chat?project=" + encodeURIComponent(view.project));
        if (data.project !== view.project) return;
        const changed = chat.project !== data.project || JSON.stringify(chat.messages) !== JSON.stringify(data.messages);
        chat = { ...chat, project: data.project, messages: data.messages };
        if (changed) renderChatMessagesOnly();
      } catch (error) { if (error.message !== "not paired") toast(error.message); }
    }

    // Redraws the transcript without rebuilding the composer, so typing is never interrupted.
    function renderChatMessagesOnly() {
      const composer = $("composer");
      if (!composer.firstChild) return render();
      const keep = document.createElement("div");
      renderChat($("main"), keep);
    }

    async function refreshScreen() {
      if (!view.session) return;
      try {
        const data = await api("/api/session?id=" + encodeURIComponent(view.session));
        if (data.text !== screenText) {
          screenText = data.text;
          const main = $("main");
          const stick = nearBottom(main);
          const pre = main.querySelector("pre.screen");
          if (pre) { pre.textContent = screenText; if (stick) main.scrollTop = main.scrollHeight; }
          else render();
        }
      } catch (error) {
        if (error.message === "session closed") { toast("The session was closed"); goBack(); }
      }
    }

    function openProject(path) {
      view = { tab: "chats", project: path };
      if (chat.project !== path) chat = { project: null, messages: [], to: "" };
      renderChat.draft = "";
      renderChat.force = true;
      render();
      refreshChat();
      restartTimer();
    }

    function openSession(id) {
      view = { tab: view.tab, session: id };
      screenText = "";
      renderSession.draft = "";
      render();
      refreshScreen();
      restartTimer();
    }

    function goBack() {
      view = { tab: view.tab };
      render();
      refreshState();
      restartTimer();
    }

    async function sendMessage(input, button) {
      const text = input.value.trim();
      if (!text) return;
      button.disabled = true;
      try {
        const data = await api("/api/chat", { project: view.project, to: chat.to, text });
        input.value = ""; renderChat.draft = "";
        chat = { ...chat, project: data.project, messages: data.messages };
        renderChat.force = true;
        render();
      } catch (error) {
        toast(error.message);
        button.disabled = false;
      }
    }

    async function answer(approval, approve, button) {
      button.disabled = true;
      try {
        state = await api("/api/approval", { sessionID: approval.sessionID, approve });
        toast(approve ? "Approved" : "Rejected");
        render();
      } catch (error) {
        toast(error.message);
        refreshState();
      }
    }

    async function press(key) {
      try {
        await api("/api/session/input", { id: view.session, key });
        setTimeout(refreshScreen, 250);
      } catch (error) { toast(error.message); }
    }

    function tick() {
      if (document.hidden || !token()) return;
      refreshState();
      if (view.project) refreshChat();
      if (view.session) refreshScreen();
    }

    function restartTimer() {
      clearInterval(timer);
      timer = setInterval(tick, view.session ? 1000 : 2500);
    }

    for (const button of document.querySelectorAll("nav button")) {
      button.addEventListener("click", () => { view = { tab: button.dataset.tab }; render(); restartTimer(); });
    }
    $("back").addEventListener("click", goBack);
    document.addEventListener("visibilitychange", () => { if (!document.hidden) tick(); });

    render();
    refreshState();
    restartTimer();
    </script>
    </body>
    </html>
    """#
}
