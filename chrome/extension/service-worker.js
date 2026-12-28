const host = "com.mjun0812.bookmarkbridge";
let running = false;
let pendingRefresh = false;
let refreshTimer;
let port;
const identity = (async () => {
  const stored = await chrome.storage.local.get("installationID");
  if (stored.installationID) return stored.installationID;
  const id = crypto.randomUUID();
  await chrome.storage.local.set({ installationID: id });
  return id;
})();

chrome.runtime.onMessage.addListener((request, sender, reply) => {
  if (sender.id !== chrome.runtime.id || !["read", "apply", "pair"].includes(request.action)) return false;
  // Pairing does not wait for a sync check that is already running.
  if (request.action === "pair") { pair(request.token).then(reply); return true; }
  run(request).then(reply, () => reply({ message: request.action === "read" ? "readFailed" : "sync_failed" }));
  return true;
});

async function pair(token) {
  try {
    await send("pair", { pairingToken: token });
  } catch (error) {
    return { paired: false, error: error.message };
  }
  scheduleRefresh();
  return { paired: true };
}

async function run(request) {
  if (running) {
    if (request.action === "resume") pendingRefresh = true;
    return { message: "alreadyRunning" };
  }
  running = true;
  try {
    let result;
    try {
      result = await handle(request);
    } catch (error) {
      if (request.action === "read") throw error;
      // Browser diagnostics can contain bookmark content; keep only a fixed local status.
      result = { phase: "failed" };
    }
    if (request.action === "read") return result;
    const { syncMonitor: previous } = await chrome.storage.local.get("syncMonitor");
    const syncMonitor = {
      phase: result.phase ?? null, checkedAt: Date.now(),
      lastSyncedAt: result.lastSyncedAt === undefined ? previous?.lastSyncedAt ?? null : result.lastSyncedAt,
    };
    await chrome.storage.local.set({ syncMonitor });
    return { syncMonitor };
  } finally {
    running = false;
    if (pendingRefresh) { pendingRefresh = false; scheduleRefresh(); }
  }
}

function scheduleRefresh() {
  clearTimeout(refreshTimer);
  refreshTimer = setTimeout(() => automaticRefresh(), 500);
}

async function automaticRefresh() {
  await run({ action: "resume" });
}

async function installAlarm() {
  if (!await chrome.alarms.get("bookmarkbridge-refresh")) {
    await chrome.alarms.create("bookmarkbridge-refresh", { periodInMinutes: 2 });
  }
}
chrome.runtime.onInstalled.addListener(() => { installAlarm(); scheduleRefresh(); });
chrome.runtime.onStartup.addListener(() => { installAlarm(); scheduleRefresh(); });
chrome.alarms.onAlarm.addListener(alarm => {
  if (alarm.name === "bookmarkbridge-connect") return connect();
  if (alarm.name === "bookmarkbridge-refresh") { connect(); return automaticRefresh(); }
});
for (const event of [chrome.bookmarks.onCreated, chrome.bookmarks.onChanged, chrome.bookmarks.onMoved,
  chrome.bookmarks.onRemoved, chrome.bookmarks.onChildrenReordered, chrome.bookmarks.onImportEnded]) {
  event.addListener(() => { if (running) pendingRefresh = true; else scheduleRefresh(); });
}
installAlarm();
connect();

// The open connection only carries the app's requests to check now, and it also keeps this worker running.
// The checks themselves still go one message at a time through send().
async function connect() {
  if (port) return;
  // Kept in session storage, so a profile the app does not sync with starts no lasting Native Host each time this worker wakes.
  const { notSelected } = await chrome.storage.session.get("notSelected");
  const installationID = await identity;
  if (notSelected || port) return;
  const opened = chrome.runtime.connectNative(host);
  port = opened;
  // Decided per connection, so a refused connection is not reopened even before the session storage is written.
  let refused = false;
  opened.onMessage.addListener(response => {
    if (response?.syncPhase === "notSelected") {
      refused = true;
      chrome.storage.session.set({ notSelected: true });
    } else if (response?.accepted) {
      scheduleRefresh();
    }
  });
  opened.onDisconnect.addListener(() => {
    void chrome.runtime.lastError;
    if (port === opened) port = undefined;
    // An alarm, not a timer, since an idle worker stops before a timer could fire.
    if (!refused) chrome.alarms.create("bookmarkbridge-connect", { delayInMinutes: 0.5 });
  });
  opened.postMessage({ protocolVersion: 1, requestId: crypto.randomUUID(), type: "listen", installationID });
}

async function send(type, fields = {}) {
  const requestId = crypto.randomUUID();
  const response = await chrome.runtime.sendNativeMessage(host, {
    protocolVersion: 1, requestId, type, installationID: await identity, executionProtocol: 3, ...fields,
  });
  // A profile the app does not sync with is a state to show, not a failure.
  const reportedFailure = response?.syncPhase === "notSelected" ||
    (type === "applyPoll" && ["safariUnavailable", "acquisitionReview"].includes(response?.syncPhase));
  if (response?.protocolVersion !== 1 || response?.requestId?.toLowerCase() !== requestId || (!response.accepted && !reportedFailure)) {
    throw new Error(response?.error || "Native Host response rejected. Restart the app and retry.");
  }
  // Any other reply, such as after pairing, means this profile may now be the one the app syncs with.
  if (response.syncPhase === "notSelected") {
    await chrome.storage.session.set({ notSelected: true });
  } else {
    await chrome.storage.session.remove("notSelected");
    connect();
  }
  return response;
}

async function handle(request) {
  if (request.action === "read") {
    const ping = await send("ping");
    if (ping.syncPhase === "notSelected") return { message: "sync_notSelected" };
    let nodes;
    try { nodes = await chrome.bookmarks.getTree(); }
    catch (error) { try { await send("readError"); } catch {} throw error; }
    const response = await send("snapshot", { payload: { nodes } });
    return { message: "readAccepted", nodeCount: response.nodeCount };
  }
  let receipt = (await chrome.storage.local.get("applyReceipt")).applyReceipt;
  let attempt = (await chrome.storage.local.get("applyAttempt")).applyAttempt;
  const issued = new Set();
  let lastSyncedAt = null;
  // Yield long approved batches to later alarms so worker shutdown never requires a new plan.
  for (let step = 0; step < 100; step++) {
    let nodes;
    try { nodes = await chrome.bookmarks.getTree(); }
    catch (error) { try { await send("readError"); } catch {} throw error; }
    const response = await send("applyPoll", { payload: { nodes }, receipt, attempt });
    if (response.accepted && response.type !== "applyCommand") throw new Error("Unexpected apply response.");
    lastSyncedAt = response.lastSyncedAt ?? null;
    if (!response.accepted || !response.command) {
      return { phase: response.syncPhase, lastSyncedAt };
    }
    const command = response.command;
    const commandKey = `${command.operationID}:${command.phase}`;
    if (issued.has(commandKey)) return { phase: "review", lastSyncedAt };
    issued.add(commandKey);
    // Persist arrival before any API call: absence can then prove a command never reached the writer.
    attempt = { operationID: command.operationID, phase: command.phase };
    await chrome.storage.local.set({ applyAttempt: attempt });
    receipt = { operationID: command.operationID, phase: command.phase, nodeID: null, error: null };
    try {
      if (command.installationID.toLowerCase() !== (await identity).toLowerCase()) throw new Error("Extension installation changed.");
      const fresh = await chrome.bookmarks.getTree();
      if (JSON.stringify(fresh) !== JSON.stringify(nodes)) throw new Error("Chrome changed before applying. Review a new plan.");
      const result = await executeCommand(command, fresh);
      receipt.nodeID = result.id;
      receipt.actualURL = result.url ?? null;
    } catch (error) { receipt.error = error.message; }
    await chrome.storage.local.set({ applyReceipt: receipt });
  }
  return { phase: "applying", lastSyncedAt };
}

async function executeCommand(command, tree) {
  const nodes = new Map();
  const visit = node => { nodes.set(node.id, node); for (const child of node.children || []) visit(child); };
  tree.forEach(visit);
  const roots = new Set(command.rootIDs);
  // Only the top-level folders paired with Safari's Favorites and Bookmarks Menu can be roots, so a command can never
  // narrow or widen the sync to another folder.
  const acceptsRoot = node => node && !node.url && node.parentId === "0" && !node.unmodifiable &&
    ["bookmarks-bar", "other"].includes(node.folderType);
  if (![...roots].every(id => acceptsRoot(nodes.get(id)))) throw new Error("A sync root is protected or missing.");
  const within = (id, allowRoot) => {
    let node = nodes.get(id);
    const start = node;
    let found = false;
    while (node) {
      if (node.unmodifiable) throw new Error("Managed bookmarks cannot be modified.");
      if (roots.has(node.id)) found = true;
      node = nodes.get(node.parentId);
    }
    if (!found || (!allowRoot && roots.has(start.id))) throw new Error("Operation is outside the sync roots.");
    return start;
  };
  const parent = within(command.parentID, true);
  if (parent.url) throw new Error("Parent is not a folder.");
  if (command.phase === "create") {
    if (command.title !== `BookmarkBridge pending ${command.operationID}` || command.nodeID) throw new Error("Invalid create command.");
    const existing = [...nodes.values()].some(node => node.title === command.title);
    if (existing) throw new Error("Operation marker already exists; recover through the app.");
    const details = { parentId: parent.id, title: command.title };
    if (command.index != null) details.index = command.index;
    if (command.url != null) details.url = command.url;
    return chrome.bookmarks.create(details);
  }
  const target = within(command.nodeID, false);
  const oldParent = within(command.expectedParentID ?? parent.id, true);
  if (target.folderType || target.parentId !== oldParent.id || target.title !== command.expectedTitle ||
      (command.expectedIndex != null && oldParent.children[command.expectedIndex]?.id !== target.id) ||
      (target.url ?? null) !== (command.expectedURL ?? null)) throw new Error("Target changed or is protected.");
  if (["delete", "move"].includes(command.phase) &&
      (!command.expectedParentID || !Number.isInteger(command.expectedIndex) || !Number.isInteger(command.index))) {
    throw new Error("Missing structural operation preconditions.");
  }
  if (command.phase === "delete") {
    if (target.children?.length) throw new Error("The folder still contains items.");
    await chrome.bookmarks.remove(target.id);
    return target;
  }
  if (command.phase === "move") {
    for (let folder = parent; folder; folder = nodes.get(folder.parentId)) {
      if (folder.id === target.id) throw new Error("Cannot move a folder into its own subtree.");
    }
    // Chrome's same-parent index is measured before the item is removed.
    const index = parent.id === oldParent.id && command.index > command.expectedIndex ? command.index + 1 : command.index;
    return chrome.bookmarks.move(target.id, { parentId: parent.id, index });
  }
  if (!["update", "finalize"].includes(command.phase)) throw new Error("Unsupported operation.");
  const changes = { title: command.title };
  if (command.phase === "update" && command.url != null) changes.url = command.url;
  return chrome.bookmarks.update(target.id, changes);
}
