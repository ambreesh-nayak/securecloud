const statusLine = document.querySelector("#status");
const services = document.querySelector("#services");
async function showInventory() {
  try {
    const response = await fetch("/api/v1/inventory", { signal: AbortSignal.timeout(10000) });
    if (!response.ok) throw new Error("Inventory unavailable");
    const items = await response.json();
    if (!Array.isArray(items)) throw new Error("Unexpected inventory response");
    for (const item of items) {
      const row = services.insertRow();
      for (const value of [item.serviceName, item.ownerTeam, item.criticality]) {
        row.insertCell().textContent = value;
      }
    }
    statusLine.textContent = items.length + " services loaded.";
  } catch {
    statusLine.textContent = "Inventory unavailable. Retry in a moment.";
  }
}
showInventory();
