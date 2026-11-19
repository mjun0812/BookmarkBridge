const host = "com.mjun0812.bookmarkbridge";
const profile = document.querySelector("#profile");
const button = document.querySelector("#send");
const status = document.querySelector("#status");
profile.value = localStorage.getItem("profileKey") || "chrome-default";

button.addEventListener("click", async () => {
  const profileKey = profile.value;
  if (!/^[A-Za-z0-9_-]{1,64}$/.test(profileKey)) {
    status.textContent = "Use 1–64 letters, numbers, underscores or hyphens.";
    return;
  }
  localStorage.setItem("profileKey", profileKey);
  button.disabled = true;
  status.textContent = "Reading…";
  let pinged = false;
  try {
    await send("ping", profileKey, "pong");
    pinged = true;
    const nodes = await chrome.bookmarks.getTree();
    const result = await send("snapshot", profileKey, "snapshotReceived", { nodes });
    status.textContent = `Accepted ${result.nodeCount} items. This is a point-in-time snapshot.`;
  } catch (error) {
    if (pinged) {
      try { await send("readError", profileKey, "readErrorReceived"); } catch {}
    }
    status.textContent = error.message;
  } finally {
    button.disabled = false;
  }
});

async function send(type, profileKey, expected, payload) {
  const requestId = crypto.randomUUID();
  const response = await chrome.runtime.sendNativeMessage(host, {
    protocolVersion: 1, requestId, type, profileKey, payload,
  });
  if (response?.protocolVersion !== 1 || response?.requestId?.toLowerCase() !== requestId) {
    throw new Error("Invalid Native Host response.");
  }
  if (!response.accepted || response.type !== expected) {
    throw new Error(response.error || "Snapshot rejected by app.");
  }
  return response;
}
