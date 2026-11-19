const host = "com.mjun0812.bookmarkbridge";
let applying = false;
const identity = (async () => {
  const stored = await chrome.storage.local.get("installationID");
  if (stored.installationID) return stored.installationID;
  const id = crypto.randomUUID();
  await chrome.storage.local.set({ installationID: id });
  return id;
})();

chrome.runtime.onMessage.addListener((request, sender, reply) => {
  if (sender.id !== chrome.runtime.id || !["read", "apply"].includes(request.action)) return false;
  if (applying) { reply({ error: "An apply is already running. Wait, then retry." }); return false; }
  if (!/^[A-Za-z0-9_-]{1,64}$/.test(request.profileKey)) { reply({ error: "Invalid profile key." }); return false; }
  applying = true;
  handle(request).then(result => reply(result), error => reply({ error: error.message }))
    .finally(() => { applying = false; });
  return true;
});

async function send(type, profileKey, payload, receipt) {
  const requestId = crypto.randomUUID();
  const response = await chrome.runtime.sendNativeMessage(host, {
    protocolVersion: 1, requestId, type, profileKey, installationID: await identity, payload, receipt,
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
  while (true) {
    const nodes = await chrome.bookmarks.getTree();
    const response = await send("applyPoll", request.profileKey, { nodes }, receipt);
    if (response.type !== "applyCommand") throw new Error("Unexpected apply response.");
    if (!response.command) return { status: response.applyStatus || "No approved operations." };
    const command = response.command;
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
    if (command.url != null) details.url = command.url;
    return chrome.bookmarks.create(details);
  }
  if (!["update", "finalize"].includes(command.phase)) throw new Error("Unsupported operation.");
  const target = within(command.nodeID, false);
  if (target.folderType || target.parentId !== parent.id || target.title !== command.expectedTitle ||
      (target.url ?? null) !== (command.expectedURL ?? null)) throw new Error("Target changed or is protected.");
  const changes = { title: command.title };
  if (command.phase === "update" && command.url != null) changes.url = command.url;
  return chrome.bookmarks.update(target.id, changes);
}
