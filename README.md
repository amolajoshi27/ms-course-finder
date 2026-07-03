# MS Course Finder

Local agentic AI web UI for researching Master's courses in Computer Science related fields across Germany, the Netherlands, Singapore, and user-added countries.

## What It Does

- Runs locally on Windows using PowerShell.
- Uses an LLM research agent with live web search when `OPENAI_API_KEY` is configured.
- Refreshes from sources every time; no local course database is used.
- Includes Germany-specific DAAD sourcing.
- Fetches live exchange rates and converts costs to INR.
- Lets you add countries from the UI.
- Exports research results to CSV.

## Requirements

- Windows PowerShell 5+ or PowerShell 7+.
- Internet access for live research and exchange rates.
- `OPENAI_API_KEY` environment variable for real AI research.

Without `OPENAI_API_KEY`, the app still starts and shows demo data so the UI can be tested.

## Start

From this folder:

```powershell
.\start.ps1
```

Then open:

```text
http://localhost:8787
```

## Configure OpenAI

Set your API key in the same PowerShell session before starting:

```powershell
$env:OPENAI_API_KEY = "your_api_key_here"
.\start.ps1
```

Optional model override:

```powershell
$env:OPENAI_MODEL = "gpt-4.1"
```

The app uses the OpenAI Responses API with the hosted `web_search` tool.

## Live Mode Troubleshooting

Check whether the running server can see your API key:

```powershell
Invoke-RestMethod http://localhost:8787/api/health
```

If `openAiConfigured` is `false`, stop the server with `Ctrl+C` and start it again from the same PowerShell session where you set the key:

```powershell
cd D:\Project\ms-course-finder
$env:OPENAI_API_KEY = "your_api_key_here"
.\start.ps1
```

To save the key for future PowerShell windows:

```powershell
[Environment]::SetEnvironmentVariable("OPENAI_API_KEY", "your_api_key_here", "User")
```

Then open a new PowerShell window and run `.\start.ps1`.

## Files

- `SOLUTION_DESIGN.md` - design and implementation plan.
- `server.ps1` - local HTTP server and agent API.
- `start.ps1` - convenience launcher.
- `app/index.html` - web UI shell.
- `app/styles.css` - dashboard styling.
- `app/app.js` - UI logic and API calls.

## Important Notes

- Results are planning aids, not admission advice.
- Always verify tuition, language, and curriculum on official university pages before applying.
- DAAD is explicitly requested for Germany and included in the research prompt.
- QS ranking evidence is requested through TopUniversities/QS sources where available.
