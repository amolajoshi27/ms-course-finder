const defaultCountries = ["Germany", "Netherlands", "Singapore"];
const defaultSpecializations = [
  "Computer Science",
  "Data Science",
  "Artificial Intelligence",
  "Machine Learning",
  "Cybersecurity",
  "Information Technology",
  "Software Engineering"
];

const state = {
  countries: JSON.parse(localStorage.getItem("mscf:countries") || "null") || defaultCountries,
  specializations: new Set(defaultSpecializations),
  rows: [],
  filteredRows: []
};

const el = {
  countryList: document.getElementById("countryList"),
  countryForm: document.getElementById("countryForm"),
  countryInput: document.getElementById("countryInput"),
  resetCountries: document.getElementById("resetCountries"),
  specializationList: document.getElementById("specializationList"),
  limitInput: document.getElementById("limitInput"),
  runResearch: document.getElementById("runResearch"),
  agentMode: document.getElementById("agentMode"),
  countryCount: document.getElementById("countryCount"),
  resultCount: document.getElementById("resultCount"),
  generatedAt: document.getElementById("generatedAt"),
  searchInput: document.getElementById("searchInput"),
  countryFilter: document.getElementById("countryFilter"),
  languageFilter: document.getElementById("languageFilter"),
  exportCsv: document.getElementById("exportCsv"),
  summary: document.getElementById("summary"),
  agentTrace: document.getElementById("agentTrace"),
  resultsBody: document.getElementById("resultsBody"),
  rateStatus: document.getElementById("rateStatus")
};

function saveCountries() {
  localStorage.setItem("mscf:countries", JSON.stringify(state.countries));
}

function formatInr(value) {
  if (value === null || value === undefined || value === "") return "NA";
  const number = Number(value);
  if (!Number.isFinite(number)) return "NA";
  return new Intl.NumberFormat("en-IN", {
    style: "currency",
    currency: "INR",
    maximumFractionDigits: 0
  }).format(number);
}

function formatCost(value, freeLabel = "Free tuition") {
  if (value === null || value === undefined || value === "") return "Not found";
  const number = Number(value);
  if (!Number.isFinite(number)) return "Not found";
  if (number === 0) return freeLabel;
  return formatInr(number);
}

function formatDate(value) {
  if (!value) return "Not run";
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return value;
  return date.toLocaleString();
}

function escapeHtml(value) {
  return String(value ?? "")
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#039;");
}

function renderCountries() {
  el.countryList.innerHTML = "";
  state.countries.forEach((country) => {
    const chip = document.createElement("span");
    chip.className = "chip";
    chip.innerHTML = `${escapeHtml(country)} <button title="Remove ${escapeHtml(country)}" aria-label="Remove ${escapeHtml(country)}">×</button>`;
    chip.querySelector("button").addEventListener("click", () => {
      state.countries = state.countries.filter((item) => item !== country);
      saveCountries();
      renderCountries();
      applyFilters();
    });
    el.countryList.appendChild(chip);
  });

  el.countryCount.textContent = state.countries.length;
  renderCountryFilter();
}

function renderCountryFilter() {
  const current = el.countryFilter.value;
  el.countryFilter.innerHTML = '<option value="">All countries</option>';
  state.countries.forEach((country) => {
    const option = document.createElement("option");
    option.value = country;
    option.textContent = country;
    el.countryFilter.appendChild(option);
  });
  el.countryFilter.value = current;
}

function renderSpecializations() {
  el.specializationList.innerHTML = "";
  defaultSpecializations.forEach((item) => {
    const label = document.createElement("label");
    label.className = "check";
    label.innerHTML = `<input type="checkbox" checked value="${escapeHtml(item)}" /> <span>${escapeHtml(item)}</span>`;
    label.querySelector("input").addEventListener("change", (event) => {
      if (event.target.checked) state.specializations.add(item);
      else state.specializations.delete(item);
    });
    el.specializationList.appendChild(label);
  });
}

function rowSearchText(row) {
  return [
    row.country,
    row.university,
    row.city,
    row.courseName,
    row.degreeType,
    row.teachingLanguage,
    ...(row.topics || [])
  ]
    .join(" ")
    .toLowerCase();
}

function applyFilters() {
  const query = el.searchInput.value.trim().toLowerCase();
  const country = el.countryFilter.value;
  const language = el.languageFilter.value.toLowerCase();

  state.filteredRows = state.rows.filter((row) => {
    const matchesQuery = !query || rowSearchText(row).includes(query);
    const matchesCountry = !country || row.country === country;
    const matchesLanguage = !language || String(row.teachingLanguage || "").toLowerCase().includes(language);
    return matchesQuery && matchesCountry && matchesLanguage;
  });

  renderResults();
}

function renderResults() {
  el.resultCount.textContent = state.filteredRows.length;
  if (state.filteredRows.length === 0) {
    el.resultsBody.innerHTML = '<tr><td colspan="8" class="empty">No matching courses yet.</td></tr>';
    return;
  }

  el.resultsBody.innerHTML = state.filteredRows
    .map((row, index) => {
      const topics = (row.topics || []).slice(0, 8).map((topic) => `<span class="topic">${escapeHtml(topic)}</span>`).join("");
      const sources = (row.sources || [])
        .slice(0, 5)
        .map((source) => {
          const label = source.label || source.url || "Source";
          const url = source.url || "#";
          return `<a href="${escapeHtml(url)}" target="_blank" rel="noreferrer">${escapeHtml(label)}</a>`;
        })
        .join("");
      const confidence = String(row.confidence || "low").toLowerCase();
      return `
        <tr>
          <td>${escapeHtml(row.qsRank ?? index + 1)}</td>
          <td>
            <div class="course-title">${escapeHtml(row.university || "Unknown university")}</div>
            <div class="course-sub">${escapeHtml(row.courseName || "Course not specified")}</div>
            <div class="course-sub">${escapeHtml(row.degreeType || "")} ${row.durationMonths ? `• ${escapeHtml(row.durationMonths)} months` : ""}</div>
          </td>
          <td>${escapeHtml(row.country || "")}<div class="course-sub">${escapeHtml(row.city || "")}</div></td>
          <td>${escapeHtml(row.teachingLanguage || "NA")}</td>
          <td><div class="topic-list">${topics || '<span class="course-sub">NA</span>'}</div></td>
          <td>
            <div class="cost-stack">
              <span>Tuition/year: ${formatCost(row.tuitionPerYearInr)}</span>
              <span>Full course tuition: ${formatCost(row.tuitionFullCourseInr)}</span>
              <span>Living/year: ${formatCost(row.livingCostPerYearInr, "Free")}</span>
              <strong>Total estimate: ${formatCost(row.totalEstimatedInr, "Free")}</strong>
            </div>
          </td>
          <td><div class="source-list">${sources || '<span class="course-sub">No source</span>'}</div></td>
          <td><span class="badge ${escapeHtml(confidence)}">${escapeHtml(row.confidence || "low")}</span></td>
        </tr>
      `;
    })
    .join("");
}

function toCsvValue(value) {
  const text = Array.isArray(value) ? value.join("; ") : String(value ?? "");
  return `"${text.replaceAll('"', '""')}"`;
}

function exportCsv() {
  const headers = [
    "country",
    "qsRank",
    "university",
    "city",
    "courseName",
    "degreeType",
    "durationMonths",
    "teachingLanguage",
    "topics",
    "tuitionPerYearInr",
    "tuitionFullCourseInr",
    "livingCostPerYearInr",
    "totalEstimatedInr",
    "confidence",
    "sources"
  ];
  const rows = state.filteredRows.map((row) =>
    headers
      .map((key) => {
        if (key === "sources") return toCsvValue((row.sources || []).map((source) => source.url).join("; "));
        return toCsvValue(row[key]);
      })
      .join(",")
  );
  const blob = new Blob([[headers.join(","), ...rows].join("\n")], { type: "text/csv;charset=utf-8" });
  const url = URL.createObjectURL(blob);
  const link = document.createElement("a");
  link.href = url;
  link.download = `ms-course-finder-${new Date().toISOString().slice(0, 10)}.csv`;
  link.click();
  URL.revokeObjectURL(url);
}

async function checkHealth() {
  try {
    const response = await fetch("/api/health");
    const data = await response.json();
    el.agentMode.textContent = data.openAiConfigured ? "Live AI" : "Demo";
  } catch {
    el.agentMode.textContent = "Offline";
  }
}

async function fetchRate(base) {
  el.rateStatus.textContent = `Fetching live ${base} to INR rate...`;
  try {
    const response = await fetch(`/api/exchange?base=${encodeURIComponent(base)}`);
    if (!response.ok) throw new Error(`HTTP ${response.status}`);
    const data = await response.json();
    el.rateStatus.textContent = `1 ${data.base} = ${Number(data.rate).toFixed(2)} INR (${data.provider})`;
  } catch (error) {
    el.rateStatus.textContent = `Rate fetch failed: ${error.message}`;
  }
}

async function runResearch() {
  if (state.countries.length === 0) {
    el.summary.textContent = "Add at least one country before running research.";
    return;
  }
  const specializations = [...state.specializations];
  if (specializations.length === 0) {
    el.summary.textContent = "Select at least one specialization.";
    return;
  }

  el.runResearch.disabled = true;
  el.runResearch.textContent = "Researching...";
  el.summary.textContent = "Agent is searching live sources, checking rankings, course pages, DAAD for Germany, living costs, and INR cost estimates.";
  el.agentTrace.classList.remove("active");
  el.agentTrace.innerHTML = "";

  try {
    const response = await fetch("/api/research", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        countries: state.countries,
        specializations,
        limit: Number(el.limitInput.value || 20)
      })
    });
    if (!response.ok) {
      let message = `HTTP ${response.status}`;
      try {
        const errorBody = await response.json();
        message = errorBody.error || message;
      } catch {
        message = await response.text();
      }
      throw new Error(message);
    }
    const data = await response.json();
    state.rows = Array.isArray(data.results) ? data.results : [];
    el.agentMode.textContent = data.mode === "live" ? "Live AI" : "Demo";
    el.generatedAt.textContent = formatDate(data.generatedAt);
    el.summary.textContent = data.summary || "Research complete.";
    if (Array.isArray(data.agentTrace) && data.agentTrace.length) {
      el.agentTrace.classList.add("active");
      el.agentTrace.innerHTML = data.agentTrace.map((item) => `<div>${escapeHtml(item)}</div>`).join("");
    }
    applyFilters();
  } catch (error) {
    el.summary.textContent = `Research failed: ${error.message}`;
  } finally {
    el.runResearch.disabled = false;
    el.runResearch.textContent = "Run research";
  }
}

el.countryForm.addEventListener("submit", (event) => {
  event.preventDefault();
  const country = el.countryInput.value.trim();
  if (!country) return;
  if (!state.countries.some((item) => item.toLowerCase() === country.toLowerCase())) {
    state.countries.push(country);
    saveCountries();
    renderCountries();
  }
  el.countryInput.value = "";
});

el.resetCountries.addEventListener("click", () => {
  state.countries = [...defaultCountries];
  saveCountries();
  renderCountries();
  applyFilters();
});

document.querySelectorAll(".rate-button").forEach((button) => {
  button.addEventListener("click", () => fetchRate(button.dataset.base));
});

el.runResearch.addEventListener("click", runResearch);
el.searchInput.addEventListener("input", applyFilters);
el.countryFilter.addEventListener("change", applyFilters);
el.languageFilter.addEventListener("change", applyFilters);
el.exportCsv.addEventListener("click", exportCsv);

renderCountries();
renderSpecializations();
checkHealth();
