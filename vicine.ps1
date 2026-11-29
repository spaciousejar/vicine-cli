#!/usr/bin/env pwsh
#Requires -Version 7.7

$script:Version = '1.9.1'
$script:HicineBase = 'https://hicine.biz'
$script:AnimeBase = 'https://hianime.at'
$script:UserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36'
$script:AnimeEmbedReferer = 'https://zokoanime.video/'
$script:AnimeZokoKey = 'otaku-embed-v1'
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
    $localData = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { Join-Path $HOME '.local/share' }
    $cfg = [ordered]@{
        SearchMode = ''
        Query = ''
        Quality = if ($env:VICINE_QUALITY) { $env:VICINE_QUALITY.ToLowerInvariant() } else { 'best' }
        SelectNth = $env:VICINE_SELECT_NTH
        Player = $null
        Menu = if ($env:VICINE_MENU) { $env:VICINE_MENU } else { 'fzf' }
        DownloadDir = if ($env:VICINE_DOWNLOAD_DIR) { $env:VICINE_DOWNLOAD_DIR } else { Join-Path $HOME 'Movies' }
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
        Write-Host ('[{0}] {1}' -f $i, $Items[$i].Title)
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
    if ($response.Content -match '^\s*(<|\{)') { return New-VicineResult 1 $null }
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
    $streamHost = @($item.hosts) | Where-Object { $_.id -eq 'gdirect' } | Select-Object -First 1
    if (-not $streamHost) { $streamHost = @($item.hosts)[0] }
    if (-not $streamHost) { return New-VicineResult 1 $null }
    $dl = Invoke-VicineRequest -Uri "$($script:HicineBase)/hapi/dl?k=$([uri]::EscapeDataString($streamHost.k))" -Headers $headers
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
    $launchArgs = @($argsList | ForEach-Object {
        if ($_ -match '\s') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ }
    })
    if ($NoDetach -or $ExitAfterPlay) {
        $proc = Start-Process -FilePath $Player -ArgumentList $launchArgs -Wait -PassThru
        return $proc.ExitCode
    }
    Start-Process -FilePath $Player -ArgumentList $launchArgs | Out-Null
    return 0
}

function Get-VicineEpisodeSelection {
    param([string]$Range, [int]$Max)
    if ($Max -lt 1) { return New-VicineResult 0 ([pscustomobject]@{ Episodes = @() }) }
    if (-not $Range) { return New-VicineResult 0 ([pscustomobject]@{ Episodes = 1..$Max }) }
    if ($Range -eq '-1') { return New-VicineResult 0 ([pscustomobject]@{ Episodes = @($Max) }) }
    if ($Range -match '^(\d+)-(\d+)$') {
        $start = [int]$Matches[1]; $end = [int]$Matches[2]
        if ($start -lt 1 -or $end -lt $start -or $end -gt $Max) { return New-VicineResult 1 $null }
        return New-VicineResult 0 ([pscustomobject]@{ Episodes = $start..$end })
    }
    if ($Range -match '^(\d+)--1$') {
        $start = [int]$Matches[1]
        if ($start -lt 1 -or $start -gt $Max) { return New-VicineResult 1 $null }
        return New-VicineResult 0 ([pscustomobject]@{ Episodes = @($start..$Max) })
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
    $Title = $Title -replace "[\t\r\n]", ' '
    $row = @($clean, $Title, $Type, $Season, $Episode) -join $sep
    $rows = if (Test-Path $Path) { @(Get-Content $Path) } else { @() }
    $rows = @($rows | Where-Object { ($_ -split $sep)[0] -cne $clean })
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

function Get-VicineAnimeResults {
    param([Parameter(Mandatory)][string]$Query, [int]$Page = 1)
    $pages = if ($Page -gt 1) { @($Page) } else { @(1, 2) }
    $rows = @()
    foreach ($currentPage in $pages) {
        $uri = '{0}/search?keyword={1}&page={2}' -f $script:AnimeBase, [uri]::EscapeDataString($Query), $currentPage
        $response = Invoke-VicineRequest -Uri $uri -TimeoutSec 10
        if ($response.Code -in 403, 429) { return New-VicineResult 1 @() }
        if ($response.Code -ne 200) { continue }
        $content = [string]$response.Content -replace '\r?\n', ' '
        if ($content -match 'challenge|captcha') { return New-VicineResult 1 @() }
        $anchors = [regex]::Matches($content, 'href="[^"]*/watch/[^"]+"[^>]*title="([^"]*)"[^>]*data-id="([0-9]+)"|href="[^"]*"[^>]*data-id="([^"]+)"[^>]*title="([^"]*)"')
        foreach ($anchor in $anchors) {
            $rawTitle = if ($anchor.Groups[1].Success) { $anchor.Groups[1].Value } else { $anchor.Groups[4].Value }
            $id = if ($anchor.Groups[2].Success) { $anchor.Groups[2].Value } else { $anchor.Groups[3].Value }
            $title = [System.Net.WebUtility]::HtmlDecode($rawTitle) -replace '[\x00-\x08\x0B-\x1F\x7F]', ''
            $rows += [pscustomobject]@{ Id = $id; Title = $title }
        }
        if ($rows.Count -gt 0) { break }
    }
    if ($rows.Count -eq 0) { return New-VicineResult 1 @() }
    return New-VicineResult 0 $rows
}

function Get-VicineAnimeEpisodes {
    param([Parameter(Mandatory)][string]$Id)
    $animeId = $Id -replace '^.*-', ''
    $uri = '{0}/api/theme/episode/list/{1}' -f $script:AnimeBase, [uri]::EscapeDataString($animeId)
    $response = Invoke-VicineRequest -Uri $uri -TimeoutSec 30
    if ($response.Code -ne 200 -or -not $response.Json -or -not $response.Json.html) { return New-VicineResult 1 @() }
    $content = [string]$response.Json.html -replace '\r?\n', ' '
    $seen = @{}
    $rows = @([regex]::Matches($content, 'data-number="(\d+)"\s+data-id="(\d+)"|data-episode-id="(\d+)"[^>]*>\s*(\d+)') | ForEach-Object {
        if ($_.Groups[1].Success) {
            [pscustomobject]@{ Id = $_.Groups[2].Value; Number = [int]$_.Groups[1].Value }
        } else {
            [pscustomobject]@{ Id = $_.Groups[3].Value; Number = [int]$_.Groups[4].Value }
        }
    } | Where-Object {
        $key = "$($_.Id)`t$($_.Number)"
        if ($seen.ContainsKey($key)) { $false } else { $seen[$key] = $true; $true }
    })
    if ($rows.Count -eq 0) { return New-VicineResult 1 @() }
    return New-VicineResult 0 $rows
}

function ConvertFrom-VicineZokoPayload {
    param([Parameter(Mandatory)][string]$Payload)
    try { $bytes = [Convert]::FromBase64String($Payload) } catch { return '' }
    $keyBytes = [Text.Encoding]::ASCII.GetBytes($script:AnimeZokoKey)
    for ($i = 0; $i -lt $bytes.Length; $i++) {
        $bytes[$i] = $bytes[$i] -bxor $keyBytes[$i % $keyBytes.Length]
    }
    return [Text.Encoding]::UTF8.GetString($bytes)
}

function ConvertFrom-VicineAnimeVariants {
    param([string]$Content, [string]$MasterUrl)
    $base = $MasterUrl.Substring(0, $MasterUrl.LastIndexOf('/') + 1)
    $resolution = ''
    $variants = @()
    foreach ($line in ($Content -split '\r?\n')) {
        if ($line -match 'RESOLUTION=\d+x(\d+)') { $resolution = $Matches[1] }
        if ($line -match '^(?:(\d+)/index\.m3u8|https?://\S*index\.m3u8)$') {
            $height = $resolution
            if (-not $height) { $height = $Matches[1] }
            if (-not $height) { $height = [regex]::Match($line, '/(\d+)/index\.m3u8$').Groups[1].Value }
            if (-not $height) { continue }
            $url = if ($line -match '^https?://') { $line } else { $base + $line }
            $variants += [pscustomobject]@{ Quality = ('{0}p' -f $height); Url = $url }
            $resolution = ''
        }
    }
    return @($variants | Sort-Object { [int]($_.Quality -replace 'p$', '') } -Descending)
}

function Get-VicineAnimeStream {
    param([Parameter(Mandatory)][string]$EpisodeId, [string]$Mode)
    if (-not $Mode) {
        $Mode = if ($script:VicineConfig) { $script:VicineConfig.AnimeMode } elseif ($env:VICINE_ANIME_MODE) { $env:VICINE_ANIME_MODE } else { 'dub' }
    }
    $uri = '{0}/api/theme/episode/servers?episodeId={1}' -f $script:AnimeBase, [uri]::EscapeDataString($EpisodeId)
    $response = Invoke-VicineRequest -Uri $uri -TimeoutSec 10
    if ($response.Code -ne 200) { return New-VicineResult 1 @() }
    $html = if ($response.Json -and $response.Json.html) { [string]$response.Json.html } else { [string]$response.Content }
    $pattern = 'server-item(?=[^>]*\bdata-type="{0}")(?=[^>]*\bdata-server-name="ZokoAnime")(?=[^>]*\bdata-hash="([^"]+)")[^>]*>'
    $server = [regex]::Match($html, [string]::Format($pattern, [regex]::Escape($Mode)))
    if (-not $server.Success) { return New-VicineResult 1 @() }
    try { $embed = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($server.Groups[1].Value)) } catch { return New-VicineResult 1 @() }
    if ($embed -notmatch '^https?://') { return New-VicineResult 1 @() }
    $page = Invoke-VicineRequest -Uri $embed -Headers @{ Referer = $script:AnimeEmbedReferer } -TimeoutSec 15
    if ($page.Code -ne 200) { return New-VicineResult 1 @() }
    $blob = [regex]::Match([string]$page.Content, 'window\.__P\s*=\s*"([^"]+)"')
    if (-not $blob.Success) { return New-VicineResult 1 @() }
    $decoded = ConvertFrom-VicineZokoPayload $blob.Groups[1].Value
    $src = [regex]::Match($decoded, '"src"\s*:\s*"([^"]+)"').Groups[1].Value
    if ($src -notmatch '^https?://') { return New-VicineResult 1 @() }
    $playlist = Invoke-VicineRequest -Uri $src -Headers @{ Referer = $script:AnimeEmbedReferer } -TimeoutSec 15
    if ($playlist.Code -ne 200) { return New-VicineResult 1 @() }
    $variants = @(ConvertFrom-VicineAnimeVariants -Content $playlist.Content -MasterUrl $src)
    if ($variants.Count -eq 0) { $variants = @([pscustomobject]@{ Quality = 'auto'; Url = $src }) }
    return New-VicineResult 0 $variants
}

function Select-VicineAnimeQuality {
    param([object[]]$Variants, [string]$Quality)
    if (-not $Variants -or $Variants.Count -eq 0) { return $null }
    $choices = @($Variants)
    if ($Quality -eq 'worst') {
        $numbered = @($choices | Where-Object { [string]$_.Quality -match '^\d+p$' })
        if ($numbered.Count -gt 0) { return $numbered[-1] }
    }
    if ($Quality -and $Quality -ne 'best' -and $Quality -ne 'worst') {
        $match = $choices | Where-Object { ('{0}>{1}' -f $_.Quality, $_.Url) -like "*$Quality*" } | Select-Object -First 1
        if ($match) { return $match }
    }
    return $choices[0]
}

function Write-VicineHelp { Write-Host "vicine $script:Version`nUsage: vicine [options] [query]`nOptions: -s -A -t -r -b -q -e -n -c -C -U -i -d -D -p -V -h --dub --sub --rofi --dmenu --no-detach --exit-after-play --download-dir --page --limit" }

function Invoke-VicineMain {
    param([string[]]$Arguments = @())
    $cfg = Get-VicineConfig $Arguments
    $script:VicineConfig = $cfg
    switch ($cfg.SearchMode) {
        'version' { Write-Host $script:Version; return 0 }
        'help' { Write-VicineHelp; return 0 }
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
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    try { exit (Invoke-VicineMain $args) }
    catch { Write-Error $_.Exception.Message; exit 1 }
}
