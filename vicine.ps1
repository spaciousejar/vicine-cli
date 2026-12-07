#!/usr/bin/env pwsh
#Requires -Version 7.7

$script:Version = '1.9.2'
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

function Get-VicineArgValue {
    param([string[]]$Arguments, [ref]$Index, [string]$Flag)
    if ($Index.Value + 1 -ge $Arguments.Count -or [string]::IsNullOrEmpty($Arguments[$Index.Value + 1])) {
        throw "Missing value for $Flag"
    }
    $Index.Value++
    return $Arguments[$Index.Value]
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
        BrowseType = ''
        BrowsePage = 1
        BrowseLimit = 1000
        InfoOnly = $false
        DownloadAll = $false
        NoDetach = $false
        ExitAfterPlay = $false
        TrendingType = ''
    }
    for ($i = 0; $i -lt $Arguments.Count; $i++) {
        $arg = $Arguments[$i]
        switch -CaseSensitive ($arg) {
            { $_ -cin '-s', '--search', 'search' } { $cfg.SearchMode = 'search' }
            { $_ -cin '-A', '--anime', 'anime' } { $cfg.SearchMode = 'anime' }
            '--dub' { $cfg.AnimeMode = 'dub' }
            '--sub' { $cfg.AnimeMode = 'sub' }
            { $_ -cin '-t', '--trending', 'trending' } {
                $cfg.SearchMode = 'trending'
                if ($i + 1 -lt $Arguments.Count -and $Arguments[$i + 1] -cin @('movies', 'series')) {
                    $i++
                    $cfg.TrendingType = if ($Arguments[$i] -eq 'movies') { 'movie' } else { 'series' }
                }
            }
            { $_ -cin '-r', '--recent', 'recent' } { $cfg.SearchMode = 'recent' }
            { $_ -cin '-b', '--browse', 'browse' } {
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
            { $_ -cin '-i', '--info', 'info' } { $cfg.SearchMode = 'info'; $cfg.InfoOnly = $true }
            { $_ -cin '-d', '--download' } { $cfg.Player = 'download' }
            { $_ -cin '-D', '--download-all' } { $cfg.DownloadAll = $true; $cfg.InfoOnly = $true }
            { $_ -cin '-p', '--player' } { $cfg.Player = Get-VicineArgValue $Arguments ([ref]$i) $_ }
            { $_ -cin '-q', '--quality' } { $cfg.Quality = (Get-VicineArgValue $Arguments ([ref]$i) $_).ToLowerInvariant() }
            { $_ -cin '-e', '--episode' } { $cfg.Episodes = Get-VicineArgValue $Arguments ([ref]$i) $_ }
            { $_ -cin '-n', '--select-nth' } { $cfg.SelectNth = Get-VicineArgValue $Arguments ([ref]$i) $_ }
            { $_ -cin '-c', '--continue' } { $cfg.SearchMode = 'continue' }
            { $_ -cin '-C', '--clear-history' } { $cfg.SearchMode = 'clear_history' }
            '--exit-after-play' { $cfg.ExitAfterPlay = $true; $cfg.NoDetach = $true }
            '--rofi' { $cfg.Menu = 'rofi' }
            '--dmenu' { $cfg.Menu = 'dmenu' }
            '--no-detach' { $cfg.NoDetach = $true }
            '--download-dir' { $cfg.DownloadDir = Get-VicineArgValue $Arguments ([ref]$i) $_ }
            '--page' { $cfg.BrowsePage = [int](Get-VicineArgValue $Arguments ([ref]$i) $_) }
            '--limit' { $cfg.BrowseLimit = [int](Get-VicineArgValue $Arguments ([ref]$i) $_) }
            { $_ -cin '-U', '--update' } { $cfg.SearchMode = 'update' }
            '--uninstall' { $cfg.SearchMode = 'uninstall' }
            { $_ -cin '-V', '-v', '--version', '--v', 'version' } { $cfg.SearchMode = 'version' }
            { $_ -cin '-h', '--help', 'help' } { $cfg.SearchMode = 'help' }
            default { $cfg.Query = if ($cfg.Query) { "$($cfg.Query) $arg" } else { $arg } }
        }
    }
    if ($cfg.Quality -eq '4k') { $cfg.Quality = '2160p' }
    if ($null -ne $cfg.SelectNth -and $cfg.SelectNth -notmatch '^\d+$') {
        throw '--select-nth must be a non-negative integer'
    }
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
    # live /hapi items carry id/kind (same shape Get-VicineCatalog maps);
    # fall back to the mapped names so older fixtures still work
    $items = @($response.Json.items | ForEach-Object {
        [pscustomobject]@{
            Title = [string]$_.title
            Type = if ($_.kind) { [string]$_.kind } else { [string]$_.contentType }
            Slug = if ($_.id) { [string]$_.id } else { [string]$_.url_slug }
            Year = if ($_.year) { [int]$_.year } else { 0 }
            Season = if ($_.season) { [int]$_.season } else { 0 }
            Latest = if ($_.latest) { [int]$_.latest } else { 0 }
        }
    })
    # drop low-confidence matches like POSIX cmd_search: a numbered query
    # needs its number plus a word in the title, a word query needs a word
    $qtokens = @($Query.ToLowerInvariant() -split '[^a-z0-9]+' | Where-Object { $_ })
    $qwords = @($qtokens | Where-Object { $_ -notmatch '^\d+$' -and $_.Length -gt 1 })
    $qnums = @($qtokens | Where-Object { $_ -match '^\d+$' })
    if ($qwords.Count -gt 0 -or $qnums.Count -gt 0) {
        $items = @($items | Where-Object {
            $ttokens = @(([string]$_.Title).ToLowerInvariant() -split '[^a-z0-9]+' | Where-Object { $_ })
            $hasNum = $true
            foreach ($n in $qnums) { if ($ttokens -notcontains $n) { $hasNum = $false } }
            $hasWord = $false
            foreach ($w in $qwords) { if ($ttokens -contains $w) { $hasWord = $true } }
            if ($qnums.Count -gt 0) { $hasNum -and ($qwords.Count -eq 0 -or $hasWord) } else { $hasWord }
        })
    }
    if ($items.Count -eq 0) { return New-VicineResult 1 @() }
    return New-VicineResult 0 $items
}

function Get-VicineHicineItem {
    param([Parameter(Mandatory)][string]$Slug)
    $uri = '{0}/hapi/t?c={1}' -f $script:HicineBase, [uri]::EscapeDataString($Slug)
    $response = Invoke-VicineRequest -Uri $uri -TimeoutSec 12
    if ($response.Code -ne 200 -or -not $response.Json) { return New-VicineResult 1 $null }
    return New-VicineResult 0 $response.Json
}

function Get-VicineHicineGroupEpisodes {
    param([Parameter(Mandatory)][string]$Token)
    $headers = @{ Referer = "$($script:HicineBase)/" }
    $uri = '{0}/hapi/g?k={1}' -f $script:HicineBase, [uri]::EscapeDataString($Token)
    $response = Invoke-VicineRequest -Uri $uri -Headers $headers
    if ($response.Code -ne 200 -or -not $response.Json.items) { return New-VicineResult 1 @() }
    $rows = @($response.Json.items | ForEach-Object {
        [pscustomobject]@{ Episode = [int]$_.ep }
    } | Where-Object { $_.Episode -gt 0 })
    return New-VicineResult 0 $rows
}

function Format-VicineItemLine {
    param($Item, [int]$Number)
    $title = if ($Item.Title) { $Item.Title } else { $Item.title }
    if ($Item.Display) { return '{0}  {1}' -f $Number, $Item.Display }
    $type = if ($Item.Type) { [string]$Item.Type } elseif ($Item.contentType) { [string]$Item.contentType } elseif ($Item.Id -and -not $Item.Slug) { 'anime' } else { 'movie' }
    $extra = ''
    if ($type -eq 'series') {
        $season = if ($Item.Season) { 'S' + $Item.Season } else { '' }
        $latest = if ($Item.Latest) { [string]$Item.Latest } elseif ($Item.Episode) { [string]$Item.Episode } else { '' }
        $extra = @($season, $latest) | Where-Object { $_ } | Join-String -Separator ' '
    } elseif ($Item.Year) {
        $extra = [string]$Item.Year
    }
    if ($extra) { return '{0}  {1}  [{2}]  {3}' -f $Number, $title, $type, $extra }
    return '{0}  {1}  [{2}]' -f $Number, $title, $type
}

function Select-VicineItem {
    param([object[]]$Items, [string]$SelectNth, [string]$Menu = 'fzf')
    if (-not $Items -or $Items.Count -eq 0) { return New-VicineResult 1 $null }
    if ($null -ne $SelectNth -and $SelectNth -ne '') {
        if ($SelectNth -notmatch '^\d+$') { throw 'Selection must be a non-negative integer' }
        $index = [int]$SelectNth
        if ($index -lt 0 -or $index -ge $Items.Count) { return New-VicineResult 1 $null }
        return New-VicineResult 0 $Items[$index]
    }
    if ($Items.Count -eq 1) { return New-VicineResult 0 $Items[0] }
    $lines = @(for ($i = 0; $i -lt $Items.Count; $i++) { Format-VicineItemLine $Items[$i] ($i + 1) })
    $prompt = 'Select ({0} results): ' -f $Items.Count
    $flags = switch ($Menu) {
        'fzf' { @('--reverse', '--cycle', '--prompt', $prompt) }
        'rofi' { @('-sort', '-dmenu', '-i', '-p', $prompt) }
        'dmenu' { @('-l', '20', '-p', $prompt) }
        default { @($prompt) }
    }
    if (Get-Command $Menu -ErrorAction SilentlyContinue) {
        $chosen = @($lines | & $Menu @flags | Select-Object -First 1)
        if ($chosen.Count -gt 0 -and $chosen[0] -match '^\s*(\d+)') {
            $index = [int]$Matches[1] - 1
            if ($index -ge 0 -and $index -lt $Items.Count) { return New-VicineResult 0 $Items[$index] }
        }
        return New-VicineResult 2 $null
    }
    $lines | ForEach-Object { Write-Host $_ }
    $answer = Read-Host 'Select number (q to cancel)'
    if ($answer -eq 'q') { return New-VicineResult 2 $null }
    if ($answer -notmatch '^\d+$' -or [int]$answer -lt 1 -or [int]$answer -gt $Items.Count) {
        return New-VicineResult 2 $null
    }
    return Select-VicineItem -Items $Items -SelectNth ([string]([int]$answer - 1)) -Menu $Menu
}

function Format-VicineItemInfo {
    param([Parameter(Mandatory)]$Item, [object[]]$Episodes = @())
    $title = if ($Item.Title) { $Item.Title } else { $Item.title }
    $type = if ($Item.Type) { [string]$Item.Type } elseif ($Item.contentType) { [string]$Item.contentType } elseif ($Item.Id -and -not $Item.Slug) { 'anime' } else { 'movie' }
    $lines = @("Title: $title", "Type: $type")
    if ($type -eq 'anime') {
        $lines += "Episodes: $(@($Episodes).Count)"
        return $lines
    }
    $links = @(ConvertFrom-VicineLinks -Rows @($Item.links))
    foreach ($link in $links) {
        $detail = if ($link.Size) { '{0} {1}' -f $link.Quality, $link.Size } else { [string]$link.Quality }
        $lines += "Available: $detail"
    }
    $counts = if ($Item.SeasonEpisodeCounts) { $Item.SeasonEpisodeCounts } else { @{} }
    foreach ($season in @($counts.Keys | Sort-Object)) {
        $label = if ([string]$counts[$season] -eq 'archive') { 'archive' } else { "$($counts[$season]) episodes" }
        $lines += "Season $season ($label)"
    }
    return $lines
}

function Get-VicineHicineInfoItem {
    param([Parameter(Mandatory)]$Item)
    $details = Get-VicineHicineItem -Slug ([string]$Item.Slug)
    if ($details.Code -ne 0) { return New-VicineResult $details.Code $null }
    $enriched = Add-VicineItemDetails -Item $Item -Details $details.Data
    $groups = @($enriched.groups | Where-Object { $_ })
    $links = @($enriched.links | Where-Object { $_ })
    if ($links.Count -eq 0) {
        $links = @($groups | Where-Object { $null -eq $_.season -and $_.k } | ForEach-Object {
            'hapi:{0}:-,{1},{2}' -f $_.k, $_.quality, $_.size
        })
    }
    if ($links.Count -gt 0) { $enriched | Add-Member -NotePropertyName links -NotePropertyValue $links -Force }
    $counts = @{}
    foreach ($property in @($enriched.PSObject.Properties | Where-Object { $_.Name -match '^season_\d+$' -and $_.Value })) {
        $season = [int]$property.Name.Substring(7)
        $text = [string]$property.Value
        if ($text -match '^Season ') { $counts[$season] = 'archive'; continue }
        $numbers = @(ConvertFrom-VicineEpisodes -Rows @($text -split '\r?\n') | ForEach-Object { [int]$_.Episode } | Sort-Object -Unique)
        if ($numbers.Count -gt 0) { $counts[$season] = $numbers.Count }
    }
    if ($counts.Count -eq 0) {
        $seasons = @($groups | Where-Object { $null -ne $_.season } | ForEach-Object { [int]$_.season } | Sort-Object -Unique)
        foreach ($season in $seasons) {
            $numbers = @()
            $archive = $false
            foreach ($group in @($groups | Where-Object { [int]$_.season -eq $season })) {
                if (-not $group.k) { $archive = $true; continue }
                $found = Get-VicineHicineGroupEpisodes -Token ([string]$group.k)
                if ($found.Code -eq 0) {
                    $numbers += @($found.Data | ForEach-Object { [int]$_.Episode } | Where-Object { $_ -gt 0 })
                }
            }
            $numbers = @($numbers | Sort-Object -Unique)
            if ($numbers.Count -gt 0) { $counts[$season] = $numbers.Count }
            elseif ($archive) { $counts[$season] = 'archive' }
        }
    }
    $enriched | Add-Member -NotePropertyName SeasonEpisodeCounts -NotePropertyValue $counts -Force
    return New-VicineResult 0 $enriched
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

function Resolve-VicineHicineToken {
    param([Parameter(Mandatory)][string]$Token, [string]$Episode = '')
    $groupToken = $Token
    $embeddedEpisode = ''
    if ($Token -match '^hapi:([^:]+)(?::([^:]+))?$') {
        $groupToken = $Matches[1]
        $embeddedEpisode = $Matches[2]
    }
    if (-not $Episode -and $embeddedEpisode -and $embeddedEpisode -ne '-') { $Episode = $embeddedEpisode }
    $headers = @{ Referer = "$($script:HicineBase)/" }
    $group = Invoke-VicineRequest -Uri "$($script:HicineBase)/hapi/g?k=$([uri]::EscapeDataString($groupToken))" -Headers $headers
    if ($group.Code -ne 200 -or -not $group.Json.items) { return New-VicineResult 1 $null }
    $items = @($group.Json.items)
    $item = if ($Episode -and $Episode -ne '-') { $items | Where-Object { [string]$_.ep -eq $Episode } | Select-Object -First 1 } else { $items[0] }
    if (-not $item) { return New-VicineResult 1 $null }
    # live /hapi/dl returns options[] (direct first); walk every host and
    # option like POSIX hicine_host_url instead of trusting one host
    $hosts = @($item.hosts | Where-Object { $_.id -eq 'gdirect' }) + @($item.hosts | Where-Object { $_.id -ne 'gdirect' })
    foreach ($streamHost in $hosts) {
        if (-not $streamHost.k) { continue }
        $dl = Invoke-VicineRequest -Uri "$($script:HicineBase)/hapi/dl?k=$([uri]::EscapeDataString([string]$streamHost.k))" -Headers $headers
        if ($dl.Code -ne 200 -or -not $dl.Json) { continue }
        $options = @()
        if ($dl.Json.options) {
            $options = @($dl.Json.options | Where-Object { $_.kind -eq 'direct' }) + @($dl.Json.options | Where-Object { $_.kind -ne 'direct' })
        } else {
            $options = @($dl.Json.ten, $dl.Json.fsl, $dl.Json.server1, $dl.Json.pixel | Where-Object { $_ })
        }
        foreach ($option in $options) {
            if (-not $option.k) { continue }
            $go = Invoke-VicineRequest -Uri "$($script:HicineBase)/hapi/go?k=$([uri]::EscapeDataString([string]$option.k))&m=u" -Headers $headers
            if ($go.Code -eq 200 -and $go.Json.url -match '^https?://') { return New-VicineResult 0 $go.Json.url }
        }
    }
    return New-VicineResult 1 $null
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
    if ($Player -match 'iina') {
        if ($Referer) { $argsList += "--mpv-http-header-fields=Referer:$Referer" }
    } elseif ($Player -match 'mpv') {
        if ($Referer) { $argsList += "--http-header-fields=Referer:$Referer" }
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
    param([string]$Range, [int]$Max, [int[]]$Available = @())
    $numbers = if ($Available.Count -gt 0) {
        @($Available | Where-Object { $_ -gt 0 } | Sort-Object -Unique)
    } elseif ($Max -gt 0) {
        @(1..$Max)
    } else {
        @()
    }
    if ($numbers.Count -eq 0) { return New-VicineResult 0 ([pscustomobject]@{ Episodes = @() }) }
    if (-not $Range) { return New-VicineResult 0 ([pscustomobject]@{ Episodes = $numbers }) }
    $last = [int]$numbers[-1]
    if ($Range -eq '-1') { return New-VicineResult 0 ([pscustomobject]@{ Episodes = @($last) }) }
    if ($Range -match '^(\d+)-(\d+)$') {
        $start = [int]$Matches[1]; $end = [int]$Matches[2]
        return New-VicineResult 0 ([pscustomobject]@{ Episodes = @($numbers | Where-Object { $_ -ge $start -and $_ -le $end }) })
    }
    if ($Range -match '^(\d+)--1$') {
        $start = [int]$Matches[1]
        return New-VicineResult 0 ([pscustomobject]@{ Episodes = @($numbers | Where-Object { $_ -ge $start }) })
    }
    if ($Range -match '^\d+$') {
        $n = [int]$Range
        $selected = @($numbers | Where-Object { $_ -eq $n })
        return New-VicineResult 0 ([pscustomobject]@{ Episodes = $selected })
    }
    return New-VicineResult 1 $null
}

function Save-VicineHistory {
    param([string]$Path, [string]$Slug, [string]$Title, [string]$Type, [int]$Season, [int]$Episode)
    $clean = $Slug -replace '[^A-Za-z0-9_-]', ''
    if (-not $clean) { return }
    $dir = Split-Path $Path -Parent
    if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    if (-not $dir) { $dir = '.' }
    # Lock around the read-modify-write, like POSIX update_history: a lock
    # file created with CreateNew (atomic) carrying this pid. A waiter
    # breaks it only when that pid is dead.
    $lock = "$Path.lock"
    $deadline = (Get-Date).AddSeconds(10)
    $acquired = $false
    while (-not $acquired) {
        if (Test-Path -LiteralPath $lock -PathType Leaf) {
            $lockPid = 0
            $lockText = Get-Content -LiteralPath $lock -Raw -ErrorAction SilentlyContinue
            if ($lockText -and [int]::TryParse($lockText.Trim(), [ref]$lockPid) -and $lockPid -gt 0) {
                if (-not (Get-Process -Id $lockPid -ErrorAction SilentlyContinue)) { Remove-Item -LiteralPath $lock -Force -ErrorAction SilentlyContinue }
            }
        } else {
            $stream = $null
            try {
                $stream = [IO.FileStream]::new($lock, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
                $bytes = [Text.Encoding]::ASCII.GetBytes([string]$PID)
                $stream.Write($bytes, 0, $bytes.Length)
                $acquired = $true
            } catch {
                $acquired = $false
            } finally {
                if ($stream) { $stream.Dispose() }
            }
        }
        if (-not $acquired) {
            if ((Get-Date) -ge $deadline) { return }
            Start-Sleep -Milliseconds 100
        }
    }
    $stage = $null
    try {
        $sep = [char]9
        $Title = $Title -replace "[\t\r\n]", ' '
        $row = @($clean, $Title, $Type, $Season, $Episode) -join $sep
        $rows = if (Test-Path $Path) { @(Get-Content $Path) } else { @() }
        $rows = @($rows | Where-Object { ($_ -split $sep)[0] -cne $clean })
        $rows += $row
        $stage = Join-Path $dir ('.vicine-history.' + [guid]::NewGuid().ToString('N') + '.tmp')
        Set-Content -LiteralPath $stage -Value $rows -Encoding UTF8
        Move-Item -LiteralPath $stage -Destination $Path -Force
        $stage = $null
    } finally {
        if ($stage -and (Test-Path -LiteralPath $stage)) { Remove-Item -LiteralPath $stage -Force -ErrorAction SilentlyContinue }
        $lockPidText = (Get-Content -LiteralPath $lock -Raw -ErrorAction SilentlyContinue)
        if ($lockPidText -and $lockPidText.Trim() -eq [string]$PID) { Remove-Item -LiteralPath $lock -Force -ErrorAction SilentlyContinue }
    }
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

function Invoke-VicineContinue {
    param([Parameter(Mandatory)]$Row, [Parameter(Mandatory)]$Config)
    $type = [string]$Row.Type
    $episodes = @()
    if ($type -eq 'anime') {
        $item = [pscustomobject]@{ Id = [string]$Row.Slug; Title = $Row.Title; Type = 'anime' }
        $found = Get-VicineAnimeEpisodes -Id ([string]$Row.Slug)
        if ($found.Code -ne 0) { return $found.Code }
        $episodes = @($found.Data)
    } else {
        $found = Get-VicineHicineItem -Slug ([string]$Row.Slug)
        if ($found.Code -ne 0) { return $found.Code }
        $item = Add-VicineItemDetails ([pscustomobject]@{ Title = $Row.Title; Type = $type; Slug = $Row.Slug }) $found.Data
    }
    Format-VicineItemInfo $item -Episodes $episodes | ForEach-Object { Write-Host $_ }
    if ($Config.InfoOnly) { return 0 }
    $resume = $null
    if ($type -eq 'series') {
        if ([string]$Row.Episode -match '^\d+$') { $resume = '{0}--1' -f $Row.Episode }
        else { $resume = '-1' }
    } elseif ($type -eq 'anime') {
        $numbers = @($episodes | ForEach-Object { [int]$_.Number })
        $resume = if ($numbers -contains [int]$Row.Episode) { '{0}--1' -f $Row.Episode } else { '-1' }
    }
    $play = @{}
    foreach ($property in $Config.PSObject.Properties) { $play[$property.Name] = $property.Value }
    $play['Episodes'] = $resume
    if ($type -eq 'series') { $play['Season'] = [int]$Row.Season }
    return Invoke-VicineSelectedItem -Item $item -Config ([pscustomobject]$play)
}

function Test-VicineStagedFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    $file = Get-Item -LiteralPath $Path
    if ($file.Length -le 0) { Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue; return $false }
    $stream = [IO.File]::OpenRead($file.FullName)
    try {
        $buffer = New-Object byte[] 16
        $count = $stream.Read($buffer, 0, $buffer.Length)
        $head = [Text.Encoding]::ASCII.GetString($buffer, 0, $count).TrimStart()
    } finally {
        $stream.Dispose()
    }
    if ($head -match '^(<|\[|\{|Access denied|Not Found|Not found|Forbidden)') {
        Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
        return $false
    }
    return $true
}

function Get-VicineYtArguments {
    param([string]$Output, [string]$Url, [string]$Referer, [bool]$UseAria2)
    $argsList = @('--output', $Output)
    if ($Referer) { $argsList += @('--referer', $Referer) }
    if ($UseAria2 -and $Url -notmatch '\.(m3u8|mpd)(\?|$)') { $argsList += @('--downloader', 'aria2c') }
    $argsList += @('--no-warnings', '--quiet', '--no-progress', '--no-playlist', '--no-skip-unavailable-fragments', '--fragment-retries', '5', '--socket-timeout', '30', '-N', '16', $Url)
    return @($argsList | ForEach-Object { '"' + ($_ -replace '"', '\"') + '"' })
}

function Invoke-VicineDownload {
    param([Parameter(Mandatory)][string]$Url, [string]$Name, [string]$Directory, [string]$Referer, [string]$Subdirectory)
    if ($Url -notmatch '^https?://') { return 1 }
    $dir = $Directory
    if ($Subdirectory) {
        $raw = @($Subdirectory -split '[\\/]+' | Where-Object { $_ })
        if (@($raw | Where-Object { $_ -eq '..' -or $_ -eq '.' }).Count -gt 0) { return 1 }
        $parts = @($raw | ForEach-Object { Test-VicineNtfsName $_ })
        if ($parts.Count -gt 0) { $dir = Join-Path $Directory ($parts -join [IO.Path]::DirectorySeparatorChar) }
    }
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $base = Join-Path $dir (Test-VicineNtfsName $Name)
    $containers = @('.mp4', '.mkv', '.webm', '.mov', '.avi', '.ts', '.flv', '.m4v')
    $existing = @($containers | Where-Object { Test-Path -LiteralPath ($base + $_) })
    if ($existing.Count -gt 0) { return 0 }
    $nullDevice = if ($IsWindows) { 'NUL' } else { '/dev/null' }
    $probeArgs = @('-sL', '-r', '0-0', '-o', $nullDevice, '--max-time', '10', '-w', '%{http_code}')
    if ($Referer) { $probeArgs += @('-e', $Referer) }
    $probeArgs += $Url
    $global:LASTEXITCODE = 0
    $probe = @(& curl @probeArgs 2>$null | Select-Object -First 1)
    if ($probe.Count -gt 0 -and $probe[0] -in @('401', '403', '404', '410')) { return 1 }

    $target = $base + '.mp4'
    $stage = $base + '.part'
    $useAria2 = [bool](Get-Command aria2c -ErrorAction SilentlyContinue)
    $proc = Start-Process -FilePath 'yt-dlp' -ArgumentList (Get-VicineYtArguments $stage $Url $Referer $useAria2) -Wait -PassThru
    if ($proc.ExitCode -eq 0 -and (Test-VicineStagedFile $stage)) {
        try { Move-Item -LiteralPath $stage -Destination $target -Force -ErrorAction Stop } catch { return 1 }
        return 0
    }
    Remove-Item -LiteralPath $stage -Force -ErrorAction SilentlyContinue

    $placeholder = $base + '.%(ext)s'
    $retry = Start-Process -FilePath 'yt-dlp' -ArgumentList (Get-VicineYtArguments $placeholder $Url $Referer $useAria2) -Wait -PassThru
    $real = @($containers | Where-Object { Test-Path -LiteralPath ($base + $_) } | ForEach-Object { $base + $_ })
    if ($retry.ExitCode -eq 0 -and $real.Count -gt 0 -and (Test-VicineStagedFile $real[0])) { return 0 }
    foreach ($file in $real) { Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue }
    Remove-Item -LiteralPath $placeholder -Force -ErrorAction SilentlyContinue

    if (Get-Command ffmpeg -ErrorAction SilentlyContinue) {
        $ffArgs = @('-y', '-loglevel', 'error')
        if ($Referer) { $ffArgs += @('-headers', "Referer: $Referer`r`n") }
        $ffArgs += @('-i', $Url, '-c', 'copy', $stage)
        $global:LASTEXITCODE = 0
        & ffmpeg @ffArgs 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0 -and (Test-VicineStagedFile $stage)) {
            try { Move-Item -LiteralPath $stage -Destination $target -Force -ErrorAction Stop } catch { return 1 }
            return 0
        }
    }
    Remove-Item -LiteralPath $stage -Force -ErrorAction SilentlyContinue

    $curlArgs = @('-fL', '--speed-time', '60', '--speed-limit', '1024', '--output', $stage)
    if ($Referer) { $curlArgs += @('-e', $Referer) }
    $curlArgs += $Url
    $global:LASTEXITCODE = 0
    & curl @curlArgs 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0 -and (Test-VicineStagedFile $stage)) {
        try { Move-Item -LiteralPath $stage -Destination $target -Force -ErrorAction Stop } catch { return 1 }
        return 0
    }
    Remove-Item -LiteralPath $stage -Force -ErrorAction SilentlyContinue
    return 1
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

function Get-VicineCatalog {
    param(
        [Parameter(Mandatory)][ValidateSet('trending', 'recent', 'browse')][string]$Kind,
        [string]$Filter = '',
        [int]$Page = 1,
        [int]$Limit = 1000
    )
    if ($Kind -eq 'browse') {
        $uri = if ($Filter) { '{0}/hapi/browse?{1}&page={2}' -f $script:HicineBase, $Filter, $Page } else { '{0}/hapi/browse?page={1}' -f $script:HicineBase, $Page }
    } else {
        $uri = '{0}/hapi/home' -f $script:HicineBase
    }
    $response = Invoke-VicineRequest -Uri $uri -TimeoutSec 12
    if ($response.Code -ne 200) { return New-VicineResult 1 @() }
    $key = switch ($Kind) { 'trending' { 'trending' } 'recent' { 'newEps' } default { 'items' } }
    $rows = @($response.Json.$key)
    if ($Kind -eq 'trending' -and $Filter) {
        $rows = @($rows | Where-Object { [string]$_.kind -ceq $Filter -or [string]$_.contentType -ceq $Filter })
    }
    if ($rows.Count -eq 0) { return New-VicineResult 1 @() }
    $items = @($rows | ForEach-Object {
        $type = if ($_.kind) { [string]$_.kind } else { [string]$_.contentType }
        if ($Kind -eq 'browse' -and $Filter -match '(^|&)type=anime(&|$)') { $type = 'anime' }
        [pscustomobject]@{
            Title  = [string]$_.title
            Type   = $type
            Slug   = if ($_.id) { [string]$_.id } else { [string]$_.url_slug }
            Year   = if ($_.year) { [int]$_.year } else { 0 }
            Season = if ($_.season) { [int]$_.season } else { 0 }
            Latest = if ($_.latest) { [int]$_.latest } else { 0 }
        }
    })
    $state = $script:VicineConfig
    if ($Kind -eq 'browse') {
        $items = @($items | Select-Object -First $Limit)
    } elseif (-not $state -or (-not $state.InfoOnly -and -not $state.SelectNth -and -not $state.DownloadAll)) {
        $items = @($items | Select-Object -First 40)
    }
    return New-VicineResult 0 $items
}

function Invoke-VicineProviderChain {
    param(
        [Parameter(Mandatory)][string]$Query,
        [string]$SelectNth,
        [switch]$InfoOnly,
        [switch]$DownloadAll
    )
    $found = Get-VicineHicineResults -Query $Query -Page 1
    if ($found.Code -eq 0) { return $found }
    if (-not $InfoOnly -or $DownloadAll) {
        $backup = Get-VicineAnimeResults -Query $Query -Page 1
        if ($backup.Code -eq 0) {
            foreach ($item in @($backup.Data)) {
                if (-not $item.PSObject.Properties.Name -contains 'Type') {
                    $item | Add-Member -NotePropertyName Type -NotePropertyValue 'anime' -Force
                }
            }
        }
        return $backup
    }
    return $found
}

function Get-VicineQualityGroup {
    param([object[]]$SeasonGroups, [string]$Quality)
    if (-not $SeasonGroups -or $SeasonGroups.Count -eq 0) { return $null }
    $group = $null
    if ($Quality -and $Quality -ne 'best' -and $Quality -ne 'worst') {
        $group = $SeasonGroups | Where-Object { [string]$_.quality -eq $Quality } | Select-Object -First 1
    } elseif ($Quality -eq 'worst') {
        $group = $SeasonGroups | Sort-Object { if ([string]$_.quality -match '(\d+)p') { [int]$Matches[1] } else { 0 } } | Select-Object -First 1
    } else {
        $group = $SeasonGroups | Sort-Object { if ([string]$_.quality -match '(\d+)p') { [int]$Matches[1] } else { 0 } } | Select-Object -Last 1
    }
    if (-not $group) { $group = $SeasonGroups[-1] }
    return $group
}

function Add-VicineItemDetails {
    param([Parameter(Mandatory)]$Item, $Details)
    if ($Details) {
        foreach ($property in @($Details.PSObject.Properties)) {
            if ($Item.PSObject.Properties.Name -notcontains $property.Name) {
                $Item | Add-Member -NotePropertyName $property.Name -NotePropertyValue $property.Value
            }
        }
    }
    return $Item
}

function Invoke-VicineAnimeDownloadAll {
    param(
        [Parameter(Mandatory)]$Item,
        [Parameter(Mandatory)][string]$Directory,
        [string]$Quality = 'best',
        [string]$Episodes = '',
        [int[]]$EpisodeNumbers = @(),
        [string]$HistoryFile = ''
    )
    $found = Get-VicineAnimeEpisodes -Id ([string]$Item.Id)
    if ($found.Code -ne 0) { return [pscustomobject]@{ Downloads = 0; Failed = 1 } }
    $rows = @($found.Data)
    if ($EpisodeNumbers.Count -gt 0) {
        $selected = @($EpisodeNumbers)
    } else {
        $numbers = @($rows | ForEach-Object { [int]$_.Number } | Where-Object { $_ -gt 0 } | Sort-Object -Unique)
        $max = if ($numbers.Count -gt 0) { [int]$numbers[-1] } else { 0 }
        $selection = Get-VicineEpisodeSelection -Range $Episodes -Max $max -Available $numbers
        if ($selection.Code -ne 0) { return [pscustomobject]@{ Downloads = 0; Failed = 1 } }
        $selected = @($selection.Data.Episodes)
    }
    $title = if ($Item.Title) { $Item.Title } else { $Item.title }
    $occurrences = @{}
    $done = 0
    $failed = 0
    $completed = @()
    $failedEpisodes = @()
    foreach ($row in $rows) {
        $number = [int]$row.Number
        $occurrence = 1
        if ($occurrences.ContainsKey($number)) { $occurrence = [int]$occurrences[$number] + 1 }
        $occurrences[$number] = $occurrence
        if ($selected -notcontains $number) { continue }
        $stream = Get-VicineAnimeStream -EpisodeId ([string]$row.Id)
        if ($stream.Code -ne 0) { $failed++; $failedEpisodes += $number; continue }
        $variant = Select-VicineAnimeQuality -Variants $stream.Data -Quality $Quality
        if (-not $variant) { $failed++; $failedEpisodes += $number; continue }
        $name = 'S{0}E{1:00}' -f $occurrence, $number
        $subdirectory = '{0}/season-{1}' -f $title, $occurrence
        $code = Invoke-VicineDownload -Url ([string]$variant.Url) -Name $name -Directory $Directory -Referer $script:AnimeEmbedReferer -Subdirectory $subdirectory
        if ($code -eq 0) {
            $done++
            $completed += [pscustomobject]@{ Season = $occurrence; Episode = $number }
        } else {
            $failed++
            $failedEpisodes += $number
        }
    }
    if ($HistoryFile -and $completed.Count -gt 0) {
        $last = @($completed | Sort-Object Episode | Select-Object -Last 1)[0]
        Save-VicineHistory -Path $HistoryFile -Slug ([string]$Item.Id) -Title $title -Type 'anime' -Season 0 -Episode ([int]$last.Episode)
    }
    return [pscustomobject]@{ Downloads = $done; Failed = $failed; Completed = @($completed); FailedEpisodes = @($failedEpisodes | Sort-Object -Unique) }
}

function Invoke-VicineDownloadAll {
    param(
        [Parameter(Mandatory)]$Item,
        [string]$Directory,
        [string]$Quality = 'best',
        [string]$Episodes = '',
        [string]$HistoryFile = ''
    )
    if (-not $Directory) { $Directory = (Get-VicineConfig).DownloadDir }
    if (-not (Test-Path $Directory)) { New-Item -ItemType Directory -Path $Directory -Force | Out-Null }
    $title = if ($Item.Title) { $Item.Title } else { $Item.title }
    $groups = @($Item.groups | Where-Object { $_ })
    $isAnime = [string]$Item.Type -eq 'anime' -or ($Item.Id -and -not $Item.Slug)
    $done = 0
    $failedEpisodes = @()
    $completed = @()
    if ($groups.Count -gt 0) {
        $seasons = @($groups | ForEach-Object { if ($_.season) { [int]$_.season } else { 1 } } | Sort-Object -Unique)
        foreach ($season in $seasons) {
            $seasonGroups = @($groups | Where-Object { if ($_.season) { [int]$_.season -eq $season } else { $season -eq 1 } })
            $group = Get-VicineQualityGroup -SeasonGroups $seasonGroups -Quality $Quality
            if (-not $group) { continue }
            $isArchiveGroup = (-not $group.k -and $group.zip -and $group.zip[0].k)
            $token = if ($group.k) { [string]$group.k } elseif ($isArchiveGroup) { [string]$group.zip[0].k } else { '' }
            if (-not $token) { continue }
            if ($isArchiveGroup) {
                $stream = Resolve-VicineHicineToken -Token $token -Episode '-'
                if ($stream.Code -ne 0) { $failedEpisodes += 0; continue }
                $code = Invoke-VicineDownload -Url ([string]$stream.Data) -Name ('S{0}E00' -f $season) -Directory $Directory -Subdirectory ('{0}/season-{1}' -f $title, $season)
                if ($code -eq 0) {
                    $done++
                    $completed += [pscustomobject]@{ Season = $season; Episode = 0 }
                } else {
                    $failedEpisodes += 0
                }
                continue
            }
            $found = Get-VicineHicineGroupEpisodes -Token $token
            if ($found.Code -ne 0) { continue }
            $numbers = @($found.Data | ForEach-Object { [int]$_.Episode } | Where-Object { $_ -gt 0 } | Sort-Object -Unique)
            if ($numbers.Count -eq 0) { continue }
            $selection = Get-VicineEpisodeSelection -Range $Episodes -Max ([int]$numbers[-1]) -Available $numbers
            if ($selection.Code -ne 0) { return New-VicineResult 1 ([pscustomobject]@{ Downloads = $done }) }
            foreach ($number in @($selection.Data.Episodes)) {
                $episodeToken = 'hapi:{0}:{1}' -f $token, $number
                $stream = Resolve-VicineHicineToken -Token $episodeToken -Episode ([string]$number)
                if ($stream.Code -ne 0) { $failedEpisodes += $number; continue }
                $name = 'S{0}E{1:00}' -f $season, $number
                $subdirectory = '{0}/season-{1}' -f $title, $season
                $code = Invoke-VicineDownload -Url ([string]$stream.Data) -Name $name -Directory $Directory -Subdirectory $subdirectory
                if ($code -eq 0) {
                    $done++
                    $completed += [pscustomobject]@{ Season = $season; Episode = $number }
                } else {
                    $failedEpisodes += $number
                }
            }
        }
        if ($HistoryFile -and $completed.Count -gt 0) {
            $last = @($completed | Sort-Object Season, Episode | Select-Object -Last 1)[0]
            Save-VicineHistory -Path $HistoryFile -Slug ([string]$Item.Slug) -Title $title -Type 'series' -Season ([int]$last.Season) -Episode ([int]$last.Episode)
        }
        if ($isAnime -and $failedEpisodes.Count -gt 0) {
            $animeItem = $Item
            if (-not $animeItem.Id) {
                $matches = Get-VicineAnimeResults -Query ([string]$title) -Page 1
                if ($matches.Code -eq 0) {
                    $match = @($matches.Data) | Where-Object { [string]$_.Title -ceq [string]$title } | Select-Object -First 1
                    if (-not $match) { $match = @($matches.Data) | Where-Object { [string]$_.Title -like "*$title*" } | Select-Object -First 1 }
                    if ($match) { $animeItem = $match }
                }
            }
            if ($animeItem.Id) {
                $retry = Invoke-VicineAnimeDownloadAll -Item $animeItem -Directory $Directory -Quality $Quality -Episodes $Episodes -EpisodeNumbers @($failedEpisodes)
                $done += $retry.Downloads
                if ($retry.Failed -eq 0) { $failedEpisodes = @() }
            }
        }
        $code = if ($failedEpisodes.Count -gt 0) { 1 } else { 0 }
        return New-VicineResult $code ([pscustomobject]@{ Downloads = $done })
    }
    $links = @($Item.Links | Where-Object { $_ })
    if ($links.Count -gt 0) {
        $link = if ($Quality -and $Quality -ne 'best' -and $Quality -ne 'worst') {
            $links | Where-Object { $_ -like "*$Quality*" } | Select-Object -First 1
        } else {
            $links | Select-Object -Last 1
        }
        if (-not $link) { $link = $links[-1] }
        $token = ([string]$link -split ',', 2)[0].Trim()
        $stream = Resolve-VicineHicineToken -Token $token -Episode '-'
        if ($stream.Code -ne 0) { return New-VicineResult 1 ([pscustomobject]@{ Downloads = 0 }) }
        $code = Invoke-VicineDownload -Url ([string]$stream.Data) -Name ([string]$title) -Directory $Directory
        if ($code -eq 0 -and $HistoryFile) {
            Save-VicineHistory -Path $HistoryFile -Slug ([string]$Item.Slug) -Title $title -Type 'movie' -Season 0 -Episode 0
        }
        return New-VicineResult $code ([pscustomobject]@{ Downloads = if ($code -eq 0) { 1 } else { 0 } })
    }
    if ($isAnime -and $Item.Id) {
        $result = Invoke-VicineAnimeDownloadAll -Item $Item -Directory $Directory -Quality $Quality -Episodes $Episodes -HistoryFile $HistoryFile
        return New-VicineResult $(if ($result.Failed -gt 0) { 1 } else { 0 }) ([pscustomobject]@{ Downloads = $result.Downloads })
    }
    return New-VicineResult 1 ([pscustomobject]@{ Downloads = 0 })
}

function Invoke-VicineSelectedItem {
    param([Parameter(Mandatory)]$Item, [Parameter(Mandatory)]$Config)
    $title = if ($Item.Title) { $Item.Title } else { $Item.title }
    $player = if ($Config.Player) { [string]$Config.Player } else { 'mpv' }
    if ($Config.DownloadAll) {
        $downloadItem = $Item
        if (-not $Item.Id) {
            $details = Get-VicineHicineItem -Slug ([string]$Item.Slug)
            if ($details.Code -ne 0) { return $details.Code }
            $downloadItem = Add-VicineItemDetails -Item $Item -Details $details.Data
        }
        $done = Invoke-VicineDownloadAll -Item $downloadItem -Directory $Config.DownloadDir -Quality $Config.Quality -Episodes $Config.Episodes -HistoryFile $Config.HistoryFile
        return $done.Code
    }
    if ($Config.InfoOnly) {
        if ($Item.Slug -and -not $Item.Id) {
            $details = Get-VicineHicineInfoItem -Item $Item
            if ($details.Code -ne 0) { return $details.Code }
            Format-VicineItemInfo $details.Data | ForEach-Object { Write-Output $_ }
            return 0
        }
        $episodes = @()
        if ($Item.Id -and -not $Item.Slug) {
            $found = Get-VicineAnimeEpisodes -Id ([string]$Item.Id)
            if ($found.Code -eq 0) { $episodes = @($found.Data) }
        }
        Format-VicineItemInfo $Item -Episodes $episodes | ForEach-Object { Write-Output $_ }
        return 0
    }
    if ($Item.Id -and -not $Item.Slug) {
        $found = Get-VicineAnimeEpisodes -Id ([string]$Item.Id)
        if ($found.Code -ne 0) { return $found.Code }
        $rows = @($found.Data)
        $numbers = @($rows | ForEach-Object { [int]$_.Number } | Where-Object { $_ -gt 0 } | Sort-Object -Unique)
        $max = if ($numbers.Count -gt 0) { [int]$numbers[-1] } else { 0 }
        $selection = Get-VicineEpisodeSelection -Range $Config.Episodes -Max $max -Available $numbers
        if ($selection.Code -ne 0) { return $selection.Code }
        $selectedNumbers = @($selection.Data.Episodes)
        $plannedRows = @($rows | Where-Object { $selectedNumbers -contains [int]$_.Number })
        $waitPlay = [bool]$Config.NoDetach -or [bool]$Config.ExitAfterPlay
        if ($plannedRows.Count -gt 1) { $waitPlay = $true }
        $occurrences = @{}
        foreach ($episode in $rows) {
            $number = [int]$episode.Number
            $occurrence = 1
            if ($occurrences.ContainsKey($number)) { $occurrence = [int]$occurrences[$number] + 1 }
            $occurrences[$number] = $occurrence
            if ($selectedNumbers -notcontains $number) { continue }
            $stream = Get-VicineAnimeStream -EpisodeId ([string]$episode.Id)
            if ($stream.Code -ne 0) { return $stream.Code }
            $variant = Select-VicineAnimeQuality -Variants $stream.Data -Quality $Config.Quality
            if (-not $variant) { return 1 }
            if ($player -eq 'download') {
                $code = Invoke-VicineDownload -Url ([string]$variant.Url) -Name ('S{0}E{1:00}' -f $occurrence, $number) -Directory $Config.DownloadDir -Referer $script:AnimeEmbedReferer -Subdirectory ('{0}/season-{1}' -f $title, $occurrence)
            } else {
                $code = Invoke-VicinePlay -Url ([string]$variant.Url) -Name ("{0} - Episode {1}" -f $title, $number) -Referer $script:AnimeEmbedReferer -Player $player -NoDetach $waitPlay -ExitAfterPlay ([bool]$Config.ExitAfterPlay)
            }
            if ($code -ne 0) { return $code }
            if ($Config.HistoryFile) {
                Save-VicineHistory -Path $Config.HistoryFile -Slug ([string]$Item.Id) -Title ([string]$title) -Type 'anime' -Season 0 -Episode $number
            }
        }
        return 0
    }
    $season = 0
    if ($Config.PSObject.Properties.Name -contains 'Season') { $season = [int]$Config.Season }
    if ($season -gt 0 -and $Item.Slug -and -not $Item.Id) {
        $seasonGroups = @($Item.groups | Where-Object { $_ -and [int]$_.season -eq $season })
        if ($seasonGroups.Count -eq 0) { return 1 }
        $group = Get-VicineQualityGroup -SeasonGroups $seasonGroups -Quality $Config.Quality
        if (-not $group -or -not $group.k) { return 1 }
        $token = [string]$group.k
        $found = Get-VicineHicineGroupEpisodes -Token $token
        if ($found.Code -ne 0) { return $found.Code }
        $numbers = @($found.Data | ForEach-Object { [int]$_.Episode } | Where-Object { $_ -gt 0 } | Sort-Object -Unique)
        $selection = Get-VicineEpisodeSelection -Range $Config.Episodes -Max ([int]$numbers[-1]) -Available $numbers
        if ($selection.Code -ne 0) { return $selection.Code }
        $selectedNumbers = @($selection.Data.Episodes)
        $waitPlay = [bool]$Config.NoDetach -or [bool]$Config.ExitAfterPlay
        if ($selectedNumbers.Count -gt 1) { $waitPlay = $true }
        foreach ($number in $selectedNumbers) {
            $episodeToken = 'hapi:{0}:{1}' -f $token, $number
            $stream = Resolve-VicineHicineToken -Token $episodeToken -Episode ([string]$number)
            if ($stream.Code -ne 0) { return $stream.Code }
            $name = 'S{0}E{1:00}' -f $season, $number
            if ($player -eq 'download') {
                $code = Invoke-VicineDownload -Url ([string]$stream.Data) -Name $name -Directory $Config.DownloadDir -Subdirectory ('{0}/season-{1}' -f $title, $season)
            } else {
                $code = Invoke-VicinePlay -Url ([string]$stream.Data) -Name $name -Player $player -NoDetach $waitPlay -ExitAfterPlay ([bool]$Config.ExitAfterPlay)
            }
            if ($code -ne 0) { return $code }
            if ($Config.HistoryFile) {
                Save-VicineHistory -Path $Config.HistoryFile -Slug ([string]$Item.Slug) -Title ([string]$title) -Type 'series' -Season $season -Episode ([int]$number)
            }
        }
        return 0
    }
    $details = Get-VicineHicineItem -Slug ([string]$Item.Slug)
    if ($details.Code -ne 0) { return $details.Code }
    $groups = @($details.Data.groups | Where-Object { $null -eq $_.season })
    $token = if ($Config.Quality -ne 'best' -and $Config.Quality -ne 'worst') {
        ($groups | Where-Object { [string]$_.quality -eq $Config.Quality } | Select-Object -First 1).k
    } else {
        $groups[-1].k
    }
    if (-not $token -and $details.Data.links) {
        $token = ((@($details.Data.links)[-1] -split ',', 2)[0]).Trim()
    }
    if (-not $token) { return 1 }
    $stream = Resolve-VicineHicineToken -Token ([string]$token)
    if ($stream.Code -ne 0) { return $stream.Code }
    if ($player -eq 'download') {
        $code = Invoke-VicineDownload -Url ([string]$stream.Data) -Name ([string]$title) -Directory $Config.DownloadDir
        if ($code -eq 0 -and $Config.HistoryFile) {
            Save-VicineHistory -Path $Config.HistoryFile -Slug ([string]$Item.Slug) -Title ([string]$title) -Type 'movie' -Season 0 -Episode 0
        }
        return $code
    }
    $code = Invoke-VicinePlay -Url ([string]$stream.Data) -Name ([string]$title) -Player $player -NoDetach ([bool]$Config.NoDetach) -ExitAfterPlay ([bool]$Config.ExitAfterPlay)
    if ($code -eq 0 -and $Config.HistoryFile) {
        Save-VicineHistory -Path $Config.HistoryFile -Slug ([string]$Item.Slug) -Title ([string]$title) -Type 'movie' -Season 0 -Episode 0
    }
    return $code
}

function Write-VicineHelp { Write-Host "vicine $script:Version`nUsage: vicine [options] [query]`nOptions: -s -A -t -r -b -q -e -n -c -C -U --uninstall -i -d -D -p -V -h --dub --sub --rofi --dmenu --no-detach --exit-after-play --download-dir --page --limit" }

function Update-VicineScript {
    param([string]$Path = $PSCommandPath)

    $uri = if ($env:VICINE_UPDATE_URL) { $env:VICINE_UPDATE_URL } else { 'https://raw.githubusercontent.com/spaciousejar/vicine-cli/master/vicine.ps1' }
    if ($uri -notmatch '^https://raw\.githubusercontent\.com/spaciousejar/vicine-cli/(.+)$') {
        [Console]::Error.WriteLine("vicine refuses this update source: $uri")
        return 1
    }
    $updatePath = $Matches[1]
    if ($updatePath -like '*..*' -or $updatePath -like '*%*') {
        [Console]::Error.WriteLine("The update path has a dot segment or an encoded segment: $uri")
        return 1
    }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        [Console]::Error.WriteLine("vicine cannot find the installed script: $Path")
        return 1
    }
    $fullPath = [IO.Path]::GetFullPath($Path)
    Write-Host 'Checking for updates.'
    $response = Invoke-VicineRequest -Uri $uri -TimeoutSec 20
    if ($response.Code -ne 200) {
        [Console]::Error.WriteLine("vicine cannot fetch the update: $uri")
        return 1
    }

    $pattern = '(?m)^\$script:Version\s*=\s*''([^'']+)'''
    $currentText = [regex]::Match((Get-Content -LiteralPath $fullPath -Raw), $pattern).Groups[1].Value
    $remoteText = [regex]::Match([string]$response.Content, $pattern).Groups[1].Value
    if (-not $currentText -or -not $remoteText) {
        [Console]::Error.WriteLine('The update response has no version marker.')
        return 1
    }
    try {
        $current = [version]($currentText -replace '[^0-9.]', '')
        $remote = [version]($remoteText -replace '[^0-9.]', '')
    } catch {
        [Console]::Error.WriteLine('A version is not valid in the installed script or the update response.')
        return 1
    }
    if ($remote -eq $current) {
        Write-Host "Already up to date ($currentText)"
        return 0
    }
    if ($remote -lt $current) {
        [Console]::Error.WriteLine("The remote version is not newer. Remote: $remoteText. Local: $currentText.")
        return 1
    }

    $tokens = $null
    $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseInput([string]$response.Content, [ref]$tokens, [ref]$errors)
    if ($errors.Count -gt 0) {
        [Console]::Error.WriteLine('The fetched script has a parse error. vicine did not replace the installed script.')
        return 1
    }

    $tmp = Join-Path (Split-Path -Parent $fullPath) ('.vicine.' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        Set-Content -LiteralPath $tmp -Value ([string]$response.Content) -Encoding UTF8 -ErrorAction Stop
        Move-Item -LiteralPath $tmp -Destination $fullPath -Force -ErrorAction Stop
    } catch {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        [Console]::Error.WriteLine("vicine cannot write the installed script: $fullPath")
        return 1
    }
    Write-Host "Updated: $currentText -> $remoteText"
    return 0
}

function Uninstall-VicineScript {
    param([string]$Path = $PSCommandPath)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        [Console]::Error.WriteLine("vicine cannot find the installed script: $Path")
        return 1
    }
    $fullPath = [IO.Path]::GetFullPath($Path)
    $answer = Read-Host "Remove $fullPath? [y/N]"
    if ($answer -notin @('y', 'Y', 'yes', 'YES')) {
        Write-Warning 'Uninstall cancelled.'
        return 0
    }
    try {
        Remove-Item -LiteralPath $fullPath -Force -ErrorAction Stop
    } catch {
        [Console]::Error.WriteLine("vicine cannot remove the installed script: $fullPath")
        return 1
    }
    Write-Host "Uninstalled $fullPath"
    $cfg = if ($script:VicineConfig) { $script:VicineConfig } else { Get-VicineConfig @() }
    $historyDir = Split-Path -Parent $cfg.HistoryFile
    if (Test-Path -LiteralPath $historyDir -PathType Container) {
        Write-Warning "vicine kept the watch history at $historyDir. Remove that directory if you do not want the history."
    }
    return 0
}

function Invoke-VicineMain {
    param([string[]]$Arguments = @())
    $cfg = Get-VicineConfig $Arguments
    $script:VicineConfig = $cfg
    $catalogFound = $null
    switch ($cfg.SearchMode) {
        'version' { Write-Host $script:Version; return 0 }
        'help' { Write-VicineHelp; return 0 }
        'trending' { $catalogFound = Get-VicineCatalog -Kind 'trending' -Filter $cfg.TrendingType; break }
        'recent' { $catalogFound = Get-VicineCatalog -Kind 'recent'; break }
        'browse' { $catalogFound = Get-VicineCatalog -Kind 'browse' -Filter $cfg.BrowseType -Page $cfg.BrowsePage -Limit $cfg.BrowseLimit; break }
        'continue' {
            $rows = @(Get-VicineHistory -Path $cfg.HistoryFile)
            if ($rows.Count -eq 0) { Write-Warning 'No watch history yet.'; return 0 }
            $items = @($rows | ForEach-Object {
                $marker = if ($_.Type -eq 'series') { ' [S{0}E{1}]' -f $_.Season, $_.Episode } elseif ($_.Type -eq 'anime') { ' [Ep{0}]' -f $_.Episode } else { '' }
                [pscustomobject]@{
                    Title = $_.Title; Type = $_.Type; Slug = $_.Slug
                    Season = $_.Season; Episode = $_.Episode
                    Display = '{0}{1}' -f $_.Title, $marker
                }
            })
            $chosen = Select-VicineItem -Items $items -SelectNth $cfg.SelectNth -Menu $cfg.Menu
            if ($chosen.Code -eq 2) { return 0 }
            if ($chosen.Code -ne 0) { return $chosen.Code }
            return Invoke-VicineContinue -Row $chosen.Data -Config $cfg
        }
        'clear_history' {
            $answer = Read-Host "Delete watch history at $($cfg.HistoryFile)? [y/N]"
            if ($answer -notin @('y', 'Y', 'yes', 'YES')) { Write-Warning 'Cancelled.'; return 0 }
            Clear-VicineHistory -Path $cfg.HistoryFile
            return 0
        }
        'update' { return Update-VicineScript -Path $PSCommandPath }
        'uninstall' { return Uninstall-VicineScript -Path $PSCommandPath }
        'anime' {
            $found = Get-VicineAnimeResults -Query ([string]$cfg.Query) -Page 1
            if ($found.Code -ne 0) { return $found.Code }
            $chosen = Select-VicineItem -Items $found.Data -SelectNth $cfg.SelectNth -Menu $cfg.Menu
            if ($chosen.Code -eq 2) { return 0 }
            if ($chosen.Code -ne 0) { return $chosen.Code }
            return Invoke-VicineSelectedItem -Item $chosen.Data -Config $cfg
        }
        default {
            if (-not $cfg.Query) { throw 'No search query provided.' }
            $found = Invoke-VicineProviderChain -Query $cfg.Query -SelectNth $cfg.SelectNth -InfoOnly:$cfg.InfoOnly -DownloadAll:$cfg.DownloadAll
            if ($found.Code -ne 0) { return $found.Code }
            $chosen = Select-VicineItem -Items $found.Data -SelectNth $cfg.SelectNth -Menu $cfg.Menu
            if ($chosen.Code -eq 2) { return 0 }
            if ($chosen.Code -ne 0) { return $chosen.Code }
            return Invoke-VicineSelectedItem -Item $chosen.Data -Config $cfg
        }
    }
    if ($null -ne $catalogFound) {
        if ($catalogFound.Code -ne 0) { return $catalogFound.Code }
        $chosen = Select-VicineItem -Items $catalogFound.Data -SelectNth $cfg.SelectNth -Menu $cfg.Menu
        if ($chosen.Code -eq 2) { return 0 }
        if ($chosen.Code -ne 0) { return $chosen.Code }
        return Invoke-VicineSelectedItem -Item $chosen.Data -Config $cfg
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    try { exit (Invoke-VicineMain $args) }
    catch { Write-Error $_.Exception.Message; exit 1 }
}
