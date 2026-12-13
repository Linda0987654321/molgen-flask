// Column controls use the rows already loaded by the search. Multi-select is OR
// within a column and AND between columns. Export uses this same row order.
document.querySelectorAll("[data-findings]").forEach(initFindings);

function initFindings(table) {
  const card = table.closest(".results-card");
  const counter = card.querySelector("[data-row-count]");
  const empty = card.querySelector("[data-filter-empty]");
  const exportButton = card.querySelector("[data-export-results]");
  const menu = card.querySelector("[data-filter-menu]");
  const options = menu.querySelector("[data-filter-options]");
  const selectAll = menu.querySelector("[data-select-all]");
  const headings = [...table.tHead.rows[0].cells];
  const rows = [...table.tBodies[0].rows];
  const filters = new Map();
  const collator = new Intl.Collator(undefined, { numeric: true, sensitivity: "base" });
  let sort = null;
  let openColumn = null;
  let opener = null;

  function renderRows() {
    const ordered = [...rows];
    if (sort) {
      ordered.sort((left, right) => sort.direction * compare(left, right, sort.index));
    }
    let shown = 0;
    for (const row of ordered) {
      row.hidden = [...filters].some(([index, selected]) => !selected.has(value(row, index)));
      if (!row.hidden) shown += 1;
      table.tBodies[0].append(row);
    }
    counter.textContent = shown + (shown === 1 ? " record" : " records");
    empty.hidden = shown !== 0;
    exportButton.disabled = shown === 0;
    for (const [index, heading] of headings.entries()) {
      const button = heading.querySelector("[data-column-menu]");
      if (!button) continue;
      const isFiltered = filters.has(index);
      button.classList.toggle("is-filtered", isFiltered);
      button.setAttribute("aria-label", "Sort and filter " + heading.dataset.column +
        (isFiltered ? ", filter applied" : ""));
      if (sort?.index === index) {
        heading.setAttribute("aria-sort", sort.direction === 1 ? "ascending" : "descending");
      } else {
        heading.removeAttribute("aria-sort");
      }
    }
  }

  function value(row, index) {
    return row.cells[index].dataset.value || "";
  }

  function compare(left, right, index) {
    const a = left.cells[index].dataset.sort ?? value(left, index);
    const b = right.cells[index].dataset.sort ?? value(right, index);
    if (headings[index].dataset.column === "HGVS variant") {
      const first = a.match(/:c\.([0-9]+)([+-][0-9]+)?/);
      const second = b.match(/:c\.([0-9]+)([+-][0-9]+)?/);
      if (first && second) {
        const difference = Number(first[1]) - Number(second[1]) ||
          Number(first[2] || 0) - Number(second[2] || 0);
        if (difference) return difference;
      }
    }
    return collator.compare(a, b);
  }

  function showMenu(index, button) {
    if (menu.matches(":popover-open")) menu.hidePopover();
    if (opener) opener.setAttribute("aria-expanded", "false");
    openColumn = index;
    opener = button;
    button.setAttribute("aria-expanded", "true");
    menu.querySelector("[data-menu-title]").textContent = headings[index].dataset.column;
    const values = [...new Set(rows.map((row) => value(row, index)))].sort(collator.compare);
    options.replaceChildren();
    for (const text of values) {
      const label = document.createElement("label");
      const checkbox = document.createElement("input");
      checkbox.type = "checkbox";
      checkbox.value = text;
      checkbox.checked = !filters.has(index) || filters.get(index).has(text);
      label.append(checkbox, document.createTextNode(text || "(Blank)"));
      options.append(label);
    }
    updateSelectAll();
    menu.showPopover();
    const origin = button.getBoundingClientRect();
    const bounds = menu.getBoundingClientRect();
    menu.style.left = Math.max(8, Math.min(origin.left, innerWidth - bounds.width - 8)) + "px";
    menu.style.top = Math.max(8, Math.min(origin.bottom + 4, innerHeight - bounds.height - 8)) + "px";
  }

  function updateSelectAll() {
    const checked = options.querySelectorAll("input:checked").length;
    selectAll.checked = checked === options.children.length;
    selectAll.indeterminate = checked > 0 && checked < options.children.length;
  }

  selectAll.addEventListener("change", () => {
    options.querySelectorAll("input").forEach((input) => { input.checked = selectAll.checked; });
    updateSelectAll();
  });
  options.addEventListener("change", updateSelectAll);

  function closeMenu() {
    menu.hidePopover();
    opener?.focus();
  }

  for (const [index, heading] of headings.entries()) {
    const button = heading.querySelector("[data-column-menu]");
    if (!button) continue;
    heading.querySelector("[data-static-heading]").hidden = true;
    button.hidden = false;
    button.addEventListener("click", () => {
      if (menu.matches(":popover-open") && opener === button) closeMenu();
      else showMenu(index, button);
    });
  }

  menu.addEventListener("toggle", () => {
    if (!menu.matches(":popover-open") && opener) opener.setAttribute("aria-expanded", "false");
  });
  menu.querySelectorAll("[data-order]").forEach((button) => {
    button.addEventListener("click", () => {
      sort = { index: openColumn, direction: button.dataset.order === "asc" ? 1 : -1 };
      renderRows();
      closeMenu();
    });
  });
  menu.querySelector("[data-clear-filter]").addEventListener("click", () => {
    filters.delete(openColumn);
    renderRows();
    closeMenu();
  });
  menu.querySelector("[data-apply-filter]").addEventListener("click", () => {
    const selected = [...options.querySelectorAll("input:checked")].map((input) => input.value);
    if (selected.length === options.children.length) filters.delete(openColumn);
    else filters.set(openColumn, new Set(selected));
    renderRows();
    closeMenu();
  });

  exportButton.hidden = false;
  exportButton.addEventListener("click", () => {
    const csvHeadings = [...headings.flatMap((heading) => heading.dataset.column ? [heading.dataset.column] : []),
      "ClinVar", "Ensembl"];
    const visible = [...table.tBodies[0].rows].filter((row) => !row.hidden);
    const records = visible.map((row) => {
      const fields = [...row.cells].filter((cell) => "value" in cell.dataset)
        .map((cell) => cell.dataset.export ?? cell.dataset.value);
      const referenceLinks = [...row.querySelectorAll("[data-references] a")];
      fields.push(
        referenceLinks.find((link) => link.hostname === "www.ncbi.nlm.nih.gov")?.href || "",
        referenceLinks.find((link) => link.hostname === "www.ensembl.org")?.href || "",
      );
      return fields;
    });
    const csv = [csvHeadings, ...records].map((line) => line.map(csvCell).join(",")).join("\r\n");
    const url = URL.createObjectURL(new Blob(["\ufeff", csv + "\r\n"], {type: "text/csv;charset=utf-8"}));
    const download = document.createElement("a");
    download.href = url;
    download.download = "molgen-results.csv";
    download.click();
    setTimeout(() => URL.revokeObjectURL(url), 1000);
  });
}

function csvCell(value) {
  // Text beginning with a formula marker must remain text in Excel.
  const safe = /^[\s]*[=+@-]/.test(value) ? "'" + value : value;
  return '"' + safe.replaceAll('"', '""') + '"';
}

// Idle expiry is enforced by Flask. Checking its deadline never counts as activity.
const session = document.body.dataset;
if (session.sessionStatus) {
  let timer;
  let deadline;
  let lastSent = -Infinity;
  let checking = false;
  let signedOut = false;

  function schedule(seconds) {
    clearTimeout(timer);
    deadline = Date.now() + seconds * 1000;
    timer = setTimeout(checkSession, Math.max(100, seconds * 1000 + 50));
  }

  function signOut() {
    signedOut = true;
    clearTimeout(timer);
    document.body.classList.add("session-ending");
    location.replace(session.expiredLogin);
  }

  async function checkSession() {
    if (checking || signedOut) return;
    checking = true;
    try {
      const response = await fetch(session.sessionStatus, {cache: "no-store"});
      if (response.status === 401) signOut();
      else if (response.ok) schedule((await response.json()).seconds);
      else schedule(2);
    } catch {
      schedule(2);
    } finally {
      checking = false;
    }
  }

  async function recordActivity() {
    if (signedOut || performance.now() - lastSent < 10000) return;
    lastSent = performance.now();
    try {
      const response = await fetch(session.sessionActivity, {
        method: "POST",
        body: new URLSearchParams({csrf_token: session.csrf}),
      });
      if (response.status === 401) signOut();
      else if (response.ok) schedule((await response.json()).seconds);
    } catch {
      // Keep the existing deadline if the server cannot confirm the activity.
    }
  }

  schedule(Number(session.idleSeconds));
  for (const event of ["pointerdown", "keydown", "wheel", "touchmove"]) {
    document.addEventListener(event, recordActivity, {passive: true});
  }
  document.addEventListener("visibilitychange", () => {
    if (!document.hidden && Date.now() >= deadline) checkSession();
  });
  window.addEventListener("pageshow", (event) => {
    if (event.persisted) checkSession();
  });
}

// A small Easter egg for exactly "42"; normal HGVS submissions still go to Flask.
const dolphinForm = document.querySelector("[data-dolphin-form]");
dolphinForm?.addEventListener("submit", (event) => {
  if (dolphinForm.elements.hgvs.value.trim() !== "42") return;
  event.preventDefault();
  document.querySelector(".dolphin-pod")?.remove();
  const pod = document.createElement("div");
  pod.className = "dolphin-pod";
  pod.setAttribute("role", "status");
  pod.innerHTML = '<span class="sr-only">Three dolphins swim past.</span>' +
    '<span aria-hidden="true">🐬</span><span aria-hidden="true">🐬</span><span aria-hidden="true">🐬</span>';
  document.body.append(pod);
  setTimeout(() => pod.remove(), 5800);
});
