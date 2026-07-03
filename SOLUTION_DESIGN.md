# MS Course Finder - Solution Design and Implementation Plan

## Goal

Build a local web application that researches Master's courses in computer science related fields for Germany, the Netherlands, and Singapore. The application refreshes from live web sources every run, uses an LLM-powered research agent, converts costs to INR using live exchange rates, and lets the user add more countries.

## User Outcomes

- Find the top 20 universities per country that offer Master's courses in Computer Science, Data Science, AI/ML, Cybersecurity, IT, Software Engineering, and related fields.
- Compare course language, topics taught, duration, tuition, full course cost, estimated city living cost, and total cost in INR.
- See source citations for each result, including university websites, QS rankings, and DAAD for Germany.
- Add new countries without changing code.
- Refresh research from sources every time instead of relying on a local course database.

## Local Architecture

### Browser UI

- Runs in the browser at `http://localhost:8787`.
- Provides a dashboard, filters, country management, research controls, results table, source links, and CSV export.
- Stores only UI preferences and added countries in browser local storage.

### Local PowerShell Server

- `server.ps1` runs a lightweight local HTTP server using .NET `HttpListener`.
- Serves static UI files from `app/`.
- Exposes local API endpoints:
  - `GET /api/health`
  - `GET /api/exchange?base=EUR`
  - `POST /api/research`

### Research Agent

- Uses the OpenAI Responses API when `OPENAI_API_KEY` is set.
- Calls the hosted web search tool on every research run.
- Prompts the model to gather live data from:
  - University official websites.
  - QS rankings / TopUniversities.
  - DAAD for German programs.
  - Reliable cost-of-living and university fee pages.
- Requests strict JSON so the UI can render structured results.

### Exchange Rate Converter Agent

- Fetches live rates from `https://open.er-api.com/v6/latest/{currency}`.
- Converts annual tuition, full course tuition, annual living cost, and estimated total cost into INR.
- If the agent response contains original currency values, the UI can recompute INR using the latest exchange rate.

### Data Persistence

- No database is used for courses because the requirement is to refresh from sources every time.
- Countries added by the user are saved in browser local storage only.
- Results can be exported to CSV for offline analysis.

## Agent Responsibilities

### University Ranking Agent

- Identify top universities per country offering Master's programs in relevant CS fields.
- Prefer QS subject ranking when available, then overall QS ranking, then official university evidence.

### Course Research Agent

- Extract course name, degree type, city, teaching language, duration, topics, tuition, and official course URL.
- Verify course relevance to CS, AI/ML, data science, cybersecurity, software engineering, IT, or information systems.

### DAAD Agent

- For Germany, search DAAD in addition to university and QS sources.
- Capture DAAD URLs when available.

### Cost Agent

- Estimate living cost per city and cite the source.
- Separate tuition from living costs.

### Exchange Rate Agent

- Fetch live exchange rate to INR.
- Normalize EUR, SGD, and other currencies to INR.

## Implementation Plan

1. Create a local project under `D:\Project\ms-course-finder`.
2. Build a dependency-free PowerShell local web server.
3. Build a responsive browser UI with country management and research controls.
4. Implement live exchange-rate endpoint.
5. Implement LLM-powered research endpoint using the OpenAI Responses API with hosted web search.
6. Add fallback sample data for UI testing when no API key is configured.
7. Add CSV export and source-link rendering.
8. Document setup, environment variables, and known limitations.
9. Verify the app starts locally.

## Reliability Notes

- Live data quality depends on source availability and LLM/web-search access.
- QS pages and university pages may change structure; the hosted web-search agent reduces the need for brittle scraping.
- Tuition and living costs should be treated as planning estimates until verified on the cited official course pages.
- For final application decisions, users should recheck official university pages and DAAD pages.

## Future Enhancements

- Add shortlist management.
- Add side-by-side course comparison.
- Add PDF/Excel export.
- Add configurable source allow/block lists.
- Add a review workflow where the user can mark fields as verified.
- Add support for other LLM providers.
- Add optional local result snapshots without changing the default live-refresh behavior.
