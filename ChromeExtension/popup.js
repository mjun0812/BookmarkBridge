const profile = document.querySelector("#profile");
const read = document.querySelector("#send");
const apply = document.querySelector("#apply");
const status = document.querySelector("#status");
chrome.storage.local.get("profileKey").then(stored => { profile.value = stored.profileKey || "chrome-default"; });
read.addEventListener("click", () => run("read"));
apply.addEventListener("click", () => run("apply"));
async function run(action) {
  read.disabled = apply.disabled = true;
  status.textContent = action === "read" ? "Reading…" : "Applying approved plan… You can reopen this popup after an interruption.";
  try {
    const result = await chrome.runtime.sendMessage({ action, profileKey: profile.value });
    status.textContent = result.error || result.status;
  } catch (error) { status.textContent = error.message; }
  finally { read.disabled = apply.disabled = false; }
}
