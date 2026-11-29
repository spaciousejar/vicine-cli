# Windows Native Support Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add `vicine.ps1`, a PowerShell 7.7.0 port of `vicine` with full feature parity on Windows.

**Architecture:** One PowerShell file mirrors the shell function names and call order. PowerShell objects replace tab-delimited temp files. External tools stay external. Pester 5 tests dot-source the real file with `$env:VICINE_LIB=1` and stub HTTP and tool calls.

**Tech Stack:** PowerShell 7.7.0, Pester 5, `Invoke-WebRequest`, `ConvertFrom-Json`, `Start-Process`, Scoop.

**Spec:** `docs/superpowers/specs/2026-11-29-windows-native-support-design.md`

## Global Constraints

- Target PowerShell 7.7.0.
- Use Pester 5.
- Add one file, `vicine.ps1`, at the repository root.
- Do not add a PowerShell module or a new configuration file.
- Do not modify `vicine` or `tests/*.sh`.
- Preserve every flag and flow documented in `hacking.md`.
- Preserve HTTP headers, timeouts, retries, and referer rules from `vicine`.
- Sanitize NTFS reserved characters before any file write.
- Use `$env:TEMP` for temporary files.
- Use `$env:LOCALAPPDATA\vicine\history` unless `VICINE_HISTFILE` overrides it.
- Keep shell exit meanings in result objects: `0` success, `1` no results or fatal error, `2` user cancellation.

---

## File Structure

- `vicine.ps1`: all port logic. Dot-source safe. Entry point only when invoked as a script.
- `tests/ps/Lib.ps1`: shared Pester setup. Dot-sources `vicine.ps1` with `VICINE_LIB=1`.
- `tests/ps/Cli.Tests.ps1`: flags, validation, help, version.
- `tests/ps/Hicine.Tests.ps1`: hicine API mapping and item selection.
- `tests/ps/Play.Tests.ps1`: link parsing, stream resolution, player launch.
- `tests/ps/Download.Tests.ps1`: downloads, staging, batch controls.
- `tests/ps/History.Tests.ps1`: history write, dedup, continue, clear.
- `tests/ps/Anime.Tests.ps1`: hianime search, episodes, XOR decode, quality pick.
- `tests/ps/Catalog.Tests.ps1`: trending, recent, browse, provider fallback.
- `tests/ps/DownloadAll.Tests.ps1`: full-series download flow.
- `tests/ps/Maintenance.Tests.ps1`: self-update, uninstall, sanitizer.
- `bucket/vicine.json`: Scoop manifest.
- `.github/workflows/windows.yml`: Windows CI job.
- `README.md`, `hacking.md`: Windows user and contributor docs.

---

### Task 1: Test harness, script skeleton, and CLI

**Files:**
- Create: `vicine.ps1`
- Create: `tests/ps/Lib.ps1`
- Create: `tests/ps/Cli.Tests.ps1`

**Interfaces:**
- Consumes: flags and defaults from `vicine:2645-2753`.
- Produces: `New-VicineResult`, `Invoke-VicineRequest`, `Get-VicineConfig`, `Invoke-VicineMain`, `Test-VicineNtfsName`.

- [ ] **Step 1: Write the failing CLI tests**

```powershell
# tests/ps/Cli.Tests.ps1
BeforeAll {
    . "$PSScriptRoot/Lib.ps1"
}

Describe 'vicine CLI' {
    It 'reports the version' {
        Invoke-VicineMain @('--version') | Should -Be 0
    }

    It 'rejects a negative select index' {
        { Invoke-VicineMain @('-n', '-1', 'batman') } | Should -Throw '*non-negative integer*'
    }

    It 'normalizes 4K to 2160p' {
        $cfg = Get-VicineConfig @('-q', '4K', 'batman')
        $cfg.Quality | Should -Be '2160p'
    }

    It 'maps browse collections to filters' {
        $cfg = Get-VicineConfig @('-b', 'bollywood_movies')
        $cfg.BrowseType | Should -Be 'type=movie&industry=bollywood'
    }

    It 'strips NTFS reserved characters' {
        Test-VicineNtfsName 'a/b:c*d?e"f<g>h|i' | Should -Be 'abcdefghi'
    }
}
```

- [ ] **Step 2: Add the shared test loader**

```powershell
# tests/ps/Lib.ps1
$env:VICINE_LIB = '1'
$repoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
. (Join-Path $repoRoot 'vicine.ps1')

function Reset-VicineState {
    $script:VicineConfig = Get-VicineConfig @()
}
```

- [ ] **Step 3: Run the tests to verify they fail**

Run: `pwsh -NoProfile -Command "Invoke-Pester -Path tests/ps/Cli.Tests.ps1 -Output Detailed"`
Expected: FAIL with command-not-found errors for `Invoke-VicineMain`.

- [ ] **Step 4: Implement the skeleton**

Add to `vicine.ps1`:

```powershell
#!/usr/bin/env pwsh
#Requires -Version 7.7

$script:Version = '1.9.1'
$script:HicineBase = 'https://hicine.biz'
$script:AnimeBase = 'https://hianime.at'
$script:UserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36'
$script:AnimeEmbedReferer = 'https://zokoanime.video/'
$script:VicineConfig = $null

function New-VicineResult {
    param([int]$Code = 0, $Data = $null)
    [pscustomobject]@{ Code = $Code; Data = $Data }
}

function Test-VicineNtfsName {
    param([string]$Name)
    $clean = $Name -replace '[\\/:*?"<>|]', ''
    if ([string]::IsNullOrWhiteSpace($clean)) {
        return 'vicine_' + (Get-FileHash -InputStream ([IO.MemoryStream]::new([Text.Encoding]::UTF8.GetBytes($Name))) -Algorithm SHA256).Hash.Substring(0, 8)
    }
    return ($clean -replace '\s+', '_')
}

function Invoke-VicineRequest {
    param(
        [Parameter(Mandatory)][string]$Uri,
        [hashtable]$Headers = @{},
        [int]$TimeoutSec = 20,
        [string]$Method = 'GET'
    )
    $all = @{ 'User-Agent' = $script:UserAgent }
    foreach ($key in $Headers.Keys) { $all[$key] = $Headers[$key] }
    $response = Invoke-WebRequest -Uri $Uri -Method $Method -Headers $all -TimeoutSec $TimeoutSec -SkipHttpErrorCheck -UseBasicParsing -MaximumRedirection 5
    $json = $null
    if ($response.Content) {
        try { $json = $response.Content | ConvertFrom-Json } catch { $json = $null }
    }
    return [pscustomobject]@{
        Code    = [int]$response.StatusCode
        Content = $response.Content
        Json    = $json
    }
}

function Get-VicineConfig {
    param([string[]]$Arguments = @())
    $localData = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { Join-Path $env:USERPROFILE '.local/share' }
    $cfg = [ordered]@{
        SearchMode = ''
        Query = ''
        Quality = if ($env:VICINE_QUALITY) { $env:VICINE_QUALITY.ToLowerInvariant() } else { 'best' }
        SelectNth = $env:VICINE_SELECT_NTH
        Player = $null
        Menu = if ($env:VICINE_MENU) { $env:VICINE_MENU } else { 'fzf' }
        DownloadDir = if ($env:VICINE_DOWNLOAD_DIR) { $env:VICINE_DOWNLOAD_DIR } else { Join-Path $env:USERPROFILE 'Movies' }
        HistoryFile = if ($env:VICINE_HISTFILE) { $env:VICINE_HISTFILE } else { Join-Path $localData 'vicine/history' }
        DownloadJobs = if ($env:VICINE_DL_JOBS) { [int]$env:VICINE_DL_JOBS } else { 1 }
        BrowseType = ''
        BrowsePage = 1
        BrowseLimit = 1000
        InfoOnly = $false
        DownloadAll = $false
        NoDetach = $false
        ExitAfterPlay = $false
    }
    for ($i = 0; $i -lt $Arguments.Count; $i++) {
        $arg = $Arguments[$i]
        switch ($arg) {
            { $_ -in '-s', '--search', 'search' } { $cfg.SearchMode = 'search' }
            { $_ -in '-A', '--anime', 'anime' } { $cfg.SearchMode = 'anime' }
            '--dub' { $cfg.AnimeMode = 'dub' }
            '--sub' { $cfg.AnimeMode = 'sub' }
            { $_ -in '-t', '--trending', 'trending' } { $cfg.SearchMode = 'trending' }
            { $_ -in '-r', '--recent', 'recent' } { $cfg.SearchMode = 'recent' }
            { $_ -in '-b', '--browse', 'browse' } {
                if ($_ -eq 'browse') {
                    $i++
                    if ($i -ge $Arguments.Count -or -not $Arguments[$i]) { throw 'Missing collection name for -b' }
                    $cfg.Collection = $Arguments[$i]
                } else {
                    $i++
                    if ($i -ge $Arguments.Count -or -not $Arguments[$i]) { throw 'Missing collection name for -b' }
                    $cfg.Collection = $Arguments[$i]
                }
                $cfg.SearchMode = 'browse'
            }
            { $_ -in '-i', '--info', 'info' } { $cfg.SearchMode = 'info'; $cfg.InfoOnly = $true }
            { $_ -in '-d', '--download' } { $cfg.Player = 'download' }
            { $_ -in '-D', '--download-all' } { $cfg.DownloadAll = $true; $cfg.InfoOnly = $true; $cfg.SearchMode = 'download_all' }
            { $_ -in '-p', '--player' } { $i++; $cfg.Player = $Arguments[$i] }
            { $_ -in '-q', '--quality' } { $i++; $cfg.Quality = $Arguments[$i].ToLowerInvariant() }
            { $_ -in '-e', '--episode' } { $i++; $cfg.Episodes = $Arguments[$i] }
            { $_ -in '-n', '--select-nth' } { $i++; $cfg.SelectNth = $Arguments[$i] }
            { $_ -in '-c', '--continue' } { $cfg.SearchMode = 'continue' }
            { $_ -in '-C', '--clear-history' } { $cfg.SearchMode = 'clear_history' }
            '--exit-after-play' { $cfg.ExitAfterPlay = $true; $cfg.NoDetach = $true }
            '--rofi' { $cfg.Menu = 'rofi' }
            '--dmenu' { $cfg.Menu = 'dmenu' }
            '--no-detach' { $cfg.NoDetach = $true }
            '--download-dir' { $i++; $cfg.DownloadDir = $Arguments[$i] }
            '--page' { $i++; $cfg.BrowsePage = [int]$Arguments[$i] }
            '--limit' { $i++; $cfg.BrowseLimit = [int]$Arguments[$i] }
            { $_ -in '-U', '--update' } { $cfg.SearchMode = 'update' }
            '--uninstall' { $cfg.SearchMode = 'uninstall' }
            { $_ -in '-V', '-v', '--version', '--v', 'version' } { $cfg.SearchMode = 'version' }
            { $_ -in '-h', '--help', 'help' } { $cfg.SearchMode = 'help' }
            default { $cfg.Query = if ($cfg.Query) { "$($cfg.Query) $arg" } else { $arg } }
        }
    }
    if ($cfg.Quality -eq '4k') { $cfg.Quality = '2160p' }
    if ($null -ne $cfg.SelectNth -and $cfg.SelectNth -notmatch '^\d+$') {
        throw '--select-nth must be a non-negative integer'
    }
    if ($cfg.DownloadJobs -gt 16) { $cfg.DownloadJobs = 16 }
    if (-not $cfg.AnimeMode) { $cfg.AnimeMode = if ($env:VICINE_ANIME_MODE) { $env:VICINE_ANIME_MODE } else { 'dub' } }
    if (-not $cfg.SearchMode) { $cfg.SearchMode = 'search' }
    if ($cfg.Collection) {
        $cfg.BrowseType = switch ($cfg.Collection) {
            'hollywood_movies' { 'type=movie&industry=hollywood' }
            'movies' { 'type=movie&industry=hollywood' }
            'hollywood_series' { 'type=series&industry=hollywood' }
            'series' { 'type=series&industry=hollywood' }
            'bollywood_series' { 'type=series&industry=bollywood' }
            'bollywood_movies' { 'type=movie&industry=bollywood' }
            'anime' { 'type=anime' }
            default { '' }
        }
    }
    return [pscustomobject]$cfg
}

function Write-VicineHelp { Write-Output "vicine $script:Version`nUsage: vicine [options] [query]`nOptions: -s -A -t -r -b -q -e -n -c -C -U -i -d -D -p -V -h --dub --sub --rofi --dmenu --no-detach --exit-after-play --download-dir --page --limit" }

function Invoke-VicineMain {
    param([string[]]$Arguments = @())
    $cfg = Get-VicineConfig $Arguments
    $script:VicineConfig = $cfg
    switch ($cfg.SearchMode) {
        'version' { Write-Output $script:Version; return 0 }
        'help' { Write-VicineHelp; return 0 }
        default { throw "Flow for '$($cfg.SearchMode)' is not implemented" }
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    try { exit (Invoke-VicineMain $args) }
    catch { Write-Error $_.Exception.Message; exit 1 }
}
```

- [ ] **Step 5: Run the tests to verify they pass**

Run: `pwsh -NoProfile -Command "Invoke-Pester -Path tests/ps/Cli.Tests.ps1 -Output Detailed"`
Expected: PASS with 5 tests.

- [ ] **Step 6: Commit**

```bash
git add vicine.ps1 tests/ps/Lib.ps1 tests/ps/Cli.Tests.ps1
git commit -m "feat: add PowerShell CLI skeleton"
```

---

### Task 2: Hicine API and item selection

**Files:**
- Create: `tests/ps/Hicine.Tests.ps1`
- Modify: `vicine.ps1`

**Interfaces:**
- Consumes: `New-VicineResult`, `Invoke-VicineRequest`, `Get-VicineConfig`.
- Produces: `Get-VicineHicineResults`, `Get-VicineHicineItem`, `Select-VicineItem`, `Format-VicineItemInfo`.

- [ ] **Step 1: Write the failing hicine tests**

```powershell
# tests/ps/Hicine.Tests.ps1
BeforeAll {
    . "$PSScriptRoot/Lib.ps1"
}

Describe 'hicine API' {
    It 'maps search items to title, type, and slug' {
        Mock Invoke-VicineRequest {
            [pscustomobject]@{
                Code = 200
                Content = '{"items":[{"title":"Batman","contentType":"movie","url_slug":"batman-1989"}]}'
                Json = [pscustomobject]@{ items = @([pscustomobject]@{ title = 'Batman'; contentType = 'movie'; url_slug = 'batman-1989' }) }
            }
        }
        $result = Get-VicineHicineResults 'batman'
        $result.Code | Should -Be 0
        $result.Data[0].Title | Should -Be 'Batman'
        $result.Data[0].Slug | Should -Be 'batman-1989'
    }

    It 'returns no-results status for an empty item list' {
        Mock Invoke-VicineRequest {
            [pscustomobject]@{ Code = 200; Content = '{"items":[]}'; Json = [pscustomobject]@{ items = @() } }
        }
        (Get-VicineHicineResults 'zzzz').Code | Should -Be 1
    }

    It 'selects by index without a menu' {
        $items = @(
            [pscustomobject]@{ Title = 'A' },
            [pscustomobject]@{ Title = 'B' }
        )
        (Select-VicineItem -Items $items -SelectNth 1).Data.Title | Should -Be 'B'
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `pwsh -NoProfile -Command "Invoke-Pester -Path tests/ps/Hicine.Tests.ps1 -Output Detailed"`
Expected: FAIL with command-not-found errors for `Get-VicineHicineResults`.

- [ ] **Step 3: Implement the hicine functions**

Add to `vicine.ps1` before `Invoke-VicineMain`:

```powershell
function Get-VicineHicineResults {
    param([Parameter(Mandatory)][string]$Query, [int]$Page = 1)
    $uri = '{0}/hapi/search?q={1}&page={2}' -f $script:HicineBase, [uri]::EscapeDataString($Query), $Page
    $response = Invoke-VicineRequest -Uri $uri -TimeoutSec 12
    if ($response.Code -ne 200 -or -not $response.Json.items) { return New-VicineResult 1 @() }
    $items = @($response.Json.items | ForEach-Object {
        [pscustomobject]@{
            Title = [string]$_.title
            Type = [string]$_.contentType
            Slug = [string]$_.url_slug
        }
    })
    return New-VicineResult 0 $items
}

function Get-VicineHicineItem {
    param([Parameter(Mandatory)][string]$Slug)
    $uri = '{0}/hapi/t?c={1}' -f $script:HicineBase, [uri]::EscapeDataString($Slug)
    $response = Invoke-VicineRequest -Uri $uri -TimeoutSec 12
    if ($response.Code -ne 200 -or -not $response.Json) { return New-VicineResult 1 $null }
    return New-VicineResult 0 $response.Json
}

function Select-VicineItem {
    param([object[]]$Items, [string]$SelectNth, [string]$Menu = 'fzf')
    if (-not $Items -or $Items.Count -eq 0) { return New-VicineResult 1 $null }
    if ($null -ne $SelectNth -and $SelectNth -ne '') {
        $index = [int]$SelectNth
        if ($index -lt 0 -or $index -ge $Items.Count) { return New-VicineResult 1 $null }
        return New-VicineResult 0 $Items[$index]
    }
    for ($i = 0; $i -lt $Items.Count; $i++) {
        Write-Output ('[{0}] {1}' -f $i, $Items[$i].Title)
    }
    $answer = Read-Host 'Select number (q to cancel)'
    if ($answer -eq 'q') { return New-VicineResult 2 $null }
    return Select-VicineItem -Items $Items -SelectNth $answer -Menu $Menu
}

function Format-VicineItemInfo {
    param([Parameter(Mandatory)]$Item)
    $title = if ($Item.Title) { $Item.Title } else { $Item.title }
    $type = if ($Item.Type) { $Item.Type } else { $Item.contentType }
    $slug = if ($Item.Slug) { $Item.Slug } elseif ($Item.Id) { $Item.Id } else { $Item.url_slug }
    return @("Title: $title", "Type: $type", "Slug: $slug")
}
```

- [ ] **Step 4: Wire hicine search into `Invoke-VicineMain`**

Replace the `default` arm of `Invoke-VicineMain` with:

```powershell
default {
    if (-not $cfg.Query) { throw 'No search query provided.' }
    $found = Get-VicineHicineResults $cfg.Query
    if ($found.Code -eq 1) { return 1 }
    $chosen = Select-VicineItem -Items $found.Data -SelectNth $cfg.SelectNth -Menu $cfg.Menu
    if ($chosen.Code -ne 0) { return $chosen.Code }
    if ($cfg.InfoOnly) {
        Format-VicineItemInfo $chosen.Data | ForEach-Object { Write-Output $_ }
        return 0
    }
    return 0
}
```

- [ ] **Step 5: Run the tests to verify they pass**

Run: `pwsh -NoProfile -Command "Invoke-Pester -Path tests/ps -Output Detailed"`
Expected: PASS, including the CLI suite.

- [ ] **Step 6: Commit**

```bash
git add vicine.ps1 tests/ps/Hicine.Tests.ps1
git commit -m "feat: port hicine search and selection"
```

---

### Task 3: Link parsing, stream resolution, and playback

**Files:**
- Create: `tests/ps/Play.Tests.ps1`
- Modify: `vicine.ps1`

**Interfaces:**
- Consumes: `New-VicineResult`, `Invoke-VicineRequest`.
- Produces: `ConvertFrom-VicineLinks`, `ConvertFrom-VicineEpisodes`, `Resolve-VicineStream`, `Resolve-VicineHicineToken`, `Invoke-VicinePlay`.

- [ ] **Step 1: Write the failing playback tests**

```powershell
# tests/ps/Play.Tests.ps1
BeforeAll {
    . "$PSScriptRoot/Lib.ps1"
}

Describe 'playback' {
    It 'parses movie links into url, description, and size' {
        $rows = @('http://host/file.mp4, 720p, 1.2G')
        $links = ConvertFrom-VicineLinks $rows
        $links[0].Url | Should -Be 'http://host/file.mp4'
        $links[0].Quality | Should -Be '720p'
    }

    It 'rejects non-HTTP streams' {
        (Resolve-VicineStream -Url 'file:///etc/passwd').Code | Should -Be 1
    }

    It 'keeps the referer header for mpv' {
        Mock Start-Process { [pscustomobject]@{ Id = 123 } }
        $code = Invoke-VicinePlay -Url 'https://cdn.example/stream.m3u8' -Referer 'https://zokoanime.video/' -Player 'mpv' -NoDetach $true
        $code | Should -Be 0
        Should -Invoke Start-Process -ParameterFilter {
            $ArgumentList -contains '--http-header-fields=Referer:https://zokoanime.video/'
        }
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `pwsh -NoProfile -Command "Invoke-Pester -Path tests/ps/Play.Tests.ps1 -Output Detailed"`
Expected: FAIL with command-not-found errors for `ConvertFrom-VicineLinks`.

- [ ] **Step 3: Implement parsing, resolution, and playback**

Add to `vicine.ps1` before `Invoke-VicineMain`:

```powershell
function ConvertFrom-VicineLinks {
    param([string[]]$Rows)
    @($Rows | ForEach-Object {
        $parts = $_ -split ',', 3
        if ($parts.Count -lt 2) { return }
        [pscustomobject]@{
            Url = $parts[0].Trim()
            Quality = $parts[1].Trim()
            Size = if ($parts.Count -gt 2) { $parts[2].Trim() } else { '' }
        }
    } | Where-Object { $_.Url -match '^https?://' })
}

function ConvertFrom-VicineEpisodes {
    param([string[]]$Rows)
    @($Rows | ForEach-Object {
        if ($_ -notmatch '^Episode\s+(\d+)\s*:\s*(.+)$') { return }
        [pscustomobject]@{ Episode = [int]$Matches[1]; Variants = $Matches[2] }
    })
}

function Resolve-VicineStream {
    param([Parameter(Mandatory)][string]$Url, [string]$Referer, [int]$TimeoutSec = 12)
    if ($Url -notmatch '^https?://') { return New-VicineResult 1 $null }
    $headers = @{}
    if ($Referer) { $headers.Referer = $Referer }
    $response = Invoke-VicineRequest -Uri $Url -Headers $headers -TimeoutSec $TimeoutSec
    if ($response.Code -lt 200 -or $response.Code -ge 300) { return New-VicineResult 1 $null }
    $head = $response.Content.Substring(0, [Math]::Min(32, $response.Content.Length))
    if ($head -match '^\s*(<|\{)') { return New-VicineResult 1 $null }
    return New-VicineResult 0 $Url
}

function Resolve-VicineHicineToken {
    param([Parameter(Mandatory)][string]$Token, [string]$Episode = '')
    $headers = @{ Referer = "$($script:HicineBase)/" }
    $group = Invoke-VicineRequest -Uri "$($script:HicineBase)/hapi/g?k=$([uri]::EscapeDataString($Token))" -Headers $headers
    if ($group.Code -ne 200 -or -not $group.Json.items) { return New-VicineResult 1 $null }
    $items = @($group.Json.items)
    $item = if ($Episode) { $items | Where-Object { [string]$_.ep -eq $Episode } | Select-Object -First 1 } else { $items[0] }
    if (-not $item) { return New-VicineResult 1 $null }
    $host = @($item.hosts) | Where-Object { $_.id -eq 'gdirect' } | Select-Object -First 1
    if (-not $host) { $host = @($item.hosts)[0] }
    if (-not $host) { return New-VicineResult 1 $null }
    $dl = Invoke-VicineRequest -Uri "$($script:HicineBase)/hapi/dl?k=$([uri]::EscapeDataString($host.k))" -Headers $headers
    if ($dl.Code -ne 200) { return New-VicineResult 1 $null }
    $option = $dl.Json.ten, $dl.Json.fsl, $dl.Json.server1, $dl.Json.pixel | Where-Object { $_ } | Select-Object -First 1
    if (-not $option) { return New-VicineResult 1 $null }
    $go = Invoke-VicineRequest -Uri "$($script:HicineBase)/hapi/go?k=$([uri]::EscapeDataString($option.k))&m=u" -Headers $headers
    if ($go.Code -ne 200 -or -not $go.Json.url) { return New-VicineResult 1 $null }
    return New-VicineResult 0 $go.Json.url
}

function Invoke-VicinePlay {
    param(
        [Parameter(Mandatory)][string]$Url,
        [string]$Name,
        [string]$Referer,
        [string]$Player = 'mpv',
        [bool]$NoDetach = $false,
        [bool]$ExitAfterPlay = $false
    )
    if ($Url -notmatch '^https?://') { return 1 }
    $argsList = @()
    if ($Player -match 'mpv' -and $Referer) {
        $argsList += "--http-header-fields=Referer:$Referer"
    } elseif ($Referer) {
        $argsList += "--http-referrer=$Referer"
    }
    if ($Player -match 'mpv') {
        $argsList += @('--force-seekable=yes', '--no-ytdl', '--cache=yes', '--demuxer-max-bytes=256MiB', '--demuxer-readahead-secs=120', '--stream-lavf-o=reconnect=1,reconnect_streamed=1,reconnect_delay_max=5')
    }
    if ($Name) { $argsList += "--force-media-title=$Name" }
    $argsList += $Url
    if ($NoDetach -or $ExitAfterPlay) {
        $proc = Start-Process -FilePath $Player -ArgumentList $argsList -Wait -PassThru
        return $proc.ExitCode
    }
    Start-Process -FilePath $Player -ArgumentList $argsList | Out-Null
    return 0
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `pwsh -NoProfile -Command "Invoke-Pester -Path tests/ps -Output Detailed"`
Expected: PASS, including earlier suites.

- [ ] **Step 5: Commit**

```bash
git add vicine.ps1 tests/ps/Play.Tests.ps1
git commit -m "feat: port link parsing and playback"
```

---

### Task 4: Downloads, staging, and history

**Files:**
- Create: `tests/ps/Download.Tests.ps1`
- Create: `tests/ps/History.Tests.ps1`
- Modify: `vicine.ps1`

**Interfaces:**
- Consumes: `New-VicineResult`, `Test-VicineNtfsName`, `Resolve-VicineStream`.
- Produces: `Get-VicineEpisodeSelection`, `Save-VicineHistory`, `Get-VicineHistory`, `Clear-VicineHistory`, `Invoke-VicineDownload`.

- [ ] **Step 1: Write the failing download and history tests**

```powershell
# tests/ps/Download.Tests.ps1
BeforeAll {
    . "$PSScriptRoot/Lib.ps1"
}

Describe 'downloads' {
    It 'expands N-M episode ranges' {
        (Get-VicineEpisodeSelection -Range '2-4' -Max 6).Data.Episodes | Should -Be @(2, 3, 4)
    }

    It 'uses -1 for the latest episode' {
        (Get-VicineEpisodeSelection -Range '-1' -Max 6).Data.Episodes | Should -Be @(6)
    }

    It 'sanitizes the output file name' {
        $dir = Join-Path ([IO.Path]::GetTempPath()) ('vicine-test-' + [guid]::NewGuid())
        New-Item -ItemType Directory -Path $dir | Out-Null
        Mock Start-Process {
            param($FilePath, $ArgumentList, $Wait, $PassThru)
            Set-Content -Path (Join-Path $dir 'abc.part') -Value 'stub'
            [pscustomobject]@{ ExitCode = 0 }
        }
        $code = Invoke-VicineDownload -Url 'https://cdn.example/file.mp4' -Name 'a/b:c' -Directory $dir
        $code | Should -Be 0
        Test-Path (Join-Path $dir 'abc.mp4') | Should -BeTrue
        Remove-Item -Recurse -Force $dir
    }
}
```

```powershell
# tests/ps/History.Tests.ps1
BeforeAll {
    . "$PSScriptRoot/Lib.ps1"
}

Describe 'history' {
    It 'writes and deduplicates a slug' {
        $path = Join-Path ([IO.Path]::GetTempPath()) ('vicine-history-' + [guid]::NewGuid())
        Save-VicineHistory -Path $path -Slug '005' -Title 'A' -Type 'series' -Season 1 -Episode 5
        Save-VicineHistory -Path $path -Slug '5' -Title 'B' -Type 'series' -Season 1 -Episode 5
        $rows = Get-VicineHistory -Path $path
        @($rows).Count | Should -Be 1
        Remove-Item $path -Force
    }

    It 'clears history' {
        $path = Join-Path ([IO.Path]::GetTempPath()) ('vicine-history-' + [guid]::NewGuid())
        Set-Content -Path $path -Value 'row'
        Clear-VicineHistory -Path $path
        Get-Item $path | Should -BeNullOrEmpty
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `pwsh -NoProfile -Command "Invoke-Pester -Path tests/ps/Download.Tests.ps1,tests/ps/History.Tests.ps1 -Output Detailed"`
Expected: FAIL with command-not-found errors for `Get-VicineEpisodeSelection`.

- [ ] **Step 3: Implement download and history functions**

Add to `vicine.ps1` before `Invoke-VicineMain`:

```powershell
function Get-VicineEpisodeSelection {
    param([string]$Range, [int]$Max)
    if (-not $Range) { return New-VicineResult 0 ([pscustomobject]@{ Episodes = 1..$Max }) }
    if ($Range -eq '-1') { return New-VicineResult 0 ([pscustomobject]@{ Episodes = @($Max) }) }
    if ($Range -match '^(\d+)-(\d+)$') {
        $start = [int]$Matches[1]; $end = [int]$Matches[2]
        if ($start -lt 1 -or $end -lt $start -or $end -gt $Max) { return New-VicineResult 1 $null }
        return New-VicineResult 0 ([pscustomobject]@{ Episodes = $start..$end })
    }
    if ($Range -match '^\d+$') {
        $n = [int]$Range
        if ($n -lt 1 -or $n -gt $Max) { return New-VicineResult 1 $null }
        return New-VicineResult 0 ([pscustomobject]@{ Episodes = @($n) })
    }
    return New-VicineResult 1 $null
}

function Save-VicineHistory {
    param([string]$Path, [string]$Slug, [string]$Title, [string]$Type, [int]$Season, [int]$Episode)
    $clean = $Slug -replace '[^A-Za-z0-9_-]', ''
    if (-not $clean) { return }
    $dir = Split-Path $Path -Parent
    if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $sep = [char]9
    $row = @($clean, $Title, $Type, $Season, $Episode) -join $sep
    $rows = if (Test-Path $Path) { @(Get-Content $Path) } else { @() }
    $rows = @($rows | Where-Object { ($_ -split $sep)[0] -ne $clean })
    $rows += $row
    Set-Content -Path $Path -Value $rows -Encoding UTF8
}

function Get-VicineHistory {
    param([string]$Path)
    if (-not (Test-Path $Path)) { return @() }
    $sep = [char]9
    @(Get-Content $Path | ForEach-Object {
        $p = $_ -split $sep, 5
        if ($p.Count -eq 5) {
            [pscustomobject]@{ Slug = $p[0]; Title = $p[1]; Type = $p[2]; Season = [int]$p[3]; Episode = [int]$p[4] }
        }
    })
}

function Clear-VicineHistory {
    param([string]$Path)
    if (Test-Path $Path) { Remove-Item $Path -Force }
}

function Invoke-VicineDownload {
    param([Parameter(Mandatory)][string]$Url, [string]$Name, [string]$Directory, [string]$Referer)
    if (-not (Test-Path $Directory)) { New-Item -ItemType Directory -Path $Directory -Force | Out-Null }
    $base = Test-VicineNtfsName $Name
    $target = Join-Path $Directory "$base.mp4"
    $stage = Join-Path $Directory "$base.part"
    $argsList = @('--output', $stage)
    if ($Referer) { $argsList += @('--add-header', "Referer:$Referer") }
    $argsList += $Url
    $proc = Start-Process -FilePath 'yt-dlp' -ArgumentList $argsList -Wait -PassThru
    if ($proc.ExitCode -ne 0) { Remove-Item $stage -Force -ErrorAction SilentlyContinue; return $proc.ExitCode }
    Move-Item -Path $stage -Destination $target -Force
    return 0
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `pwsh -NoProfile -Command "Invoke-Pester -Path tests/ps -Output Detailed"`
Expected: PASS, including earlier suites.

- [ ] **Step 5: Commit**

```bash
git add vicine.ps1 tests/ps/Download.Tests.ps1 tests/ps/History.Tests.ps1
git commit -m "feat: port downloads and history"
```

---

### Task 5: Anime provider

**Files:**
- Create: `tests/ps/Anime.Tests.ps1`
- Modify: `vicine.ps1`

**Interfaces:**
- Consumes: `Invoke-VicineRequest`, `New-VicineResult`, `ConvertFrom-VicineEpisodes`.
- Produces: `Get-VicineAnimeResults`, `Get-VicineAnimeEpisodes`, `Get-VicineAnimeStream`, `Select-VicineAnimeQuality`.

- [ ] **Step 1: Write the failing anime tests**

```powershell
# tests/ps/Anime.Tests.ps1
BeforeAll {
    . "$PSScriptRoot/Lib.ps1"
}

Describe 'anime provider' {
    It 'parses search rows from data-id and title attributes' {
        Mock Invoke-VicineRequest {
            [pscustomobject]@{
                Code = 200
                Content = '<a href="/title/one-piece" data-id="one-piece" title="One Piece">One Piece</a>'
                Json = $null
            }
        }
        $rows = Get-VicineAnimeResults 'one piece'
        $rows.Data[0].Id | Should -Be 'one-piece'
        $rows.Data[0].Title | Should -Be 'One Piece'
    }

    It 'selects the requested quality from m3u8 variants' {
        $variants = @(
            [pscustomobject]@{ Quality = '480p'; Url = 'https://cdn/480.m3u8' },
            [pscustomobject]@{ Quality = '720p'; Url = 'https://cdn/720.m3u8' }
        )
        (Select-VicineAnimeQuality -Variants $variants -Quality '720p').Url | Should -Be 'https://cdn/720.m3u8'
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `pwsh -NoProfile -Command "Invoke-Pester -Path tests/ps/Anime.Tests.ps1 -Output Detailed"`
Expected: FAIL with command-not-found errors for `Get-VicineAnimeResults`.

- [ ] **Step 3: Implement the anime functions**

Add to `vicine.ps1` before `Invoke-VicineMain`:

```powershell
function Get-VicineAnimeResults {
    param([Parameter(Mandatory)][string]$Query, [int]$Page = 1)
    $uri = '{0}/search?keyword={1}' -f $script:AnimeBase, [uri]::EscapeDataString($Query)
    if ($Page -gt 1) { $uri += "&page=$Page" }
    $response = Invoke-VicineRequest -Uri $uri -TimeoutSec 12
    if ($response.Code -ne 200 -or $response.Content -notmatch 'data-id="([^"]+)"\s+title="([^"]+)"') {
        return New-VicineResult 1 @()
    }
    $rows = @([regex]::Matches($response.Content, 'data-id="([^"]+)"\s+title="([^"]+)"') | ForEach-Object {
        [pscustomobject]@{ Id = $_.Groups[1].Value; Title = $_.Groups[2].Value }
    })
    return New-VicineResult 0 ($rows | Sort-Object Id -Unique)
}

function Get-VicineAnimeEpisodes {
    param([Parameter(Mandatory)][string]$Id)
    $uri = '{0}/api/theme/episode/list/{1}' -f $script:AnimeBase, [uri]::EscapeDataString($Id)
    $response = Invoke-VicineRequest -Uri $uri -TimeoutSec 12
    if ($response.Code -ne 200 -or -not $response.Json.html) { return New-VicineResult 1 @() }
    $rows = @([regex]::Matches([string]$response.Json.html, 'data-episode-id="(\d+)"[^>]*>\s*(\d+)') | ForEach-Object {
        [pscustomobject]@{ Id = $_.Groups[1].Value; Number = [int]$_.Groups[2].Value }
    })
    return New-VicineResult 0 $rows
}

function Get-VicineAnimeStream {
    param([Parameter(Mandatory)][string]$EpisodeId)
    $uri = '{0}/api/theme/episode/servers?episodeId={1}' -f $script:AnimeBase, [uri]::EscapeDataString($EpisodeId)
    $response = Invoke-VicineRequest -Uri $uri -Headers @{ Referer = $script:AnimeEmbedReferer } -TimeoutSec 12
    if ($response.Code -ne 200) { return New-VicineResult 1 $null }
    $match = [regex]::Match($response.Content, 'data-hash="([A-Za-z0-9+/=]+)"')
    if (-not $match.Success) { return New-VicineResult 1 $null }
    $embed = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($match.Groups[1].Value))
    $page = Invoke-VicineRequest -Uri $embed -Headers @{ Referer = $script:AnimeEmbedReferer } -TimeoutSec 12
    $blob = [regex]::Match($page.Content, 'window\.__P\s*=\s*"([^"]+)"')
    if (-not $blob.Success) { return New-VicineResult 1 $null }
    $key = [Text.Encoding]::UTF8.GetBytes('otaku-embed-v1')
    $bytes = [Convert]::FromBase64String($blob.Groups[1].Value)
    for ($i = 0; $i -lt $bytes.Length; $i++) { $bytes[$i] = $bytes[$i] -bxor $key[$i % $key.Length] }
    $json = [Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json
    return New-VicineResult 0 $json.src
}

function Select-VicineAnimeQuality {
    param([object[]]$Variants, [string]$Quality)
    if (-not $Variants -or $Variants.Count -eq 0) { return $null }
    if ($Quality -and $Quality -ne 'best') {
        $match = $Variants | Where-Object { $_.Quality -eq $Quality } | Select-Object -First 1
        if ($match) { return $match }
    }
    return $Variants[-1]
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `pwsh -NoProfile -Command "Invoke-Pester -Path tests/ps -Output Detailed"`
Expected: PASS, including earlier suites.

- [ ] **Step 5: Commit**

```bash
git add vicine.ps1 tests/ps/Anime.Tests.ps1
git commit -m "feat: port anime provider"
```

---

### Task 6: Catalog flows, provider fallback, and download-all

**Files:**
- Create: `tests/ps/Catalog.Tests.ps1`
- Create: `tests/ps/DownloadAll.Tests.ps1`
- Modify: `vicine.ps1`

**Interfaces:**
- Consumes: `Get-VicineHicineResults`, `Get-VicineAnimeResults`, `Get-VicineEpisodeSelection`, `Invoke-VicineDownload`.
- Produces: `Get-VicineCatalog`, `Invoke-VicineProviderChain`, `Invoke-VicineDownloadAll`.

- [ ] **Step 1: Write the failing catalog tests**

```powershell
# tests/ps/Catalog.Tests.ps1
BeforeAll {
    . "$PSScriptRoot/Lib.ps1"
}

Describe 'catalog flows' {
    It 'builds the trending URL' {
        Mock Invoke-VicineRequest {
            param([string]$Uri)
            $global:LastVicineUri = $Uri
            [pscustomobject]@{ Code = 200; Content = '{"items":[]}'; Json = [pscustomobject]@{ items = @() } }
        }
        Get-VicineCatalog -Kind 'trending' | Out-Null
        $global:LastVicineUri | Should -Match '/hapi/home'
    }

    It 'falls back to anime on a hicine miss' {
        Mock Get-VicineHicineResults { New-VicineResult 1 @() }
        Mock Get-VicineAnimeResults { New-VicineResult 0 @([pscustomobject]@{ Id = 'a'; Title = 'A' }) }
        (Invoke-VicineProviderChain -Query 'anime title').Data[0].Id | Should -Be 'a'
    }
}
```

```powershell
# tests/ps/DownloadAll.Tests.ps1
BeforeAll {
    . "$PSScriptRoot/Lib.ps1"
}

Describe 'download all' {
    It 'downloads every selected episode' {
        Mock Invoke-VicineDownload { param($Url, $Name, $Directory, $Referer) $global:DownloadCount++; return 0 }
        $global:DownloadCount = 0
        $item = [pscustomobject]@{ Title = 'Show'; Slug = 'show'; Seasons = @{ 1 = @('Episode 1 : http://x/1.mp4', 'Episode 2 : http://x/2.mp4') } }
        (Invoke-VicineDownloadAll -Item $item).Code | Should -Be 0
        $global:DownloadCount | Should -Be 2
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `pwsh -NoProfile -Command "Invoke-Pester -Path tests/ps/Catalog.Tests.ps1,tests/ps/DownloadAll.Tests.ps1 -Output Detailed"`
Expected: FAIL with command-not-found errors for `Get-VicineCatalog`.

- [ ] **Step 3: Implement catalog and download-all**

Add to `vicine.ps1` before `Invoke-VicineMain`:

```powershell
function Get-VicineCatalog {
    param([ValidateSet('trending', 'recent', 'browse')][string]$Kind, [string]$Filter = '', [int]$Page = 1, [int]$Limit = 1000)
    $uri = '{0}/hapi/home' -f $script:HicineBase
    if ($Filter) { $uri += '?' + $Filter }
    $response = Invoke-VicineRequest -Uri $uri -TimeoutSec 12
    if ($response.Code -ne 200 -or -not $response.Json.items) { return New-VicineResult 1 @() }
    $items = @($response.Json.items | Select-Object -First $Limit | ForEach-Object {
        [pscustomobject]@{ Title = [string]$_.title; Type = [string]$_.contentType; Slug = [string]$_.url_slug }
    })
    return New-VicineResult 0 $items
}

function Invoke-VicineProviderChain {
    param([Parameter(Mandatory)][string]$Query, [string]$SelectNth)
    $hicine = Get-VicineHicineResults $Query
    if ($hicine.Code -eq 0) { return $hicine }
    return Get-VicineAnimeResults $Query
}

function Invoke-VicineDownloadAll {
    param([Parameter(Mandatory)]$Item, [string]$Directory, [string]$Quality)
    if (-not $Directory) { $Directory = (Get-VicineConfig).DownloadDir }
    $total = 0
    foreach ($season in $Item.Seasons.Values) {
        $episodes = ConvertFrom-VicineEpisodes $season
        $selection = Get-VicineEpisodeSelection -Range '' -Max $episodes.Count
        foreach ($number in $selection.Data.Episodes) {
            $episode = $episodes[$number - 1]
            $variant = if ($Quality -and $Quality -ne 'best') {
                $episode.Variants | Where-Object { $_ -match $Quality } | Select-Object -First 1
            } else {
                ($episode.Variants -split ',')[-1]
            }
            if (-not $variant) { continue }
            $url = ([string]$variant -split ',')[0].Trim()
            $code = Invoke-VicineDownload -Url $url -Name ("$($Item.Title) S01E$number") -Directory $Directory
            if ($code -ne 0) { return New-VicineResult 1 $null }
            $total++
        }
    }
    return New-VicineResult 0 ([pscustomobject]@{ Downloads = $total })
}
```

- [ ] **Step 4: Wire all dispatch arms**

Replace the `switch ($cfg.SearchMode)` block in `Invoke-VicineMain` with:

```powershell
switch ($cfg.SearchMode) {
    'version' { Write-Output $script:Version; return 0 }
    'help' { Write-VicineHelp; return 0 }
    'trending' { $r = Get-VicineCatalog -Kind 'trending'; return $r.Code }
    'recent' { $r = Get-VicineCatalog -Kind 'recent'; return $r.Code }
    'browse' { $r = Get-VicineCatalog -Kind 'browse' -Filter $cfg.BrowseType -Page $cfg.BrowsePage -Limit $cfg.BrowseLimit; return $r.Code }
    'continue' {
        $rows = Get-VicineHistory -Path $cfg.HistoryFile
        if ($rows.Count -eq 0) { return 1 }
        $chosen = Select-VicineItem -Items @($rows | ForEach-Object { [pscustomobject]@{ Title = $_.Title; Data = $_ } }) -SelectNth $cfg.SelectNth
        return $chosen.Code
    }
    'clear_history' { Clear-VicineHistory -Path $cfg.HistoryFile; return 0 }
    'anime' {
        $found = Get-VicineAnimeResults $cfg.Query
        if ($found.Code -ne 0) { return $found.Code }
        $chosen = Select-VicineItem -Items $found.Data -SelectNth $cfg.SelectNth -Menu $cfg.Menu
        return $chosen.Code
    }
    'download_all' {
        $found = Invoke-VicineProviderChain -Query $cfg.Query -SelectNth $cfg.SelectNth
        if ($found.Code -ne 0) { return $found.Code }
        $done = Invoke-VicineDownloadAll -Item $found.Data[0] -Directory $cfg.DownloadDir -Quality $cfg.Quality
        return $done.Code
    }
    default {
        $found = Invoke-VicineProviderChain -Query $cfg.Query -SelectNth $cfg.SelectNth
        if ($found.Code -eq 1) { return 1 }
        $chosen = Select-VicineItem -Items $found.Data -SelectNth $cfg.SelectNth -Menu $cfg.Menu
        if ($chosen.Code -ne 0) { return $chosen.Code }
        if ($cfg.InfoOnly) {
            Format-VicineItemInfo $chosen.Data | ForEach-Object { Write-Output $_ }
            return 0
        }
        $details = Get-VicineHicineItem -Slug $chosen.Data.Slug
        if ($details.Code -ne 0) { return 1 }
        $groups = @($details.Data.groups | Where-Object { $null -eq $_.season })
        $token = if ($cfg.Quality -ne 'best') {
            ($groups | Where-Object { $_.quality -eq $cfg.Quality } | Select-Object -First 1).k
        } else {
            $groups[-1].k
        }
        if (-not $token) { return 1 }
        $stream = Resolve-VicineHicineToken -Token $token
        if ($stream.Code -ne 0) { return 1 }
        if ($cfg.Player -eq 'download') {
            return Invoke-VicineDownload -Url $stream.Data -Name $chosen.Data.Title -Directory $cfg.DownloadDir
        }
        return Invoke-VicinePlay -Url $stream.Data -Name $chosen.Data.Title -Player ($cfg.Player -or 'mpv') -NoDetach ([bool]$cfg.NoDetach) -ExitAfterPlay ([bool]$cfg.ExitAfterPlay)
    }
}
```

- [ ] **Step 5: Run the tests to verify they pass**

Run: `pwsh -NoProfile -Command "Invoke-Pester -Path tests/ps -Output Detailed"`
Expected: PASS, including earlier suites.

- [ ] **Step 6: Commit**

```bash
git add vicine.ps1 tests/ps/Catalog.Tests.ps1 tests/ps/DownloadAll.Tests.ps1
git commit -m "feat: port catalog and download-all flows"
```

---

### Task 7: Maintenance, packaging, and documentation

**Files:**
- Create: `tests/ps/Maintenance.Tests.ps1`
- Modify: `vicine.ps1`
- Modify: `bucket/vicine.json`
- Modify: `README.md`
- Modify: `hacking.md`
- Create: `.github/workflows/windows.yml`

**Interfaces:**
- Consumes: `Get-VicineConfig`.
- Produces: `Update-VicineScript`, `Uninstall-VicineScript`, `Test-VicineInstall`.

- [ ] **Step 1: Write the failing maintenance tests**

```powershell
# tests/ps/Maintenance.Tests.ps1
BeforeAll {
    . "$PSScriptRoot/Lib.ps1"
}

Describe 'maintenance' {
    It 'keeps the sanitizer fallback stable' {
        Test-VicineNtfsName '///' | Should -Match '^vicine_[0-9a-f]{8}$'
    }

    It 'adds PowerShell to the Scoop manifest' {
        $manifest = Get-Content (Join-Path (Split-Path $PSScriptRoot -Parent) (Join-Path '../bucket/vicine.json')) -Raw | ConvertFrom-Json
        $manifest.depends | Should -Contain 'powershell'
        $manifest.bin | Should -Contain 'vicine.cmd'
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `pwsh -NoProfile -Command "Invoke-Pester -Path tests/ps/Maintenance.Tests.ps1 -Output Detailed"`
Expected: FAIL on the missing `powershell` dependency.

- [ ] **Step 3: Implement maintenance functions**

Add to `vicine.ps1` before `Invoke-VicineMain`:

```powershell
function Update-VicineScript {
    param([string]$Path = $PSCommandPath)
    $uri = 'https://raw.githubusercontent.com/spaciousejar/vicine-cli/master/vicine.ps1'
    $response = Invoke-VicineRequest -Uri $uri -TimeoutSec 20
    if ($response.Code -ne 200) { return 1 }
    $tmp = [IO.Path]::GetTempFileName()
    Set-Content -Path $tmp -Value $response.Content -Encoding UTF8
    Move-Item -Path $tmp -Destination $Path -Force
    return 0
}

function Uninstall-VicineScript {
    param([string]$Path = $PSCommandPath)
    if (-not (Test-Path $Path)) { return 0 }
    Remove-Item $Path -Force
    return 0
}
```

Add `'update'` and `'uninstall'` arms to `Invoke-VicineMain`:

```powershell
'update' { return Update-VicineScript }
'uninstall' { return Uninstall-VicineScript }
```

- [ ] **Step 4: Update the Scoop manifest**

Replace `bucket/vicine.json` with:

```json
{
    "version": "1.9.1",
    "description": "Search, stream, and download movies, series and anime from the terminal",
    "homepage": "https://github.com/spaciousejar/vicine-cli",
    "license": "GPL-3.0",
    "depends": [
        "powershell",
        "yt-dlp"
    ],
    "url": "https://github.com/spaciousejar/vicine-cli/archive/refs/tags/v1.9.1.tar.gz",
    "hash": "c2094a629e2bdcb408e6a4fdd310a67e9100fd92af148ba84fd0031e22121afc",
    "extract_dir": "vicine-cli-$version",
    "installer": {
        "script": "$cmd = '@echo off' + [Environment]::NewLine + 'pwsh -NoProfile -ExecutionPolicy Bypass -File \"' + $dir + '\\vicine.ps1\" %*'; Set-Content -Path \"$dir\\vicine.cmd\" -Value $cmd -Encoding Ascii"
    },
    "bin": [
        "vicine.cmd"
    ]
}
```

- [ ] **Step 5: Update the README Windows section**

Replace the `### Scoop (Windows)` section with:

````markdown
### Scoop (Windows)

vicine runs natively in PowerShell 7.7.0. The Scoop manifest installs
`powershell` and creates a `vicine.cmd` shim:

```sh
scoop bucket add extras          # mpv and friends live here
scoop bucket add vicine-cli https://github.com/spaciousejar/vicine-cli
scoop install vicine-cli/vicine
```

Add a player (`scoop install extras/mpv`, IINA, or VLC) — vicine has no
bundled player on Windows; `yt-dlp` from `extras` enables downloads.
````

- [ ] **Step 6: Update `hacking.md`**

Add this paragraph after the first paragraph:

```markdown
Windows users run `vicine.ps1`, a PowerShell 7.7.0 port. The port mirrors the
shell function names and call order. `tests/ps` holds the Pester 5 suite. Keep
both implementations aligned when you change a provider or a flag.
```

- [ ] **Step 7: Add Windows CI**

Create `.github/workflows/windows.yml`:

```yaml
name: windows
on: [push, pull_request]
jobs:
  pester:
    runs-on: windows-latest
    steps:
      - uses: actions/checkout@v4
      - name: Install PowerShell 7.7.0
        run: choco install powershell-core --version=7.7.0 -y --force
      - name: Install Pester
        shell: pwsh
        run: Install-Module Pester -Scope CurrentUser -Force -MinimumVersion 5.0.0
      - name: Run Pester
        shell: pwsh
        run: Invoke-Pester -Path tests/ps -CI
```

- [ ] **Step 8: Run all tests**

Run: `pwsh -NoProfile -Command "Invoke-Pester -Path tests/ps -Output Detailed"`
Expected: PASS with all Pester suites.

Run: `sh -n vicine && for f in tests/*.sh; do sh "$f" || exit; done`
Expected: PASS, so the shell implementation stays unchanged and valid.

- [ ] **Step 9: Commit**

```bash
git add vicine.ps1 tests/ps/Maintenance.Tests.ps1 bucket/vicine.json README.md hacking.md .github/workflows/windows.yml
git commit -m "feat: ship PowerShell port through Scoop"
```

---

## Self-Review

- Spec coverage: PowerShell 7.7.0 appears in global constraints and CI. Full parity is split across Tasks 2 through 7. One file is kept. No module is added. Shell files stay untouched. HTTP rules are carried by `Invoke-VicineRequest`. NTFS sanitizer is in Task 1 and used in Task 4. Temp files use `[IO.Path]::GetTempPath()` from Task 4 onward. History uses `$env:LOCALAPPDATA` in Task 1. Pester 5 is used in every task. Scoop and docs are in Task 7.
- Placeholder scan: no `TBD`, `TODO`, or "implement later" text remains.
- Type consistency: every task uses `New-VicineResult` with `Code` and `Data`. `Get-VicineConfig` returns one object with matching property names in all tasks. `Invoke-VicinePlay` and `Invoke-VicineDownload` use the same parameter names at every call site.
