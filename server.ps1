Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$AppRoot = Join-Path $Root "app"
$Port = if ($env:MS_COURSE_FINDER_PORT) { [int]$env:MS_COURSE_FINDER_PORT } else { 8787 }

function New-HttpResult {
    param([int]$Status = 200, [string]$ContentType = "application/json; charset=utf-8", [string]$Body = "")
    return @{
        status = $Status
        contentType = $ContentType
        body = $Body
    }
}

function New-JsonResult {
    param($Object, [int]$Status = 200)
    return New-HttpResult -Status $Status -ContentType "application/json; charset=utf-8" -Body ($Object | ConvertTo-Json -Depth 50)
}

function Write-HttpResult {
    param($Stream, $Result)
    $reason = switch ($Result.status) {
        200 { "OK" }
        204 { "No Content" }
        403 { "Forbidden" }
        404 { "Not Found" }
        500 { "Internal Server Error" }
        default { "OK" }
    }
    $bodyBytes = [System.Text.Encoding]::UTF8.GetBytes([string]$Result.body)
    $header = "HTTP/1.1 $($Result.status) $reason`r`nContent-Type: $($Result.contentType)`r`nContent-Length: $($bodyBytes.Length)`r`nAccess-Control-Allow-Origin: *`r`nAccess-Control-Allow-Headers: Content-Type`r`nAccess-Control-Allow-Methods: GET,POST,OPTIONS`r`nConnection: close`r`n`r`n"
    $headerBytes = [System.Text.Encoding]::ASCII.GetBytes($header)
    $Stream.Write($headerBytes, 0, $headerBytes.Length)
    if ($bodyBytes.Length -gt 0) {
        $Stream.Write($bodyBytes, 0, $bodyBytes.Length)
    }
}

function Read-HttpRequest {
    param($Stream)
    $buffer = New-Object byte[] 1048576
    $builder = New-Object System.Collections.Generic.List[byte]
    do {
        $count = $Stream.Read($buffer, 0, $buffer.Length)
        for ($i = 0; $i -lt $count; $i++) {
            $builder.Add($buffer[$i])
        }
        $text = [System.Text.Encoding]::UTF8.GetString($builder.ToArray())
        $headerEnd = $text.IndexOf("`r`n`r`n")
        if ($headerEnd -ge 0) {
            $headersText = $text.Substring(0, $headerEnd)
            $contentLength = 0
            foreach ($line in ($headersText -split "`r`n")) {
                if ($line.ToLowerInvariant().StartsWith("content-length:")) {
                    $contentLength = [int]($line.Substring(15).Trim())
                }
            }
            $bodyStart = $headerEnd + 4
            $bodyBytesRead = $builder.Count - $bodyStart
            if ($bodyBytesRead -ge $contentLength) {
                break
            }
        }
    } while ($count -gt 0)

    $raw = [System.Text.Encoding]::UTF8.GetString($builder.ToArray())
    $parts = $raw -split "`r`n`r`n", 2
    $headerLines = $parts[0] -split "`r`n"
    if ($headerLines.Count -eq 0 -or [string]::IsNullOrWhiteSpace($headerLines[0])) {
        return $null
    }
    $requestLine = $headerLines[0] -split " "
    if ($requestLine.Count -lt 2) {
        return $null
    }
    $body = if ($parts.Count -gt 1) { $parts[1] } else { "" }
    return @{
        method = $requestLine[0]
        target = $requestLine[1]
        body = $body
    }
}

function Get-QueryMap {
    param([string]$Target)
    $query = @{}
    $question = $Target.IndexOf("?")
    if ($question -lt 0) {
        return $query
    }
    $rawQuery = $Target.Substring($question + 1)
    foreach ($pair in ($rawQuery -split "&")) {
        if ([string]::IsNullOrWhiteSpace($pair)) {
            continue
        }
        $kv = $pair -split "=", 2
        $key = [System.Uri]::UnescapeDataString($kv[0])
        $value = if ($kv.Count -gt 1) { [System.Uri]::UnescapeDataString($kv[1]) } else { "" }
        $query[$key] = $value
    }
    return $query
}

function Get-PathOnly {
    param([string]$Target)
    $question = $Target.IndexOf("?")
    if ($question -ge 0) {
        return $Target.Substring(0, $question)
    }
    return $Target
}

function Get-OutputText {
    param($Response)
    if ($Response.PSObject.Properties.Name -contains "output_text" -and $Response.output_text) {
        return [string]$Response.output_text
    }

    $parts = New-Object System.Collections.Generic.List[string]
    if ($Response.PSObject.Properties.Name -contains "output") {
        foreach ($item in $Response.output) {
            if ($item.PSObject.Properties.Name -contains "content") {
                foreach ($content in $item.content) {
                    if ($content.PSObject.Properties.Name -contains "text") {
                        $parts.Add([string]$content.text)
                    }
                }
            }
        }
    }
    return ($parts -join "`n")
}

function Get-FirstJsonObjectText {
    param([string]$Text)
    $clean = $Text.Trim()
    if ($clean.StartsWith('```')) {
        $clean = $clean -replace '^```json\s*', ''
        $clean = $clean -replace '^```\s*', ''
        $clean = $clean -replace '\s*```$', ''
        $clean = $clean.Trim()
    }

    if ($clean.StartsWith("{") -and $clean.EndsWith("}")) {
        return $clean
    }

    $start = $clean.IndexOf("{")
    if ($start -lt 0) {
        throw "The research model did not return JSON. Response started with: $($clean.Substring(0, [Math]::Min(180, $clean.Length)))"
    }

    $depth = 0
    $inString = $false
    $escaped = $false
    for ($i = $start; $i -lt $clean.Length; $i++) {
        $ch = $clean[$i]
        if ($escaped) {
            $escaped = $false
            continue
        }
        if ($ch -eq "\") {
            $escaped = $true
            continue
        }
        if ($ch -eq '"') {
            $inString = -not $inString
            continue
        }
        if ($inString) {
            continue
        }
        if ($ch -eq "{") {
            $depth += 1
        }
        elseif ($ch -eq "}") {
            $depth -= 1
            if ($depth -eq 0) {
                return $clean.Substring($start, $i - $start + 1)
            }
        }
    }

    throw "The research model returned incomplete JSON. Response started with: $($clean.Substring(0, [Math]::Min(180, $clean.Length)))"
}

function Repair-JsonLikeText {
    param([string]$JsonText)
    $repaired = $JsonText

    $pattern = ':\s*(-?\d+(?:\.\d+)?)\s*\*\s*(-?\d+(?:\.\d+)?)(\s*[,}])'
    while ($repaired -match $pattern) {
        $repaired = [regex]::Replace(
            $repaired,
            $pattern,
            {
                param($match)
                $value = [double]$match.Groups[1].Value * [double]$match.Groups[2].Value
                $rounded = [math]::Round($value, 2)
                ": $rounded$($match.Groups[3].Value)"
            },
            1
        )
    }

    return $repaired
}

function Get-LiveRate {
    param([string]$Base)
    $cleanBase = $Base.ToUpperInvariant()
    $uri = "https://open.er-api.com/v6/latest/$cleanBase"
    $result = Invoke-RestMethod -Method Get -Uri $uri -TimeoutSec 20
    if (-not $result.rates.INR) {
        throw "INR rate was not returned for $cleanBase"
    }
    return @{
        base = $cleanBase
        target = "INR"
        rate = [double]$result.rates.INR
        provider = "open.er-api.com"
        fetchedAt = (Get-Date).ToUniversalTime().ToString("o")
    }
}

function Get-ObjectValue {
    param($Object, [string]$Name)
    if ($Object -is [hashtable]) {
        return $Object[$Name]
    }
    if ($Object.PSObject.Properties.Name -contains $Name) {
        return $Object.$Name
    }
    return $null
}

function Set-ObjectValue {
    param($Object, [string]$Name, $Value)
    if ($Object -is [hashtable]) {
        $Object[$Name] = $Value
        return
    }
    if ($Object.PSObject.Properties.Name -contains $Name) {
        $Object.$Name = $Value
    }
    else {
        $Object | Add-Member -NotePropertyName $Name -NotePropertyValue $Value
    }
}

function Convert-ToNullableDouble {
    param($Value)
    if ($null -eq $Value) {
        return $null
    }
    if ($Value -is [int] -or $Value -is [long] -or $Value -is [double] -or $Value -is [decimal]) {
        return [double]$Value
    }
    $text = ([string]$Value).Trim()
    if ([string]::IsNullOrWhiteSpace($text) -or $text -eq "null" -or $text -eq "NA" -or $text -eq "N/A") {
        return $null
    }
    $clean = $text -replace '[^\d\.\-]', ''
    if ([string]::IsNullOrWhiteSpace($clean)) {
        return $null
    }
    try {
        return [double]$clean
    }
    catch {
        return $null
    }
}

function Add-InrConversions {
    param($Research)
    $results = Get-ObjectValue -Object $Research -Name "results"
    if (-not $results) {
        return $Research
    }

    $rates = @{}
    foreach ($row in $results) {
        $currency = Get-ObjectValue -Object $row -Name "currency"
        if ([string]::IsNullOrWhiteSpace($currency)) {
            continue
        }
        $code = $currency.ToUpperInvariant()
        if ($code -eq "INR") {
            $rates[$code] = 1
        }
        elseif (-not $rates.ContainsKey($code)) {
            try {
                $rates[$code] = (Get-LiveRate -Base $code).rate
            }
            catch {
                $rates[$code] = $null
            }
        }
    }

    foreach ($row in $results) {
        $currency = Get-ObjectValue -Object $row -Name "currency"
        if ([string]::IsNullOrWhiteSpace($currency)) {
            continue
        }
        $code = $currency.ToUpperInvariant()
        $rate = $rates[$code]
        if (-not $rate) {
            continue
        }

        $tuitionYear = Convert-ToNullableDouble -Value (Get-ObjectValue -Object $row -Name "tuitionPerYearOriginal")
        $tuitionFull = Convert-ToNullableDouble -Value (Get-ObjectValue -Object $row -Name "tuitionFullCourseOriginal")
        $livingYear = Convert-ToNullableDouble -Value (Get-ObjectValue -Object $row -Name "livingCostPerYearOriginal")
        $durationMonths = Convert-ToNullableDouble -Value (Get-ObjectValue -Object $row -Name "durationMonths")
        $years = if ($durationMonths) { [double]$durationMonths / 12 } else { $null }

        if ($tuitionFull -eq $null -and $tuitionYear -ne $null -and $years) {
            $tuitionFull = $tuitionYear * $years
            Set-ObjectValue -Object $row -Name "tuitionFullCourseOriginal" -Value ([math]::Round($tuitionFull, 2))
        }
        elseif ($tuitionYear -eq $null -and $tuitionFull -ne $null -and $years -and $years -gt 0) {
            $tuitionYear = $tuitionFull / $years
            Set-ObjectValue -Object $row -Name "tuitionPerYearOriginal" -Value ([math]::Round($tuitionYear, 2))
        }

        if ($tuitionYear -ne $null) {
            Set-ObjectValue -Object $row -Name "tuitionPerYearInr" -Value ([math]::Round($tuitionYear * [double]$rate))
        }
        if ($tuitionFull -ne $null) {
            Set-ObjectValue -Object $row -Name "tuitionFullCourseInr" -Value ([math]::Round($tuitionFull * [double]$rate))
        }
        if ($livingYear -ne $null) {
            Set-ObjectValue -Object $row -Name "livingCostPerYearInr" -Value ([math]::Round($livingYear * [double]$rate))
        }

        $fullInr = Convert-ToNullableDouble -Value (Get-ObjectValue -Object $row -Name "tuitionFullCourseInr")
        $livingInr = Convert-ToNullableDouble -Value (Get-ObjectValue -Object $row -Name "livingCostPerYearInr")
        if ($fullInr -ne $null -and $livingInr -ne $null) {
            $livingYears = if ($years) { $years } else { 1 }
            Set-ObjectValue -Object $row -Name "totalEstimatedInr" -Value ([math]::Round($fullInr + ($livingInr * $livingYears)))
        }
    }

    $trace = Get-ObjectValue -Object $Research -Name "agentTrace"
    $message = "Exchange Rate Converter Agent normalized available original costs to INR using live rates."
    if ($trace) {
        Set-ObjectValue -Object $Research -Name "agentTrace" -Value @($trace + $message)
    }
    else {
        Set-ObjectValue -Object $Research -Name "agentTrace" -Value @($message)
    }
    return $Research
}

function New-DemoResult {
    param($Body)
    $countries = @("Germany", "Netherlands", "Singapore")
    if ($Body.PSObject.Properties.Name -contains "countries" -and $Body.countries.Count -gt 0) {
        $countries = @($Body.countries)
    }
    $rows = New-Object System.Collections.Generic.List[object]
    $rank = 1
    foreach ($country in $countries) {
        $currency = if ($country -eq "Singapore") { "SGD" } else { "EUR" }
        $city = if ($country -eq "Germany") { "Munich" } elseif ($country -eq "Netherlands") { "Delft" } elseif ($country -eq "Singapore") { "Singapore" } else { "Capital city" }
        $university = if ($country -eq "Germany") { "Technical University of Munich" } elseif ($country -eq "Netherlands") { "Delft University of Technology" } elseif ($country -eq "Singapore") { "National University of Singapore" } else { "Example University" }
        $rows.Add([pscustomobject]@{
            country = $country
            qsRank = $rank
            university = $university
            city = $city
            courseName = "MSc Computer Science / AI related program"
            degreeType = "MSc"
            durationMonths = 24
            teachingLanguage = "English"
            topics = @("Machine Learning", "Algorithms", "Data Systems", "Cybersecurity")
            tuitionPerYearOriginal = 6000
            tuitionFullCourseOriginal = 12000
            livingCostPerYearOriginal = 14400
            currency = $currency
            tuitionPerYearInr = $null
            tuitionFullCourseInr = $null
            livingCostPerYearInr = $null
            totalEstimatedInr = $null
            sources = @(
                @{ label = "University course page"; url = "https://www.example.edu/" },
                @{ label = "QS / TopUniversities"; url = "https://www.topuniversities.com/" }
            )
            confidence = "demo"
            notes = "Demo row shown because OPENAI_API_KEY is not configured. Add your key for live web research."
        })
        $rank += 1
    }

    return @{
        mode = "demo"
        generatedAt = (Get-Date).ToUniversalTime().ToString("o")
        summary = "Demo data only. Configure OPENAI_API_KEY for real AI agent research with live sources."
        results = $rows
        agentTrace = @(
            "Skipped live LLM research because OPENAI_API_KEY is not set.",
            "UI and exchange-rate agent can still be tested."
        )
    }
}

function Invoke-ResearchAgentOnce {
    param($Body)
    if ([string]::IsNullOrWhiteSpace($env:OPENAI_API_KEY)) {
        return New-DemoResult -Body $Body
    }

    $countries = @("Germany", "Netherlands", "Singapore")
    if ($Body.PSObject.Properties.Name -contains "countries" -and $Body.countries.Count -gt 0) {
        $countries = @($Body.countries)
    }
    $specializations = @("Computer Science", "Data Science", "Artificial Intelligence", "Machine Learning", "Cybersecurity", "Information Technology", "Software Engineering")
    if ($Body.PSObject.Properties.Name -contains "specializations" -and $Body.specializations.Count -gt 0) {
        $specializations = @($Body.specializations)
    }
    $limit = if ($Body.PSObject.Properties.Name -contains "limit") { [int]$Body.limit } else { 20 }
    $model = if ($env:OPENAI_MODEL) { $env:OPENAI_MODEL } else { "gpt-4.1" }

    $countryText = $countries -join ", "
    $specializationText = $specializations -join ", "
    $countryScopeText = if ($countries.Count -eq 1) { "Country: $countryText. Return results for this country only." } else { "Countries: $countryText." }
    $prompt = @"
You are an agentic university course research system for an Indian student planning Master's study.

Task:
Find up to $limit universities offering Master's courses related to: $specializationText.
$countryScopeText

Source rules:
- Refresh from live web sources now.
- Use official university course pages wherever possible.
- Tuition is a required research target. For every course, actively search the official programme tuition/fees page and return the international/non-EU tuition when available.
- For Germany, tuitionPerYearOriginal can be 0 only when an official university or DAAD source says there is no tuition fee. Still mention semester contribution/admin fees in notes.
- For the Netherlands, prefer statutory vs institutional/non-EEA tuition from the official university fees page; use the non-EEA/international fee for an Indian student.
- For Singapore, prefer official programme tuition for international students.
- Use QS / TopUniversities evidence for ranking or reputation.
- For Germany, also use DAAD (www.daad.de) and include DAAD URLs when available.
- Use reliable sources for city cost of living.
- Do not invent costs, language, duration, topics, or rankings. If a field is unavailable, set it to null and explain in notes.
- Every numeric field must be a JSON number or null only. Do not use formulas such as 12000 * 93. Put formulas or assumptions in notes as text.
- Keep INR fields null if you are not certain; the local Exchange Rate Converter Agent will calculate INR after your response.
- If tuitionPerYearOriginal is known and durationMonths is known, calculate tuitionFullCourseOriginal as annual tuition multiplied by duration in years.

Return only valid JSON with this shape:
{
  "mode": "live",
  "generatedAt": "ISO-8601 timestamp",
  "summary": "short summary",
  "results": [
    {
      "country": "string",
      "qsRank": "number or null",
      "university": "string",
      "city": "string",
      "courseName": "string",
      "degreeType": "string",
      "durationMonths": "number or null",
      "teachingLanguage": "string or null",
      "topics": ["string"],
      "tuitionPerYearOriginal": "number or null",
      "tuitionFullCourseOriginal": "number or null",
      "livingCostPerYearOriginal": "number or null",
      "currency": "EUR, SGD, or other ISO currency",
      "tuitionPerYearInr": "number or null",
      "tuitionFullCourseInr": "number or null",
      "livingCostPerYearInr": "number or null",
      "totalEstimatedInr": "number or null",
      "sources": [{"label": "string", "url": "string"}],
      "confidence": "high, medium, or low",
      "notes": "string"
    }
  ],
  "agentTrace": ["short step descriptions"]
}

Prioritize quality and citation reliability over filling every slot. Keep results concise but useful.
Your first character must be { and your final character must be }. Do not include Markdown fences, explanations, or any text outside the JSON object.
"@

    $payload = @{
        model = $model
        tools = @(
            @{
                type = "web_search"
                search_context_size = "medium"
                filters = @{
                    blocked_domains = @("reddit.com", "quora.com", "wikipedia.org")
                }
            }
        )
        tool_choice = "required"
        include = @("web_search_call.action.sources")
        input = $prompt
    } | ConvertTo-Json -Depth 30

    $headers = @{
        Authorization = "Bearer $env:OPENAI_API_KEY"
    }

    try {
        $response = Invoke-RestMethod -Method Post -Uri "https://api.openai.com/v1/responses" -Headers $headers -ContentType "application/json" -Body $payload -TimeoutSec 180
    }
    catch {
        $detail = $_.Exception.Message
        if ($_.ErrorDetails -and $_.ErrorDetails.Message) {
            $detail = $_.ErrorDetails.Message
        }
        throw "OpenAI research request failed. $detail"
    }
    $text = Get-OutputText -Response $response
    $jsonText = Get-FirstJsonObjectText -Text $text
    $jsonText = Repair-JsonLikeText -JsonText $jsonText
    try {
        return $jsonText | ConvertFrom-Json
    }
    catch {
        $preview = $jsonText.Substring(0, [Math]::Min(300, $jsonText.Length))
        throw "The research model returned JSON-like text that could not be parsed. $($_.Exception.Message) Preview: $preview"
    }
}

function Invoke-ResearchAgent {
    param($Body)
    if ([string]::IsNullOrWhiteSpace($env:OPENAI_API_KEY)) {
        return New-DemoResult -Body $Body
    }

    $countries = @("Germany", "Netherlands", "Singapore")
    if ($Body.PSObject.Properties.Name -contains "countries" -and $Body.countries.Count -gt 0) {
        $countries = @($Body.countries)
    }

    if ($countries.Count -le 1) {
        return Invoke-ResearchAgentOnce -Body $Body
    }

    $combinedResults = New-Object System.Collections.Generic.List[object]
    $combinedTrace = New-Object System.Collections.Generic.List[string]
    $completedCountries = New-Object System.Collections.Generic.List[string]
    $failedCountries = New-Object System.Collections.Generic.List[string]

    foreach ($country in $countries) {
        $countryBody = [pscustomobject]@{
            countries = @($country)
            specializations = if ($Body.PSObject.Properties.Name -contains "specializations") { @($Body.specializations) } else { @() }
            limit = if ($Body.PSObject.Properties.Name -contains "limit") { [int]$Body.limit } else { 20 }
        }

        try {
            $countryResult = Invoke-ResearchAgentOnce -Body $countryBody
            $rows = Get-ObjectValue -Object $countryResult -Name "results"
            if ($rows) {
                foreach ($row in $rows) {
                    Set-ObjectValue -Object $row -Name "country" -Value $country
                    $combinedResults.Add($row)
                }
            }
            $trace = Get-ObjectValue -Object $countryResult -Name "agentTrace"
            if ($trace) {
                foreach ($item in $trace) {
                    $combinedTrace.Add("${country}: $item")
                }
            }
            $completedCountries.Add($country)
        }
        catch {
            $failedCountries.Add("$country ($($_.Exception.Message))")
            $combinedTrace.Add("${country}: research failed - $($_.Exception.Message)")
        }
    }

    $summary = "Completed country-by-country live research for: $($completedCountries -join ', ')."
    if ($failedCountries.Count -gt 0) {
        $summary += " Failed: $($failedCountries -join '; ')."
    }

    return @{
        mode = "live"
        generatedAt = (Get-Date).ToUniversalTime().ToString("o")
        summary = $summary
        results = $combinedResults
        agentTrace = @("Ran separate research passes per country so one country cannot crowd out the others.") + @($combinedTrace)
    }
}

function Get-StaticResult {
    param([string]$RelativePath)
    $path = if ($RelativePath -eq "/" -or [string]::IsNullOrWhiteSpace($RelativePath)) { "index.html" } else { $RelativePath -replace '^/+', '' }
    $safePath = $path.Replace("/", [System.IO.Path]::DirectorySeparatorChar)
    $fullPath = Join-Path $AppRoot $safePath
    $resolvedApp = [System.IO.Path]::GetFullPath($AppRoot)
    $resolvedFile = [System.IO.Path]::GetFullPath($fullPath)
    if (-not $resolvedFile.StartsWith($resolvedApp)) {
        return New-HttpResult -Status 403 -ContentType "text/plain; charset=utf-8" -Body "Forbidden"
    }
    if (-not (Test-Path $resolvedFile -PathType Leaf)) {
        return New-HttpResult -Status 404 -ContentType "text/plain; charset=utf-8" -Body "Not found"
    }
    $ext = [System.IO.Path]::GetExtension($resolvedFile).ToLowerInvariant()
    $contentType = switch ($ext) {
        ".html" { "text/html; charset=utf-8" }
        ".css" { "text/css; charset=utf-8" }
        ".js" { "application/javascript; charset=utf-8" }
        default { "application/octet-stream" }
    }
    return New-HttpResult -Status 200 -ContentType $contentType -Body ([System.IO.File]::ReadAllText($resolvedFile))
}

function Invoke-Route {
    param($Request)
    $path = Get-PathOnly -Target $Request.target
    $query = Get-QueryMap -Target $Request.target

    if ($Request.method -eq "OPTIONS") {
        return New-HttpResult -Status 204 -ContentType "text/plain" -Body ""
    }

    if ($path -eq "/api/health") {
        return New-JsonResult -Object @{
            ok = $true
            openAiConfigured = -not [string]::IsNullOrWhiteSpace($env:OPENAI_API_KEY)
            port = $Port
            time = (Get-Date).ToUniversalTime().ToString("o")
        }
    }

    if ($path -eq "/api/exchange") {
        $base = if ($query.ContainsKey("base")) { $query["base"] } else { "EUR" }
        return New-JsonResult -Object (Get-LiveRate -Base $base)
    }

    if ($path -eq "/api/research" -and $Request.method -eq "POST") {
        $body = if ([string]::IsNullOrWhiteSpace($Request.body)) { @{} } else { $Request.body | ConvertFrom-Json }
        return New-JsonResult -Object (Add-InrConversions -Research (Invoke-ResearchAgent -Body $body))
    }

    return Get-StaticResult -RelativePath $path
}

$listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $Port)
$listener.Start()
Write-Host "MS Course Finder is running at http://localhost:$Port/"
Write-Host "Press Ctrl+C to stop."

try {
    while ($true) {
        $client = $listener.AcceptTcpClient()
        try {
            $stream = $client.GetStream()
            $request = Read-HttpRequest -Stream $stream
            if ($null -eq $request) {
                $result = New-HttpResult -Status 204 -ContentType "text/plain" -Body ""
                Write-HttpResult -Stream $stream -Result $result
                continue
            }
            try {
                $result = Invoke-Route -Request $request
            }
            catch {
                $result = New-JsonResult -Status 500 -Object @{
                    error = $_.Exception.Message
                    time = (Get-Date).ToUniversalTime().ToString("o")
                }
            }
            Write-HttpResult -Stream $stream -Result $result
        }
        finally {
            $client.Close()
        }
    }
}
finally {
    $listener.Stop()
}
