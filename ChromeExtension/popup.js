const profile = document.querySelector("#profile");
const read = document.querySelector("#send");
const apply = document.querySelector("#apply");
const status = document.querySelector("#status");
const syncStatus = document.querySelector("#sync-status");
const checkTime = document.querySelector("#check-time");
const syncTime = document.querySelector("#sync-time");
let activeProfile;
let syncMonitor;

function renderSyncStatus() {
  const monitor = syncMonitor?.profileKey === activeProfile ? syncMonitor : null;
  syncStatus.textContent = monitor?.status ?? "Waiting for a sync check. Open the app and keep Chrome open.";
  syncStatus.dataset.phase = monitor?.phase ?? "waiting";
  checkTime.textContent = monitor ? `Last check: ${new Date(monitor.checkedAt).toLocaleString()}` : "";
  syncTime.textContent = `Last sync: ${monitor?.lastSyncedAt == null ? "No record" : new Date(monitor.lastSyncedAt).toLocaleString()}`;
}

chrome.storage.local.get(["profileKey", "syncMonitor"]).then(stored => {
  profile.value = stored.profileKey || "chrome-default";
  activeProfile = profile.value;
  syncMonitor = stored.syncMonitor;
  renderSyncStatus();
});
chrome.storage.onChanged.addListener((changes, area) => {
  if (area !== "local") return;
  if (changes.profileKey) activeProfile = changes.profileKey.newValue;
  if (changes.syncMonitor) syncMonitor = changes.syncMonitor.newValue;
  renderSyncStatus();
});
read.addEventListener("click", () => run("read"));
apply.addEventListener("click", () => run("apply"));
async function run(action) {
  profile.disabled = read.disabled = apply.disabled = true;
  status.textContent = action === "read" ? "Reading…" : "Checking sync…";
  try {
    const result = await chrome.runtime.sendMessage({ action, profileKey: profile.value });
    if (result.syncMonitor) {
      syncMonitor = result.syncMonitor;
      activeProfile = syncMonitor.profileKey;
      renderSyncStatus();
      status.textContent = "";
      return;
    }
    status.textContent = result.error || result.status;
  } catch (error) { status.textContent = error.message; }
  finally { profile.disabled = read.disabled = apply.disabled = false; }
}
