if (navigator.clipboard?.writeText) {
  const button = document.querySelector("[data-copy]");
  const commands = document.getElementById(button.dataset.copy);
  const status = document.querySelector(".copy-status");

  button.hidden = false;
  button.addEventListener("click", async () => {
    try {
      await navigator.clipboard.writeText(commands.textContent);
      status.textContent = "Commands copied.";
    } catch {
      status.textContent = "Select and copy the commands from the terminal block.";
    }
  });
}
