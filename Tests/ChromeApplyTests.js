const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const { randomUUID } = require("node:crypto");

const event = () => {
  const listeners = [];
  return { addListener(listener) { listeners.push(listener); }, fire(...args) { return Promise.all(listeners.map(listener => listener(...args))); } };
};
function monitoring(chrome) {
  chrome.runtime.onInstalled = event();
  chrome.runtime.onStartup = event();
  chrome.alarms ||= { async get() {}, async create() {}, onAlarm: event() };
  for (const name of ["onCreated", "onChanged", "onMoved", "onRemoved", "onChildrenReordered", "onImportEnded"]) chrome.bookmarks[name] = event();
  return chrome;
}
function workerContext(values) {
  return vm.createContext({ ...values, chrome: monitoring(values.chrome), setTimeout: values.setTimeout || setTimeout, clearTimeout: values.clearTimeout || clearTimeout });
}

async function main() {
  const calls = [];
  const context = workerContext({
    crypto: { randomUUID },
    chrome: {
      runtime: { onMessage: { addListener() {} } },
      storage: { local: { async get() { return { installationID: randomUUID() }; }, async set() {} } },
      bookmarks: {
        async create(details) { calls.push(["create", details]); return { ...details, id: "new" }; },
        async update(id, changes) { calls.push(["update", id, changes]); return { ...changes, id }; },
        async move(id, destination) { calls.push(["move", id, destination]); return { id }; },
        async remove(id) { calls.push(["remove", id]); },
      },
    },
  });
  vm.runInContext(fs.readFileSync("ChromeExtension/service-worker.js", "utf8"), context);
  const tree = [{ id: "0", title: "", children: [
    { id: "1", parentId: "0", folderType: "bookmarks-bar", title: "Bar", children: [
      { id: "managed", parentId: "1", title: "Managed", children: [
        { id: "leaf", parentId: "managed", title: "Before", url: "https://before.test/" },
      ] },
      { id: "outside", parentId: "1", title: "Outside", children: [] },
    ] },
  ] }];
  const operationID = randomUUID().toUpperCase();
  const create = { operationID, phase: "create", rootIDs: ["managed"], parentID: "managed", nodeID: null,
    title: `BookmarkBridge pending ${operationID}`, url: "https://new.test/" };
  context.tree = tree;
  context.command = create;
  await vm.runInContext("executeCommand(command, tree)", context);
  assert.deepEqual(JSON.parse(JSON.stringify(calls)), [["create", { parentId: "managed", title: create.title, url: create.url }]]);
  const update = { operationID, phase: "update", rootIDs: ["managed"], parentID: "managed", nodeID: "leaf",
    title: "After", url: "https://after.test/", expectedTitle: "Before", expectedURL: "https://before.test/" };
  context.command = update;
  await vm.runInContext("executeCommand(command, tree)", context);
  assert.deepEqual(JSON.parse(JSON.stringify(calls[1])), ["update", "leaf", { title: "After", url: "https://after.test/" }]);
  for (const command of [
    { ...create, parentID: "outside" },
    { ...update, nodeID: "outside" }, { ...update, expectedTitle: "Changed elsewhere" },
    { ...update, expectedURL: "https://changed.test/" }, { ...update, phase: "delete" },
  ]) {
    context.command = command;
    await assert.rejects(vm.runInContext("executeCommand(command, tree)", context));
  }
  tree[0].children[0].unmodifiable = "managed";
  context.command = create;
  await assert.rejects(vm.runInContext("executeCommand(command, tree)", context));
  delete tree[0].children[0].unmodifiable;
  tree[0].children[0].children[0].children.push({ id: "staged", parentId: "managed", title: create.title, url: create.url });
  await assert.rejects(vm.runInContext("executeCommand(command, tree)", context));
  context.command = { ...update, phase: "finalize", nodeID: "staged", title: "Final title", url: null,
    expectedTitle: create.title, expectedURL: create.url };
  await vm.runInContext("executeCommand(command, tree)", context);
  assert.deepEqual(JSON.parse(JSON.stringify(calls[2])), ["update", "staged", { title: "Final title" }]);
  const structural = { ...update, expectedParentID: "managed", expectedIndex: 0, index: 1 };
  context.command = { ...structural, phase: "move" };
  await vm.runInContext("executeCommand(command, tree)", context);
  assert.deepEqual(JSON.parse(JSON.stringify(calls[3])), ["move", "leaf", { parentId: "managed", index: 2 }]);
  context.command = { ...structural, phase: "delete", index: 0 };
  await vm.runInContext("executeCommand(command, tree)", context);
  assert.deepEqual(calls[4], ["remove", "leaf"]);
  tree[0].children[0].children[0].children.push({
    id: "folder", parentId: "managed", title: "Folder", children: [
      { id: "nested", parentId: "folder", title: "Nested", children: [] },
    ],
  });
  for (const command of [
    { ...structural, phase: "delete", expectedIndex: 2, index: 2, nodeID: "folder", expectedTitle: "Folder", expectedURL: null },
    { ...structural, phase: "move", expectedIndex: 2, index: 1, nodeID: "folder", expectedTitle: "Folder", expectedURL: null, parentID: "nested" },
    { ...structural, phase: "move", parentID: "outside" },
    { ...structural, phase: "delete", expectedIndex: 1 },
  ]) {
    context.command = command;
    await assert.rejects(vm.runInContext("executeCommand(command, tree)", context));
  }
  assert.equal(calls.length, 5);
  const barOperationID = randomUUID().toUpperCase();
  context.command = { ...create, operationID: barOperationID, title: `BookmarkBridge pending ${barOperationID}`, rootIDs: ["1"], parentID: "1" };
  await vm.runInContext("executeCommand(command, tree)", context);
  assert.deepEqual(JSON.parse(JSON.stringify(calls[5])), ["create", { parentId: "1", title: context.command.title, url: create.url }]);
  await testTopLevelBarAndOtherRootsAreAccepted();
  await testMoveAcrossRootsIsExecuted();
  await testInvalidRootsAreRejected();
  await testRootsThemselvesCannotBeTargets();
  await testManualReadPreservesSnapshotRejection(tree);
  for (const profileKey of ["test", "__proto__", "constructor", "toString"]) await testReceiptSurvivesWorkerRestart(profileKey);
  await testAutomaticEventsCoalesceIntoOneFollowUpPoll();
  await testSyncMonitorReportsConditionsAndKeepsTheVerifiedTime();
  await testPopupShowsLastCheckAndLastSyncSeparately();
  console.log("Chrome writer and sync monitor tests passed.");
}
function rootWriter() {
  const calls = [];
  const context = workerContext({
    crypto: { randomUUID },
    chrome: {
      runtime: { onMessage: { addListener() {} } },
      storage: { local: { async get() { return { installationID: randomUUID() }; }, async set() {} } },
      bookmarks: {
        async create(details) { calls.push(["create", details]); return { ...details, id: "new" }; },
        async update(id, changes) { calls.push(["update", id, changes]); return { ...changes, id }; },
        async move(id, destination) { calls.push(["move", id, destination]); return { id }; },
        async remove(id) { calls.push(["remove", id]); },
      },
    },
  });
  vm.runInContext(fs.readFileSync("ChromeExtension/service-worker.js", "utf8"), context);
  context.tree = [{ id: "0", title: "", children: [
    { id: "1", parentId: "0", folderType: "bookmarks-bar", title: "Bar", children: [
      { id: "bar-folder", parentId: "1", title: "Folder", children: [] },
      { id: "bar-leaf", parentId: "1", title: "Leaf", url: "https://leaf.test/" },
    ] },
    { id: "2", parentId: "0", folderType: "other", title: "Other", children: [
      { id: "other-leaf", parentId: "2", title: "Other leaf", url: "https://other.test/" },
    ] },
    { id: "3", parentId: "0", folderType: "mobile", title: "Mobile", children: [] },
    { id: "untyped", parentId: "0", title: "Untyped", children: [] },
    { id: "4", parentId: "0", folderType: "managed", unmodifiable: "managed", title: "Managed", children: [
      { id: "policy", parentId: "4", unmodifiable: "managed", title: "Policy", children: [] },
    ] },
  ] }];
  return {
    calls: () => JSON.parse(JSON.stringify(calls)),
    execute(command) { context.command = command; return vm.runInContext("executeCommand(command, tree)", context); },
  };
}
function pendingCreate(rootIDs, parentID) {
  const operationID = randomUUID().toUpperCase();
  return { operationID, phase: "create", rootIDs, parentID, nodeID: null, title: `BookmarkBridge pending ${operationID}`, url: "https://new.test/" };
}
async function testTopLevelBarAndOtherRootsAreAccepted() {
  const writer = rootWriter();
  const command = pendingCreate(["1", "2"], "1");
  await writer.execute(command);
  assert.deepEqual(writer.calls(), [["create", { parentId: "1", title: command.title, url: command.url }]]);
}
async function testMoveAcrossRootsIsExecuted() {
  const writer = rootWriter();
  await writer.execute({ operationID: randomUUID().toUpperCase(), phase: "move", rootIDs: ["1", "2"], parentID: "2", nodeID: "bar-leaf",
    title: "Leaf", url: "https://leaf.test/", expectedTitle: "Leaf", expectedURL: "https://leaf.test/",
    expectedParentID: "1", expectedIndex: 1, index: 0 });
  assert.deepEqual(writer.calls(), [["move", "bar-leaf", { parentId: "2", index: 0 }]]);
}
async function testInvalidRootsAreRejected() {
  const writer = rootWriter();
  const invalidRoots = [[], ["1", "missing"], ["1", "0"], ["1", "bar-leaf"], ["1", "3"], ["1", "untyped"], ["1", "4"], ["1", "policy"]];
  for (const rootIDs of invalidRoots) {
    await assert.rejects(writer.execute(pendingCreate(rootIDs, "1")), undefined, `roots ${JSON.stringify(rootIDs)} must be rejected`);
  }
  await assert.rejects(writer.execute(pendingCreate(["policy"], "policy")));
  assert.deepEqual(writer.calls(), []);
}
async function testRootsThemselvesCannotBeTargets() {
  const writer = rootWriter();
  const rootIDs = ["1", "2", "bar-folder"];
  const bar = { operationID: randomUUID().toUpperCase(), rootIDs, parentID: "2", nodeID: "1", title: "Renamed", url: null,
    expectedTitle: "Bar", expectedURL: null, expectedParentID: "0", expectedIndex: 0, index: 0 };
  const folder = { ...bar, parentID: "2", nodeID: "bar-folder", expectedTitle: "Folder", expectedParentID: "1", expectedIndex: 0 };
  for (const command of [bar, folder]) {
    for (const phase of ["update", "move", "delete"]) {
      await assert.rejects(writer.execute({ ...command, phase }), undefined, `${phase} of root ${command.nodeID} must be rejected`);
    }
  }
  assert.deepEqual(writer.calls(), []);
}
async function testManualReadPreservesSnapshotRejection(tree) {
  const messages = [];
  let readFails = false;
  const context = workerContext({
    crypto: { randomUUID },
    chrome: {
      runtime: {
        onMessage: event(),
        async sendNativeMessage(host, message) {
          messages.push(message.type);
          return { protocolVersion: 1, requestId: message.requestId, accepted: message.type !== "snapshot", error: "Review required" };
        },
      },
      storage: { local: { async get() { return { installationID: randomUUID() }; }, async set() {} } },
      bookmarks: { async getTree() { if (readFails) throw new Error("Read failed"); return tree; } },
    },
  });
  vm.runInContext(fs.readFileSync("ChromeExtension/service-worker.js", "utf8"), context);
  const read = 'handle({ action: "read", profileKey: "test" })';
  await assert.rejects(vm.runInContext(read, context), /Review required/);
  assert.deepEqual(messages.splice(0), ["ping", "snapshot"]);
  readFails = true;
  await assert.rejects(vm.runInContext(read, context), /Read failed/);
  assert.deepEqual(messages, ["ping", "readError"]);
}
async function testReceiptSurvivesWorkerRestart(profileKey) {
  const installationID = randomUUID();
  const operationID = randomUUID().toUpperCase();
  const storage = { installationID };
  const tree = [{ id: "0", title: "", children: [{ id: "1", parentId: "0", title: "Bar", folderType: "bookmarks-bar", children: [
    { id: "managed", parentId: "1", title: "Managed", children: [] },
  ] }] }];
  let creates = 0;
  let polls = 0;
  let resuming = false;
  const command = { installationID, operationID, phase: "create", rootIDs: ["managed"], parentID: "managed", nodeID: null,
    title: `BookmarkBridge pending ${operationID}`, url: "https://normalized.test" };
  const chrome = {
    storage: { local: {
      async get(key) { return { [key]: structuredClone(storage[key]) }; },
      async set(values) { Object.assign(storage, structuredClone(values)); },
    } },
    runtime: {
      onMessage: { addListener() {} },
      async sendNativeMessage(host, message) {
        polls++;
        if (!resuming && polls === 1) return { protocolVersion: 1, requestId: message.requestId, accepted: true, type: "applyCommand", command };
        if (!resuming) throw new Error("Native Host disconnected after create");
        assert.equal(message.executionProtocol, 3);
        assert.equal(message.attempt.operationID, operationID);
        assert.equal(message.attempt.phase, "create");
        assert.equal(message.receipt.operationID, operationID);
        assert.equal(message.receipt.phase, "create");
        assert.equal(message.receipt.nodeID, "created");
        assert.equal(message.receipt.actualURL, "https://normalized.test/");
        assert.equal(message.receipt.error, null);
        return { protocolVersion: 1, requestId: message.requestId, accepted: true, type: "applyCommand", command: null, syncPhase: "synced" };
      },
    },
    bookmarks: {
      async getTree() { return structuredClone(tree); },
      async create(details) {
        assert.equal(storage[`applyAttempt:${profileKey}`].operationID, operationID, "attempt must be durable before the browser API runs");
        assert.equal(storage[`applyAttempt:${profileKey}`].phase, "create");
        creates++;
        const node = { id: "created", parentId: details.parentId, title: details.title, url: "https://normalized.test/" };
        tree[0].children[0].children[0].children.push(node);
        return structuredClone(node);
      },
    },
  };
  const openWorker = () => {
    const worker = workerContext({ crypto: { randomUUID }, chrome });
    vm.runInContext(fs.readFileSync("ChromeExtension/service-worker.js", "utf8"), worker);
    return worker;
  };
  const first = openWorker();
  await assert.rejects(vm.runInContext(`handle({ action: "apply", profileKey: ${JSON.stringify(profileKey)} })`, first), /Native Host disconnected/);
  assert.equal(storage.lastApplyReceipt?.receipt.operationID, operationID);
  assert.equal(storage.lastApplyReceipt?.profileKey, profileKey);
  resuming = true;
  const second = openWorker();
  const result = await vm.runInContext(`handle({ action: "resume", profileKey: ${JSON.stringify(profileKey)} })`, second);
  assert.equal(result.phase, "synced");
  assert.equal(creates, 1);
}
async function testAutomaticEventsCoalesceIntoOneFollowUpPoll() {
  const installationID = randomUUID();
  const storage = { installationID, profileKey: "resident-test" };
  const timers = new Map();
  let nextTimer = 0;
  let createdAlarms = 0;
  let polls = [];
  let release;
  let entered;
  const arrived = new Promise(resolve => { entered = resolve; });
  const gate = new Promise(resolve => { release = resolve; });
  const chrome = {
    alarms: {
      async get() { return { name: "bookmarkbridge-refresh", periodInMinutes: 2 }; },
      async create() { createdAlarms++; },
      onAlarm: event(),
    },
    storage: { local: {
      async get(key) { return { [key]: structuredClone(storage[key]) }; },
      async set(values) { Object.assign(storage, structuredClone(values)); },
    } },
    runtime: {
      onMessage: event(),
      async sendNativeMessage(host, message) {
        polls.push(structuredClone(message));
        if (polls.length === 1) { entered(); await gate; }
        return { protocolVersion: 1, requestId: message.requestId, accepted: true, type: "applyCommand", command: null, syncPhase: "upToDate" };
      },
    },
    bookmarks: { async getTree() { return [{ id: "0", title: "Root", children: [] }]; } },
  };
  const worker = workerContext({ crypto: { randomUUID }, chrome,
    setTimeout(callback) { const id = ++nextTimer; timers.set(id, callback); return id; },
    clearTimeout(id) { timers.delete(id); },
  });
  vm.runInContext(fs.readFileSync("ChromeExtension/service-worker.js", "utf8"), worker);
  await vm.runInContext("installAlarm()", worker);
  assert.equal(createdAlarms, 0, "existing periodic alarm must not be reset when a worker starts");
  const first = chrome.alarms.onAlarm.fire({ name: "bookmarkbridge-refresh" });
  await arrived;
  await chrome.bookmarks.onCreated.fire();
  await chrome.bookmarks.onChanged.fire();
  await chrome.alarms.onAlarm.fire({ name: "bookmarkbridge-refresh" });
  assert.equal(polls.length, 1, "overlapping events must share one native request");
  assert.equal(storage.syncMonitor, undefined, "a skipped poll must not publish a result");
  release();
  await first;
  assert.equal(timers.size, 1, "events during acquisition must coalesce to one follow-up");
  const callbacks = [...timers.values()];
  timers.clear();
  await Promise.all(callbacks.map(callback => callback()));
  assert.equal(polls.length, 2);
  assert.ok(polls.every(message => message.type === "applyPoll"));
  assert.ok(polls.every(message => message.profileKey === "resident-test"));
}

async function testSyncMonitorReportsConditionsAndKeepsTheVerifiedTime() {
  const installationID = randomUUID();
  const profileKey = "monitor-test";
  const storage = { installationID, profileKey };
  let phase = "waitingForApproval";
  let lastSyncedAt;
  const chrome = {
    storage: { local: {
      async get(key) { return { [key]: structuredClone(storage[key]) }; },
      async set(values) { Object.assign(storage, structuredClone(values)); },
    } },
    runtime: {
      onMessage: event(),
      async sendNativeMessage(host, message) {
        if (phase === "disconnected") throw new Error("private bookmark URL");
        const accepted = !["safariUnavailable", "acquisitionReview"].includes(phase);
        return { protocolVersion: 1, requestId: message.requestId, accepted,
          type: accepted ? "applyCommand" : "rejected", syncPhase: phase, lastSyncedAt, error: "private bookmark URL" };
      },
    },
    bookmarks: { async getTree() { return [{ id: "0", title: "Root", children: [] }]; } },
  };
  const worker = workerContext({ crypto: { randomUUID }, chrome });
  vm.runInContext(fs.readFileSync("ChromeExtension/service-worker.js", "utf8"), worker);
  const refresh = () => chrome.alarms.onAlarm.fire({ name: "bookmarkbridge-refresh" });
  await refresh();
  assert.equal(storage.syncMonitor.phase, "waitingForApproval");
  assert.equal(storage.syncMonitor.lastSyncedAt, null);
  for (const state of ["waitingForSafari", "waitingForChrome", "paused", "waitingForApproval", "safariUnavailable", "acquisitionReview"]) {
    phase = state;
    await refresh();
    assert.equal(storage.syncMonitor.phase, phase);
    assert.equal(storage.syncMonitor.lastSyncedAt, null);
  }
  phase = "synced";
  lastSyncedAt = 1795152000000;
  await vm.runInContext('run({ action: "apply", profileKey: "monitor-test" })', worker);
  assert.equal(storage.syncMonitor.lastSyncedAt, lastSyncedAt);
  phase = "upToDate";
  await refresh();
  assert.equal(storage.syncMonitor.lastSyncedAt, lastSyncedAt);
  phase = "disconnected";
  await refresh();
  assert.equal(storage.syncMonitor.phase, "failed");
  assert.doesNotMatch(JSON.stringify(storage.syncMonitor), /private bookmark URL/);
  assert.equal(storage.syncMonitor.lastSyncedAt, lastSyncedAt);
  phase = "waitingForApproval";
  lastSyncedAt = undefined;
  await refresh();
  assert.equal(storage.syncMonitor.lastSyncedAt, null, "a new scope clears the previous scope's time");
}

async function testPopupShowsLastCheckAndLastSyncSeparately() {
  const monitor = {
    profileKey: "test", phase: "waitingForSafari", status: "Previously stored display text",
    checkedAt: 1795238400000, lastSyncedAt: 1795152000000,
  };
  for (const [lang, waiting, noRecord, lastCheck, lastSync] of [
    ["en", /Quit Safari and keep Chrome open/, "Last sync: No record", "Last check", "Last sync"],
    ["ja", /Safariを終了し、Chromeを開いたまま/, "最終同期: 記録なし", "最終確認", "最終同期"],
  ]) {
    const messages = JSON.parse(fs.readFileSync(`ChromeExtension/_locales/${lang}/messages.json`, "utf8"));
    const elements = new Map(["#profile", "#send", "#apply", "#status", "#sync-status", "#sync-time", "#check-time"]
      .map(id => [id, { dataset: {}, addEventListener() {} }]));
    const onChanged = event();
    const document = { documentElement: {}, querySelector: id => elements.get(id), querySelectorAll: () => [] };
    vm.runInNewContext(fs.readFileSync("ChromeExtension/popup.js", "utf8"), {
      document,
      chrome: {
        i18n: {
          getUILanguage: () => lang,
          getMessage: (key, value) => messages[key]?.message.replace("$value$", value) ?? "",
        },
        storage: { onChanged, local: { async get() { return { profileKey: "test", syncMonitor: monitor }; } } },
      },
    });
    await Promise.resolve();
    assert.equal(document.documentElement.lang, lang);
    assert.match(elements.get("#sync-status").textContent, waiting);
    assert.equal(elements.get("#sync-status").dataset.phase, "waitingForSafari");
    assert.equal(elements.get("#check-time").textContent, `${lastCheck}: ${new Date(monitor.checkedAt).toLocaleString(lang)}`);
    assert.equal(elements.get("#sync-time").textContent, `${lastSync}: ${new Date(monitor.lastSyncedAt).toLocaleString(lang)}`);
    await onChanged.fire({ profileKey: { newValue: "other" } }, "local");
    assert.equal(elements.get("#sync-time").textContent, noRecord);
    assert.equal(elements.get("#check-time").textContent, "");
    assert.equal(elements.get("#sync-status").dataset.phase, "waiting");
    assert.equal(elements.get("#sync-status").textContent, messages.sync_waiting.message);
  }
}
main().catch(error => { console.error(error); process.exitCode = 1; });
