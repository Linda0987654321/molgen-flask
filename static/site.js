// Copy the current GET URL, including its search and filter parameters.
const copyButton = document.querySelector("[data-copy-url]");
if (copyButton && navigator.clipboard) {
  const status = document.querySelector("[data-copy-status]");
  copyButton.hidden = false;
  copyButton.addEventListener("click", async () => {
    try {
      await navigator.clipboard.writeText(window.location.href);
      copyButton.textContent = "Link copied";
      status.textContent = "Search link copied to the clipboard.";
    } catch {
      status.textContent = "Copy the search link from the browser address bar.";
      copyButton.textContent = "Copy from address bar";
    }
  });
}

// Switch the displayed cohort counts and scale the meters to the selected series.
// Each meter already has a server-rendered default so the chart works without JavaScript.
const chart = document.querySelector("[data-chart]");
if (chart) {
  const toggle = chart.querySelector("[data-chart-toggle]");
  const checkbox = toggle.querySelector("input");
  const description = chart.querySelector("[data-series-description]");
  const meters = [...chart.querySelectorAll("meter")];

  if (meters.some((meter) => Number(meter.dataset.uncertain) > 0)) {
    toggle.hidden = false;
    checkbox.addEventListener("change", () => {
      const series = checkbox.checked ? "uncertain" : "confirmed";
      const values = meters.map((meter) => Number(meter.dataset[series]));
      const maximum = Math.max(1, ...values);
      meters.forEach((meter, index) => {
        meter.max = maximum;
        meter.value = values[index];
        meter.nextElementSibling.textContent = String(values[index]);
      });
      description.textContent = checkbox.checked
        ? "Findings of uncertain significance"
        : "Pathogenic or likely pathogenic findings";
    });
  }
}
