const language = chrome.i18n.getUILanguage();
document.documentElement.lang = chrome.i18n.getMessage("contentLanguage");
document.title = chrome.i18n.getMessage("extensionName");
for (const element of document.querySelectorAll("[data-message]")) {
  element.textContent = chrome.i18n.getMessage(element.dataset.message);
}

const read = document.querySelector("#send");
const apply = document.querySelector("#apply");
const status = document.querySelector("#status");
const syncStatus = document.querySelector("#sync-status");
const checkTime = document.querySelector("#check-time");
const syncTime = document.querySelector("#sync-time");
let syncMonitor;

function renderSyncStatus() {
  const phase = syncMonitor ? syncMonitor.phase ?? "unknown" : "waiting";
  syncStatus.textContent = chrome.i18n.getMessage(`sync_${phase}`) || chrome.i18n.getMessage("sync_unknown");
  syncStatus.dataset.phase = phase;
  checkTime.textContent = syncMonitor
    ? chrome.i18n.getMessage("lastCheck", new Date(syncMonitor.checkedAt).toLocaleString(language)) : "";
  syncTime.textContent = syncMonitor?.lastSyncedAt == null
    ? chrome.i18n.getMessage("noSyncRecord")
    : chrome.i18n.getMessage("lastSync", new Date(syncMonitor.lastSyncedAt).toLocaleString(language));
}

renderSyncStatus();
chrome.storage.local.get("syncMonitor").then(stored => {
  syncMonitor = stored.syncMonitor;
  renderSyncStatus();
});
chrome.storage.onChanged.addListener((changes, area) => {
  if (area !== "local" || !changes.syncMonitor) return;
  syncMonitor = changes.syncMonitor.newValue;
  renderSyncStatus();
});
read.addEventListener("click", () => run("read"));
apply.addEventListener("click", () => run("apply"));

async function run(action) {
  read.disabled = apply.disabled = true;
  status.textContent = chrome.i18n.getMessage(action === "read" ? "reading" : "checking");
  try {
    const result = await chrome.runtime.sendMessage({ action });
    if (result.syncMonitor) {
      syncMonitor = result.syncMonitor;
      renderSyncStatus();
      status.textContent = "";
      return;
    }
    status.textContent = result.message === "readAccepted"
      ? chrome.i18n.getMessage("readAccepted", result.nodeCount.toLocaleString(language))
      : chrome.i18n.getMessage(result.message);
  } catch {
    status.textContent = chrome.i18n.getMessage(action === "read" ? "readFailed" : "sync_failed");
  } finally {
    read.disabled = apply.disabled = false;
  }
}
