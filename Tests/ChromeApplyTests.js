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
  chrome.runtime.connectNative ||= () => ({ postMessage() {}, onMessage: event(), onDisconnect: event() });
  chrome.storage.session ||= sessionStorage();
  chrome.alarms ||= { async get() {}, async create() {}, onAlarm: event() };
  for (const name of ["onCreated", "onChanged", "onMoved", "onRemoved", "onChildrenReordered", "onImportEnded"]) chrome.bookmarks[name] = event();
  return chrome;
}
/** Chrome keeps `chrome.storage.session` while the worker stops and starts again, and empties it when Chrome restarts. */
function sessionStorage(values = {}) {
  return {
    values,
    async get(key) { return key in values ? { [key]: structuredClone(values[key]) } : {}; },
    async set(items) { Object.assign(values, structuredClone(items)); },
    async remove(key) { delete values[key]; },
  };
}
/** Records each port the worker opens with `chrome.runtime.connectNative`, with what it posted. */
function nativePorts() {
  const ports = [];
  return {
    ports,
    connectNative(host) {
      const port = { host, posted: [], onMessage: event(), onDisconnect: event(),
        postMessage(message) { port.posted.push(structuredClone(message)); } };
      ports.push(port);
      return port;
    },
  };
}
const settle = () => new Promise(resolve => setImmediate(resolve));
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
      { id: "leaf", parentId: "1", title: "Before", url: "https://before.test/" },
    ] },
    { id: "3", parentId: "0", folderType: "mobile", title: "Mobile", children: [
      { id: "outside", parentId: "3", title: "Outside", children: [] },
    ] },
  ] }];
  const operationID = randomUUID().toUpperCase();
  const create = { operationID, phase: "create", rootIDs: ["1"], parentID: "1", nodeID: null,
    title: `BookmarkBridge pending ${operationID}`, url: "https://new.test/" };
  context.tree = tree;
  context.command = create;
  await vm.runInContext("executeCommand(command, tree)", context);
  assert.deepEqual(JSON.parse(JSON.stringify(calls)), [["create", { parentId: "1", title: create.title, url: create.url }]]);
  const update = { operationID, phase: "update", rootIDs: ["1"], parentID: "1", nodeID: "leaf",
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
  tree[0].children[0].children.push({ id: "staged", parentId: "1", title: create.title, url: create.url });
  await assert.rejects(vm.runInContext("executeCommand(command, tree)", context));
  context.command = { ...update, phase: "finalize", nodeID: "staged", title: "Final title", url: null,
    expectedTitle: create.title, expectedURL: create.url };
  await vm.runInContext("executeCommand(command, tree)", context);
  assert.deepEqual(JSON.parse(JSON.stringify(calls[2])), ["update", "staged", { title: "Final title" }]);
  const structural = { ...update, expectedParentID: "1", expectedIndex: 0, index: 1 };
  context.command = { ...structural, phase: "move" };
  await vm.runInContext("executeCommand(command, tree)", context);
  assert.deepEqual(JSON.parse(JSON.stringify(calls[3])), ["move", "leaf", { parentId: "1", index: 2 }]);
  context.command = { ...structural, phase: "delete", index: 0 };
  await vm.runInContext("executeCommand(command, tree)", context);
  assert.deepEqual(calls[4], ["remove", "leaf"]);
  tree[0].children[0].children.push({
    id: "folder", parentId: "1", title: "Folder", children: [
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
  await testOnlyTopLevelBarAndOtherAreAcceptedAsRoots();
  await testMoveAcrossRootsIsExecuted();
  await testRootsThemselvesCannotBeTargets();
  await testManualReadPreservesSnapshotRejection(tree);
  await testReceiptSurvivesWorkerRestart();
  await testAutomaticEventsCoalesceIntoOneFollowUpPoll();
  await testSyncMonitorReportsConditionsAndKeepsTheVerifiedTime();
  await testPopupShowsLastCheckAndLastSyncSeparately();
  await testPairingPageSendsTheTokenAndClosesItsTab();
  await testUnselectedProfileShowsItIsNotSelected();
  await testExtensionKeepsAConnectionAndChecksWhenAsked();
  await testExtensionReconnectsAfterTheConnectionCloses();
  await testUnselectedExtensionDoesNotKeepReconnecting();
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
async function testOnlyTopLevelBarAndOtherAreAcceptedAsRoots() {
  const writer = rootWriter();
  const command = pendingCreate(["1", "2"], "2");
  await writer.execute(command);
  assert.deepEqual(writer.calls(), [["create", { parentId: "2", title: command.title, url: command.url }]]);
  const invalidRoots = [[], ["1", "missing"], ["1", "0"], ["1", "bar-leaf"], ["1", "bar-folder"], ["bar-folder"],
    ["1", "3"], ["1", "untyped"], ["1", "4"], ["1", "policy"]];
  for (const rootIDs of invalidRoots) {
    await assert.rejects(writer.execute(pendingCreate(rootIDs, rootIDs.includes("bar-folder") ? "bar-folder" : "1")), undefined,
      `roots ${JSON.stringify(rootIDs)} must be rejected`);
  }
  await assert.rejects(writer.execute(pendingCreate(["policy"], "policy")));
  assert.equal(writer.calls().length, 1);
}
async function testMoveAcrossRootsIsExecuted() {
  const writer = rootWriter();
  await writer.execute({ operationID: randomUUID().toUpperCase(), phase: "move", rootIDs: ["1", "2"], parentID: "2", nodeID: "bar-leaf",
    title: "Leaf", url: "https://leaf.test/", expectedTitle: "Leaf", expectedURL: "https://leaf.test/",
    expectedParentID: "1", expectedIndex: 1, index: 0 });
  assert.deepEqual(writer.calls(), [["move", "bar-leaf", { parentId: "2", index: 0 }]]);
}
async function testRootsThemselvesCannotBeTargets() {
  const writer = rootWriter();
  const rootIDs = ["1", "2"];
  const bar = { operationID: randomUUID().toUpperCase(), rootIDs, parentID: "2", nodeID: "1", title: "Renamed", url: null,
    expectedTitle: "Bar", expectedURL: null, expectedParentID: "0", expectedIndex: 0, index: 0 };
  const other = { ...bar, parentID: "1", nodeID: "2", expectedTitle: "Other", expectedIndex: 1 };
  for (const command of [bar, other]) {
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
  const read = 'handle({ action: "read" })';
  await assert.rejects(vm.runInContext(read, context), /Review required/);
  assert.deepEqual(messages.splice(0), ["ping", "snapshot"]);
  readFails = true;
  await assert.rejects(vm.runInContext(read, context), /Read failed/);
  assert.deepEqual(messages, ["ping", "readError"]);
}
async function testReceiptSurvivesWorkerRestart() {
  const installationID = randomUUID();
  const operationID = randomUUID().toUpperCase();
  const storage = { installationID };
  const tree = [{ id: "0", title: "", children: [{ id: "1", parentId: "0", title: "Bar", folderType: "bookmarks-bar", children: [] }] }];
  let creates = 0;
  let polls = 0;
  let resuming = false;
  const command = { installationID, operationID, phase: "create", rootIDs: ["1"], parentID: "1", nodeID: null,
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
        assert.equal(storage.applyAttempt.operationID, operationID, "attempt must be durable before the browser API runs");
        assert.equal(storage.applyAttempt.phase, "create");
        creates++;
        const node = { id: "created", parentId: details.parentId, title: details.title, url: "https://normalized.test/" };
        tree[0].children[0].children.push(node);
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
  await assert.rejects(vm.runInContext('handle({ action: "apply" })', first), /Native Host disconnected/);
  assert.equal(storage.applyReceipt?.operationID, operationID);
  resuming = true;
  const second = openWorker();
  const result = await vm.runInContext('handle({ action: "resume" })', second);
  assert.equal(result.phase, "synced");
  assert.equal(creates, 1);
}
async function testAutomaticEventsCoalesceIntoOneFollowUpPoll() {
  const installationID = randomUUID();
  const storage = { installationID };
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
  assert.ok(polls.every(message => message.installationID === installationID && !("profileKey" in message)));
}

async function testSyncMonitorReportsConditionsAndKeepsTheVerifiedTime() {
  const installationID = randomUUID();
  const storage = { installationID };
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
  await vm.runInContext('run({ action: "apply" })', worker);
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
    phase: "waitingForSafari", status: "Previously stored display text",
    checkedAt: 1795238400000, lastSyncedAt: 1795152000000,
  };
  for (const [lang, waiting, noRecord, lastCheck, lastSync] of [
    ["en", /Quit Safari and keep Chrome open/, "Last sync: No record", "Last check", "Last sync"],
    ["ja", /Safariを終了し、Chromeを開いたまま/, "最終同期: 記録なし", "最終確認", "最終同期"],
  ]) {
    const messages = JSON.parse(fs.readFileSync(`ChromeExtension/_locales/${lang}/messages.json`, "utf8"));
    const elements = new Map(["#send", "#apply", "#status", "#sync-status", "#sync-time", "#check-time"]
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
        storage: { onChanged, local: { async get() { return { syncMonitor: monitor }; } } },
      },
    });
    await Promise.resolve();
    assert.equal(document.documentElement.lang, lang);
    assert.match(elements.get("#sync-status").textContent, waiting);
    assert.equal(elements.get("#sync-status").dataset.phase, "waitingForSafari");
    assert.equal(elements.get("#check-time").textContent, `${lastCheck}: ${new Date(monitor.checkedAt).toLocaleString(lang)}`);
    assert.equal(elements.get("#sync-time").textContent, `${lastSync}: ${new Date(monitor.lastSyncedAt).toLocaleString(lang)}`);
    await onChanged.fire({ syncMonitor: { newValue: undefined } }, "local");
    assert.equal(elements.get("#sync-time").textContent, noRecord);
    assert.equal(elements.get("#check-time").textContent, "");
    assert.equal(elements.get("#sync-status").dataset.phase, "waiting");
    assert.equal(elements.get("#sync-status").textContent, messages.sync_waiting.message);
  }
}

async function testPairingPageSendsTheTokenAndClosesItsTab() {
  for (const [lang, result, closes] of [["en", { paired: true }, true], ["ja", { paired: false, error: "Reason from the app." }, false]]) {
    const messages = JSON.parse(fs.readFileSync(`ChromeExtension/_locales/${lang}/messages.json`, "utf8"));
    const status = { dataset: {} };
    const sent = [], removed = [], timers = [];
    vm.runInNewContext(fs.readFileSync("ChromeExtension/pair.js", "utf8"), {
      document: { documentElement: {}, querySelector: id => id === "#status" ? status : undefined, querySelectorAll: () => [] },
      location: { search: "?token=TOKEN-1" }, URLSearchParams,
      setTimeout(callback, delay) { timers.push({ callback, delay }); },
      chrome: {
        i18n: { getMessage: key => messages[key]?.message ?? "" },
        runtime: { async sendMessage(message) { sent.push(JSON.parse(JSON.stringify(message))); return result; } },
        tabs: { async getCurrent() { return { id: 42 }; }, async remove(id) { removed.push(id); } },
      },
    });
    assert.equal(status.textContent, messages.pairConnecting.message);
    await new Promise(resolve => setImmediate(resolve));
    assert.deepEqual(sent, [{ action: "pair", token: "TOKEN-1" }]);
    if (closes) {
      assert.equal(status.textContent, messages.pairConnected.message);
      assert.deepEqual(timers.map(timer => timer.delay), [3000]);
      await timers[0].callback();
      assert.deepEqual(removed, [42]);
    } else {
      assert.equal(status.textContent, `${messages.pairFailed.message} Reason from the app.`);
      assert.deepEqual(timers, [], "a page that could not pair stays open");
      assert.deepEqual(removed, []);
    }
  }

  for (const accepted of [true, false]) {
    const installationID = randomUUID();
    const native = [];
    const timers = [];
    const chrome = {
      runtime: {
        id: "bookmarkbridge",
        onMessage: event(),
        async sendNativeMessage(host, message) {
          native.push(structuredClone(message));
          return { protocolVersion: 1, requestId: message.requestId, accepted, type: "paired", error: accepted ? undefined : "Kept by the app." };
        },
      },
      storage: { local: { async get() { return { installationID }; }, async set() {} } },
      bookmarks: {},
    };
    const worker = workerContext({ crypto: { randomUUID }, chrome,
      setTimeout(callback) { timers.push(callback); return timers.length; }, clearTimeout() {} });
    vm.runInContext(fs.readFileSync("ChromeExtension/service-worker.js", "utf8"), worker);
    const reply = await new Promise(resolve => chrome.runtime.onMessage.fire({ action: "pair", token: "TOKEN-2" }, { id: "bookmarkbridge" }, resolve));
    assert.deepEqual(JSON.parse(JSON.stringify(reply)), accepted ? { paired: true } : { paired: false, error: "Kept by the app." });
    assert.equal(native.length, 1);
    assert.equal(native[0].type, "pair");
    assert.equal(native[0].pairingToken, "TOKEN-2");
    assert.equal(native[0].installationID, installationID);
    assert.ok(!("profileKey" in native[0]));
    assert.equal(timers.length, accepted ? 1 : 0, "a paired extension checks sync right away");
  }
}

async function testUnselectedProfileShowsItIsNotSelected() {
  const storage = { installationID: randomUUID() };
  const types = [];
  const chrome = {
    storage: { local: {
      async get(key) { return { [key]: structuredClone(storage[key]) }; },
      async set(values) { Object.assign(storage, structuredClone(values)); },
    } },
    runtime: {
      onMessage: event(),
      async sendNativeMessage(host, message) {
        types.push(message.type);
        return { protocolVersion: 1, requestId: message.requestId, accepted: false, type: "notSelected", syncPhase: "notSelected" };
      },
    },
    bookmarks: { async getTree() { return [{ id: "0", title: "Root", children: [] }]; } },
  };
  const worker = workerContext({ crypto: { randomUUID }, chrome });
  vm.runInContext(fs.readFileSync("ChromeExtension/service-worker.js", "utf8"), worker);
  await chrome.alarms.onAlarm.fire({ name: "bookmarkbridge-refresh" });
  assert.equal(storage.syncMonitor.phase, "notSelected");
  const applied = await vm.runInContext('run({ action: "apply" })', worker);
  assert.equal(applied.syncMonitor.phase, "notSelected");
  const read = await vm.runInContext('run({ action: "read" })', worker);
  assert.equal(read.message, "sync_notSelected");
  assert.deepEqual(types, ["applyPoll", "applyPoll", "ping"], "an unselected profile sends no bookmarks with a manual read");

  for (const lang of ["en", "ja"]) {
    const messages = JSON.parse(fs.readFileSync(`ChromeExtension/_locales/${lang}/messages.json`, "utf8"));
    const listeners = new Map();
    const elements = new Map(["#send", "#apply", "#status", "#sync-status", "#sync-time", "#check-time"].map(id => [id, {
      dataset: {}, addEventListener(type, listener) { listeners.set(id, listener); },
    }]));
    vm.runInNewContext(fs.readFileSync("ChromeExtension/popup.js", "utf8"), {
      document: { documentElement: {}, querySelector: id => elements.get(id), querySelectorAll: () => [] },
      chrome: {
        i18n: { getUILanguage: () => lang, getMessage: (key, value) => messages[key]?.message.replace("$value$", value) ?? "" },
        storage: { onChanged: event(), local: { async get() { return { syncMonitor: storage.syncMonitor }; } } },
        runtime: { async sendMessage() { return { message: "sync_notSelected" }; } },
      },
    });
    await Promise.resolve();
    assert.equal(elements.get("#sync-status").textContent, messages.sync_notSelected.message);
    await listeners.get("#send")();
    assert.equal(elements.get("#status").textContent, messages.sync_notSelected.message);
  }
}
const upToDate = message => ({ protocolVersion: 1, requestId: message.requestId, accepted: true, type: "applyCommand", command: null, syncPhase: "upToDate" });
const notSelected = message => ({ protocolVersion: 1, requestId: message.requestId, accepted: false, type: "notSelected", syncPhase: "notSelected" });

/** What outlasts one worker in a Chrome profile, and what the Native Host and alarms saw. `reply` answers each one-off message. */
function profileState(reply) {
  return { session: sessionStorage(), local: { installationID: randomUUID() }, native: nativePorts(), sent: [], alarms: [], reply };
}
/** Starts a worker in the profile, with its own events and timers, as Chrome does each time the worker wakes. */
function profileWorker(state) {
  const chrome = {
    alarms: {
      async get(name) { return name === "bookmarkbridge-refresh" ? { name, periodInMinutes: 2 } : undefined; },
      async create(name, info) { state.alarms.push([name, structuredClone(info)]); },
      onAlarm: event(),
    },
    storage: {
      local: {
        async get(key) { return { [key]: structuredClone(state.local[key]) }; },
        async set(values) { Object.assign(state.local, structuredClone(values)); },
      },
      session: state.session,
    },
    runtime: {
      id: "bookmarkbridge",
      onMessage: event(),
      connectNative: state.native.connectNative,
      async sendNativeMessage(host, message) { state.sent.push(message.type); return state.reply(message); },
    },
    bookmarks: { async getTree() { return [{ id: "0", title: "Root", children: [] }]; } },
  };
  const timers = new Map();
  let nextTimer = 0;
  const worker = workerContext({ crypto: { randomUUID }, chrome,
    setTimeout(callback) { const id = ++nextTimer; timers.set(id, callback); return id; },
    clearTimeout(id) { timers.delete(id); },
  });
  vm.runInContext(fs.readFileSync("ChromeExtension/service-worker.js", "utf8"), worker);
  return {
    chrome, timers,
    async runTimers() { const callbacks = [...timers.values()]; timers.clear(); await Promise.all(callbacks.map(callback => callback())); },
  };
}
const checkNow = port => ({ protocolVersion: 1, requestId: port.posted[0].requestId, type: "checkNow", accepted: true });

async function testExtensionKeepsAConnectionAndChecksWhenAsked() {
  let gate;
  const state = profileState(async message => { await gate; return upToDate(message); });
  const worker = profileWorker(state);
  await settle();
  const { ports } = state.native;
  assert.equal(ports.length, 1, "the worker opens a connection as it starts");
  assert.equal(ports[0].host, "com.mjun0812.bookmarkbridge");
  assert.equal(ports[0].posted.length, 1);
  const [listen] = ports[0].posted;
  assert.equal(listen.type, "listen");
  assert.equal(listen.protocolVersion, 1);
  assert.equal(listen.installationID, state.local.installationID);
  assert.match(listen.requestId, /^[0-9a-f-]{36}$/);
  assert.deepEqual(state.sent, []);

  await ports[0].onMessage.fire(checkNow(ports[0]));
  await worker.runTimers();
  assert.deepEqual(state.sent, ["applyPoll"], "a request to check sends a sync check as its own message");

  let release;
  gate = new Promise(resolve => { release = resolve; });
  await ports[0].onMessage.fire(checkNow(ports[0]));
  const checking = worker.runTimers();
  await settle();
  assert.deepEqual(state.sent, ["applyPoll", "applyPoll"]);
  await ports[0].onMessage.fire(checkNow(ports[0]));
  await ports[0].onMessage.fire(checkNow(ports[0]));
  await worker.runTimers();
  assert.equal(state.sent.length, 2, "requests during a check wait for it");
  gate = undefined;
  release();
  await checking;
  assert.equal(worker.timers.size, 1, "requests during a check come down to one check after it");
  await worker.runTimers();
  assert.deepEqual(state.sent, ["applyPoll", "applyPoll", "applyPoll"]);
  assert.equal(worker.timers.size, 0);

  await worker.chrome.alarms.onAlarm.fire({ name: "bookmarkbridge-refresh" });
  await settle();
  assert.equal(state.sent.length, 4, "the scheduled check goes on while the connection is open");
  assert.equal(ports.length, 1, "an open connection is not opened again");
  assert.deepEqual(state.alarms, []);
}

async function testExtensionReconnectsAfterTheConnectionCloses() {
  const state = profileState(upToDate);
  const worker = profileWorker(state);
  await settle();
  const { ports } = state.native;
  assert.equal(ports.length, 1);
  await ports[0].onDisconnect.fire();
  assert.deepEqual(state.alarms, [["bookmarkbridge-connect", { delayInMinutes: 0.5 }]]);
  await settle();
  assert.equal(ports.length, 1, "the connection waits for the alarm before it opens again");
  await worker.chrome.alarms.onAlarm.fire({ name: "bookmarkbridge-connect" });
  await settle();
  assert.equal(ports.length, 2);
  assert.equal(ports[1].posted[0].type, "listen");

  await ports[1].onMessage.fire(checkNow(ports[1]));
  await worker.runTimers();
  assert.deepEqual(state.sent, ["applyPoll"]);
  await ports[1].onDisconnect.fire();
  assert.deepEqual(state.alarms, [["bookmarkbridge-connect", { delayInMinutes: 0.5 }], ["bookmarkbridge-connect", { delayInMinutes: 0.5 }]]);
  await worker.chrome.alarms.onAlarm.fire({ name: "bookmarkbridge-refresh" });
  assert.deepEqual(state.sent, ["applyPoll", "applyPoll"], "without a connection the scheduled check still syncs");
}

async function testUnselectedExtensionDoesNotKeepReconnecting() {
  let selected = false;
  const state = profileState(message => selected ? upToDate(message) : notSelected(message));
  profileWorker(state);
  await settle();
  const { ports } = state.native;
  assert.equal(ports.length, 1);
  await ports[0].onMessage.fire(notSelected(ports[0].posted[0]));
  await ports[0].onDisconnect.fire();
  await settle();
  assert.deepEqual(state.alarms, [], "a connection the app refused is not opened again");
  assert.equal(state.session.values.notSelected, true);

  const woken = profileWorker(state);
  await settle();
  await woken.chrome.alarms.onAlarm.fire({ name: "bookmarkbridge-refresh" });
  await settle();
  assert.deepEqual(state.sent, ["applyPoll"]);
  assert.equal(ports.length, 1, "an unselected profile opens no connection when its worker wakes");
  assert.equal(state.session.values.notSelected, true);

  selected = true;
  await woken.chrome.alarms.onAlarm.fire({ name: "bookmarkbridge-refresh" });
  await settle();
  assert.equal(ports.length, 2, "a check the app accepts opens the connection");
  assert.equal(state.session.values.notSelected, undefined);

  const pairing = profileState(message => message.type === "pair"
    ? { protocolVersion: 1, requestId: message.requestId, accepted: true, type: "paired" } : notSelected(message));
  pairing.session.values.notSelected = true;
  const unpaired = profileWorker(pairing);
  await settle();
  assert.equal(pairing.native.ports.length, 0);
  await new Promise(resolve => unpaired.chrome.runtime.onMessage.fire({ action: "pair", token: "TOKEN" }, { id: "bookmarkbridge" }, resolve));
  await settle();
  assert.equal(pairing.native.ports.length, 1, "pairing opens the connection");
  assert.equal(pairing.session.values.notSelected, undefined);

  const restarted = profileState(notSelected);
  profileWorker(restarted);
  await settle();
  assert.equal(restarted.native.ports.length, 1, "after Chrome restarts, an unselected profile tries the connection once");
}

main().catch(error => { console.error(error); process.exitCode = 1; });
