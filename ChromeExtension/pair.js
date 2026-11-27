document.documentElement.lang = chrome.i18n.getMessage("contentLanguage");
document.title = chrome.i18n.getMessage("extensionName");
for (const element of document.querySelectorAll("[data-message]")) {
  element.textContent = chrome.i18n.getMessage(element.dataset.message);
}

// The app opens this page in the Chrome profile the person chose. Only that profile's extension receives the token,
// so sending it back tells the app which installation belongs to the profile.
const status = document.querySelector("#status");
const token = new URLSearchParams(location.search).get("token");
status.textContent = chrome.i18n.getMessage("pairConnecting");
chrome.runtime.sendMessage({ action: "pair", token }).then(result => {
  if (!result?.paired) {
    // A failed page stays open, so its reason can be read.
    status.textContent = [chrome.i18n.getMessage("pairFailed"), result?.error].filter(Boolean).join(" ");
    return;
  }
  status.textContent = chrome.i18n.getMessage("pairConnected");
  setTimeout(async () => chrome.tabs.remove((await chrome.tabs.getCurrent()).id), 3000);
}, () => { status.textContent = chrome.i18n.getMessage("pairFailed"); });
