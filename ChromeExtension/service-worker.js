const host = "com.mjun0812.bookmarkbridge";
let running = false;
let pendingRefresh = false;
let refreshTimer;
const identity = (async () => {
  const stored = await chrome.storage.local.get("installationID");
  if (stored.installationID) return stored.installationID;
  const id = crypto.randomUUID();
  await chrome.storage.local.set({ installationID: id });
  return id;
})();

chrome.runtime.onMessage.addListener((request, sender, reply) => {
  if (sender.id !== chrome.runtime.id || !["read", "apply"].includes(request.action)) return false;
  if (!/^[A-Za-z0-9_-]{1,64}$/.test(request.profileKey)) { reply({ error: "Invalid profile key." }); return false; }
  run(request).then(reply, error => reply({ error: error.message }));
  return true;
});

async function run(request) {
  if (running) {
    if (request.action === "resume") pendingRefresh = true;
    return { status: "A refresh or apply is already running. Retry after it finishes." };
  }
  running = true;
  try { return await handle(request); }
  finally {
    running = false;
    if (pendingRefresh) { pendingRefresh = false; scheduleRefresh(); }
  }
}

function scheduleRefresh() {
  clearTimeout(refreshTimer);
  refreshTimer = setTimeout(() => automaticRefresh(), 500);
}

async function automaticRefresh() {
  const stored = await chrome.storage.local.get("profileKey");
  const profileKey = stored.profileKey || "chrome-default";
  try {
    await run({ action: "resume", profileKey });
    await chrome.storage.local.set({ monitorStatus: "Last automatic refresh succeeded.", monitorCheckedAt: Date.now() });
  } catch {
    // Browser diagnostics can contain bookmark content; keep only a fixed local status.
    await chrome.storage.local.set({ monitorStatus: "Automatic refresh failed. Check the app and Native Host connection.", monitorCheckedAt: Date.now() });
  }
}

async function installAlarm() {
  if (!await chrome.alarms.get("bookmarkbridge-refresh")) {
    await chrome.alarms.create("bookmarkbridge-refresh", { periodInMinutes: 2 });
  }
}
chrome.runtime.onInstalled.addListener(() => { installAlarm(); scheduleRefresh(); });
chrome.runtime.onStartup.addListener(() => { installAlarm(); scheduleRefresh(); });
chrome.alarms.onAlarm.addListener(alarm => { if (alarm.name === "bookmarkbridge-refresh") return automaticRefresh(); });
for (const event of [chrome.bookmarks.onCreated, chrome.bookmarks.onChanged, chrome.bookmarks.onMoved,
  chrome.bookmarks.onRemoved, chrome.bookmarks.onChildrenReordered, chrome.bookmarks.onImportEnded]) {
  event.addListener(() => { if (running) pendingRefresh = true; else scheduleRefresh(); });
}
installAlarm();

async function send(type, profileKey, payload, receipt, startApply = false, attempt) {
  const requestId = crypto.randomUUID();
  const response = await chrome.runtime.sendNativeMessage(host, {
    protocolVersion: 1, requestId, type, profileKey, installationID: await identity, payload, receipt, startApply, executionProtocol: 2, attempt,
  });
  if (response?.protocolVersion !== 1 || response?.requestId?.toLowerCase() !== requestId || !response.accepted) {
    throw new Error(response?.error || "Native Host response rejected. Restart the app and retry.");
  }
  return response;
}

async function handle(request) {
  await chrome.storage.local.set({ profileKey: request.profileKey });
  if (request.action === "read") {
    let pinged = false;
    try {
      await send("ping", request.profileKey);
      pinged = true;
      const nodes = await chrome.bookmarks.getTree();
      const response = await send("snapshot", request.profileKey, { nodes });
      return { status: `Accepted ${response.nodeCount} items. No changes were made.` };
    } catch (error) {
      if (pinged) { try { await send("readError", request.profileKey); } catch {} }
      throw error;
    }
  }
  const saved = await chrome.storage.local.get("lastApplyReceipt");
  let receipt = saved.lastApplyReceipt?.profileKey === request.profileKey ? saved.lastApplyReceipt.receipt : undefined;
  const attemptKey = `applyAttempt:${request.profileKey}`;
  let attempt = (await chrome.storage.local.get(attemptKey))[attemptKey];
  const issued = new Set();
  let startApply = request.action === "apply";
  // Yield long approved batches to later alarms so worker shutdown never requires a new plan.
  for (let step = 0; step < 100; step++) {
    let nodes;
    try { nodes = await chrome.bookmarks.getTree(); }
    catch (error) { try { await send("readError", request.profileKey); } catch {} throw error; }
    const response = await send("applyPoll", request.profileKey, { nodes }, receipt, startApply, attempt);
    startApply = false;
    if (response.type !== "applyCommand") throw new Error("Unexpected apply response.");
    if (!response.command) return { status: response.applyStatus || "No approved operations." };
    const command = response.command;
    const commandKey = `${command.operationID}:${command.phase}`;
    if (issued.has(commandKey)) throw new Error("Repeated command stopped. Review the app operation history.");
    issued.add(commandKey);
    // Persist arrival before any API call: absence can then prove a command never reached the writer.
    attempt = { operationID: command.operationID, phase: command.phase };
    await chrome.storage.local.set({ [attemptKey]: attempt });
    receipt = { operationID: command.operationID, phase: command.phase, nodeID: null, error: null };
    try {
      if (command.installationID.toLowerCase() !== (await identity).toLowerCase()) throw new Error("Extension installation changed.");
      const fresh = await chrome.bookmarks.getTree();
      if (JSON.stringify(fresh) !== JSON.stringify(nodes)) throw new Error("Chrome changed before applying. Review a new plan.");
      const result = await executeCommand(command, fresh);
      receipt.nodeID = result.id;
      receipt.actualURL = result.url ?? null;
    } catch (error) { receipt.error = error.message; }
    await chrome.storage.local.set({ lastApplyReceipt: { profileKey: request.profileKey, receipt } });
  }
  return { status: "Approved plan will continue at the next refresh." };
}

async function executeCommand(command, tree) {
  const nodes = new Map();
  const visit = node => { nodes.set(node.id, node); for (const child of node.children || []) visit(child); };
  tree.forEach(visit);
  const root = nodes.get(command.rootID);
  if (!root || root.url || root.folderType || root.id === "0" || root.parentId === "0") throw new Error("Managed root is protected or missing.");
  const within = (id, allowRoot) => {
    let node = nodes.get(id);
    const start = node;
    let found = false;
    while (node) {
      if (node.unmodifiable) throw new Error("Managed bookmarks cannot be modified.");
      if (node.id === root.id) found = true;
      node = nodes.get(node.parentId);
    }
    if (!found || (!allowRoot && start?.id === root.id) || !start) throw new Error("Operation is outside the managed folder.");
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
