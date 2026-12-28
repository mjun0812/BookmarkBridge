const host = "com.mjun0812.bookmarkbridge_probe";

chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  if (sender.url !== chrome.runtime.getURL("probe.html") || message?.type !== "probe") {
    return false;
  }

  runProbe().then(
    (result) => sendResponse({ ok: true, ...result }),
    (error) => sendResponse({ ok: false, error: error.message }),
  );
  return true;
});

async function runProbe() {
  const ping = await sendToHost("ping", "pong");
  const nodes = await chrome.bookmarks.getTree();
  const snapshot = await sendToHost("snapshot", "snapshotReceived", { nodes });
  return { ping, snapshot, nodes };
}

async function sendToHost(type, responseType, payload) {
  const requestId = crypto.randomUUID();
  const response = await chrome.runtime.sendNativeMessage(host, {
    protocolVersion: 1,
    requestId,
    type,
    payload,
  });

  if (
    response?.protocolVersion !== 1 ||
    response?.type !== responseType ||
    response?.requestId?.toLowerCase() !== requestId ||
    response?.origin !== chrome.runtime.getURL("")
  ) {
    throw new Error("Unexpected NativeHost response");
  }
  return response;
}
