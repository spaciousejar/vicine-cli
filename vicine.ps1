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

function Write-VicineHelp { Write-Host "vicine $script:Version`nUsage: vicine [options] [query]`nOptions: -s -A -t -r -b -q -e -n -c -C -U -i -d -D -p -V -h --dub --sub --rofi --dmenu --no-detach --exit-after-play --download-dir --page --limit" }

function Invoke-VicineMain {
    param([string[]]$Arguments = @())
    $cfg = Get-VicineConfig $Arguments
    $script:VicineConfig = $cfg
    switch ($cfg.SearchMode) {
        'version' { Write-Host $script:Version; return 0 }
        'help' { Write-VicineHelp; return 0 }
        default { throw "Flow for '$($cfg.SearchMode)' is not implemented" }
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    try { exit (Invoke-VicineMain $args) }
    catch { Write-Error $_.Exception.Message; exit 1 }
}
