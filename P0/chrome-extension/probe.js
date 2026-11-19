const button = document.querySelector("button");
const output = document.querySelector("pre");

button.addEventListener("click", async () => {
  button.disabled = true;
  output.textContent = "Reading…";
  try {
    const result = await chrome.runtime.sendMessage({ type: "probe" });
    output.textContent = JSON.stringify(result, null, 2);
  } catch (error) {
    output.textContent = JSON.stringify({ ok: false, error: error.message });
  } finally {
    button.disabled = false;
  }
});
