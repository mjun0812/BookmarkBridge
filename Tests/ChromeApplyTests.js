const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const { randomUUID } = require("node:crypto");

async function main() {
  const calls = [];
  const context = vm.createContext({
    crypto: { randomUUID },
    chrome: {
      runtime: { onMessage: { addListener() {} } },
      storage: { local: { async get() { return { installationID: randomUUID() }; }, async set() {} } },
      bookmarks: {
        async create(details) { calls.push(["create", details]); return { ...details, id: "new" }; },
        async update(id, changes) { calls.push(["update", id, changes]); return { ...changes, id }; },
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
  const create = { operationID, phase: "create", rootID: "managed", parentID: "managed", nodeID: null,
    title: `BookmarkBridge pending ${operationID}`, url: "https://new.test/" };
  context.tree = tree;
  context.command = create;
  await vm.runInContext("executeCommand(command, tree)", context);
  assert.deepEqual(JSON.parse(JSON.stringify(calls)), [["create", { parentId: "managed", title: create.title, url: create.url }]]);
  const update = { operationID, phase: "update", rootID: "managed", parentID: "managed", nodeID: "leaf",
    title: "After", url: "https://after.test/", expectedTitle: "Before", expectedURL: "https://before.test/" };
  context.command = update;
  await vm.runInContext("executeCommand(command, tree)", context);
  assert.deepEqual(JSON.parse(JSON.stringify(calls[1])), ["update", "leaf", { title: "After", url: "https://after.test/" }]);
  for (const command of [
    { ...create, parentID: "outside" }, { ...create, rootID: "1", parentID: "1" },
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
  assert.equal(calls.length, 3);
  await testReceiptSurvivesWorkerRestart();
  console.log("Chrome writer: scoped create/update, protected ancestors, preconditions and marker recovery passed.");
}
async function testReceiptSurvivesWorkerRestart() {
  const installationID = randomUUID();
  const operationID = randomUUID().toUpperCase();
  const storage = { installationID };
  const tree = [{ id: "0", title: "", children: [{ id: "1", parentId: "0", title: "Bar", folderType: "bookmarks-bar", children: [
    { id: "managed", parentId: "1", title: "Managed", children: [] },
  ] }] }];
  let creates = 0;
  let polls = 0;
  let resuming = false;
  const command = { installationID, operationID, phase: "create", rootID: "managed", parentID: "managed", nodeID: null,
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
        assert.equal(message.receipt.operationID, operationID);
        assert.equal(message.receipt.phase, "create");
        assert.equal(message.receipt.nodeID, "created");
        assert.equal(message.receipt.actualURL, "https://normalized.test/");
        assert.equal(message.receipt.error, null);
        return { protocolVersion: 1, requestId: message.requestId, accepted: true, type: "applyCommand", command: null, applyStatus: "verified" };
      },
    },
    bookmarks: {
      async getTree() { return structuredClone(tree); },
      async create(details) {
        creates++;
        const node = { id: "created", parentId: details.parentId, title: details.title, url: "https://normalized.test/" };
        tree[0].children[0].children[0].children.push(node);
        return structuredClone(node);
      },
    },
  };
  const openWorker = () => {
    const worker = vm.createContext({ crypto: { randomUUID }, chrome });
    vm.runInContext(fs.readFileSync("ChromeExtension/service-worker.js", "utf8"), worker);
    return worker;
  };
  const first = openWorker();
  await assert.rejects(vm.runInContext('handle({ action: "apply", profileKey: "test" })', first), /Native Host disconnected/);
  assert.equal(storage.lastApplyReceipt?.receipt.operationID, operationID);
  assert.equal(storage.lastApplyReceipt?.profileKey, "test");
  resuming = true;
  const second = openWorker();
  const result = await vm.runInContext('handle({ action: "apply", profileKey: "test" })', second);
  assert.equal(result.status, "verified");
  assert.equal(creates, 1);
}
main().catch(error => { console.error(error); process.exitCode = 1; });
