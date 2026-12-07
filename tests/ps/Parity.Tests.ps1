# tests/ps/Parity.Tests.ps1
BeforeAll {
    . "$PSScriptRoot/Lib.ps1"
}

Describe 'windows parity' {
    It 'rejects a value flag with no value' {
        { Get-VicineConfig @('-q') } | Should -Throw '*Missing value for -q*'
        { Get-VicineConfig @('--download-dir') } | Should -Throw '*Missing value for --download-dir*'
    }

    It 'uses fzf flags and maps the selected row to its item' {
        Mock fzf { '2  B  [movie]' }
        $items = @(
            [pscustomobject]@{ Title = 'A'; Type = 'movie'; Year = 2001 },
            [pscustomobject]@{ Title = 'B'; Type = 'movie'; Year = 2002 }
        )
        $result = Select-VicineItem -Items $items -Menu 'fzf'
        $result.Code | Should -Be 0
        $result.Data.Title | Should -Be 'B'
        Should -Invoke fzf -ParameterFilter {
            $args -contains '--reverse' -and $args -contains '--cycle' -and $args -contains '--prompt'
        }
    }

    It 'uses rofi flags when rofi is selected' {
        Mock rofi { '1  A  [movie]' }
        $items = @([pscustomobject]@{ Title = 'A'; Type = 'movie' }, [pscustomobject]@{ Title = 'B'; Type = 'movie' })
        (Select-VicineItem -Items $items -Menu 'rofi').Data.Title | Should -Be 'A'
        Should -Invoke rofi -ParameterFilter {
            $args -contains '-sort' -and $args -contains '-dmenu' -and $args -contains '-i' -and $args -contains '-p'
        }
    }

    It 'uses dmenu flags when dmenu is selected' {
        function dmenu { $global:LastVicineMenuArgs = $args; '2  B  [movie]' }
        $items = @([pscustomobject]@{ Title = 'A'; Type = 'movie' }, [pscustomobject]@{ Title = 'B'; Type = 'movie' })
        (Select-VicineItem -Items $items -Menu 'dmenu').Data.Title | Should -Be 'B'
        $global:LastVicineMenuArgs | Should -Contain '-l'
        $global:LastVicineMenuArgs | Should -Contain '20'
        $global:LastVicineMenuArgs | Should -Contain '-p'
    }

    It 'falls back to numbered input when the menu program is missing' {
        Mock Read-Host { '2' }
        $items = @([pscustomobject]@{ Title = 'A' }, [pscustomobject]@{ Title = 'B' })
        (Select-VicineItem -Items $items -Menu 'vicine-no-such-menu').Data.Title | Should -Be 'B'
        Should -Invoke Read-Host -ParameterFilter { $Prompt -like '*Select number*' }
    }

    It 'passes the IINA referer as an mpv header field' {
        Mock Start-Process {
            param($ArgumentList)
            $global:LastVicinePlayArgs = $ArgumentList
            [pscustomobject]@{ ExitCode = 0 }
        }
        $code = Invoke-VicinePlay -Url 'https://cdn.example/s.m3u8' -Referer 'https://zokoanime.video/' -Player 'iina' -NoDetach $true
        $code | Should -Be 0
        $global:LastVicinePlayArgs | Should -Contain '--mpv-http-header-fields=Referer:https://zokoanime.video/'
        $global:LastVicinePlayArgs | Should -Not -Contain '--http-referrer=https://zokoanime.video/'
    }

    It 'does not send a referer to other players' {
        Mock Start-Process {
            param($ArgumentList)
            $global:LastVicinePlayArgs = $ArgumentList
            [pscustomobject]@{ ExitCode = 0 }
        }
        Invoke-VicinePlay -Url 'https://cdn.example/s.mp4' -Referer 'https://example.com/' -Player 'vlc' -NoDetach $true | Out-Null
        $global:LastVicinePlayArgs | Should -Not -Contain '--http-referrer=https://example.com/'
        $global:LastVicinePlayArgs | Should -Not -Contain '--mpv-http-header-fields=Referer:https://example.com/'
        $global:LastVicinePlayArgs | Should -Contain 'https://cdn.example/s.mp4'
    }

    It 'falls through from yt-dlp to curl when yt-dlp fails' {
        $dir = Join-Path ([IO.Path]::GetTempPath()) ('vicine-parity-' + [guid]::NewGuid())
        New-Item -ItemType Directory -Path $dir | Out-Null
        Mock Start-Process { [pscustomobject]@{ ExitCode = 1 } }
        Mock ffmpeg { $global:LASTEXITCODE = 1 }
        Mock curl {
            if ($args -contains '-fL') {
                $stage = $args[$args.IndexOf('--output') + 1]
                Set-Content -Path $stage -Value 'stub'
                $global:LASTEXITCODE = 0
                return ''
            }
            $global:LASTEXITCODE = 0
            return '200'
        }
        Invoke-VicineDownload -Url 'https://cdn.example/file.mp4' -Name 'Fallback' -Directory $dir | Should -Be 0
        Test-Path (Join-Path $dir 'Fallback.mp4') | Should -BeTrue
        Should -Invoke curl -ParameterFilter { $args -contains '-fL' }
        Remove-Item -Recurse -Force $dir
    }

    It 'does not attach aria2c to an m3u8 URL' {
        $dir = Join-Path ([IO.Path]::GetTempPath()) ('vicine-parity-' + [guid]::NewGuid())
        New-Item -ItemType Directory -Path $dir | Out-Null
        function aria2c { }
        Mock curl { $global:LASTEXITCODE = 0; return '200' }
        Mock Start-Process {
            param($ArgumentList)
            $global:LastVicineDownloadArgs = $ArgumentList
            $stage = $ArgumentList[1].Trim('"')
            Set-Content -Path $stage -Value 'stub'
            [pscustomobject]@{ ExitCode = 0 }
        }
        Invoke-VicineDownload -Url 'https://cdn.example/list.m3u8' -Name 'Live' -Directory $dir | Should -Be 0
        @($global:LastVicineDownloadArgs | Where-Object { $_ -match '"--downloader"' }).Count | Should -Be 0
        Remove-Item -Recurse -Force $dir
    }

    It 'attaches aria2c to a direct URL when available' {
        $dir = Join-Path ([IO.Path]::GetTempPath()) ('vicine-parity-' + [guid]::NewGuid())
        New-Item -ItemType Directory -Path $dir | Out-Null
        function aria2c { }
        Mock curl { $global:LASTEXITCODE = 0; return '200' }
        Mock Start-Process {
            param($ArgumentList)
            $global:LastVicineDownloadArgs = $ArgumentList
            $stage = $ArgumentList[1].Trim('"')
            Set-Content -Path $stage -Value 'stub'
            [pscustomobject]@{ ExitCode = 0 }
        }
        Invoke-VicineDownload -Url 'https://cdn.example/file.mp4' -Name 'Direct' -Directory $dir | Should -Be 0
        $global:LastVicineDownloadArgs | Should -Contain '"--downloader"'
        $global:LastVicineDownloadArgs | Should -Contain '"aria2c"'
        Remove-Item -Recurse -Force $dir
    }

    It 'resumes a series through the saved season group and episode tokens' {
        $global:VicineContinueTokens = @()
        $global:VicineContinueNames = @()
        Mock Get-VicineHistory {
            @([pscustomobject]@{ Title = 'Show'; Type = 'series'; Slug = 'show-1'; Season = 2; Episode = 3 })
        }
        Mock Get-VicineHicineItem {
            New-VicineResult 0 ([pscustomobject]@{
                groups = @(
                    [pscustomobject]@{ k = 's1'; season = 1; quality = '480p' },
                    [pscustomobject]@{ k = 's2'; season = 2; quality = '720p' }
                )
            })
        }
        Mock Format-VicineItemInfo { @() }
        Mock Get-VicineHicineGroupEpisodes {
            param($Token)
            if ($Token -ne 's2') { return New-VicineResult 1 @() }
            New-VicineResult 0 @(
                [pscustomobject]@{ Episode = 1 },
                [pscustomobject]@{ Episode = 2 },
                [pscustomobject]@{ Episode = 3 },
                [pscustomobject]@{ Episode = 4 }
            )
        }
        Mock Resolve-VicineHicineToken {
            param($Token, $Episode)
            $global:VicineContinueTokens += $Token
            New-VicineResult 0 ("https://cdn.example/{0}.mp4" -f $Episode)
        }
        Mock Invoke-VicinePlay {
            param($Url, $Name)
            $global:VicineContinueNames += $Name
            0
        }
        Invoke-VicineMain @('-c', '-n', '0') | Should -Be 0
        Should -Invoke Get-VicineHicineGroupEpisodes -ParameterFilter { $Token -eq 's2' }
        ($global:VicineContinueTokens -join ',') | Should -Be 'hapi:s2:3,hapi:s2:4'
        ($global:VicineContinueNames -join ',') | Should -Be 'S2E03,S2E04'
    }

    It 'plays saved season episodes through resolved tokens at the requested quality' {
        $global:VicineQualifiedTokens = @()
        $global:VicineQualifiedUrls = @()
        $item = [pscustomobject]@{
            Title = 'Show'; Type = 'series'; Slug = 'show-1'
            groups = @(
                [pscustomobject]@{ k = 's2-720'; season = 2; quality = '720p' },
                [pscustomobject]@{ k = 's2-480'; season = 2; quality = '480p' }
            )
        }
        $cfg = Get-VicineConfig @('-q', '480p', '-e', '3--1')
        $cfg | Add-Member -NotePropertyName Season -NotePropertyValue 2
        Mock Get-VicineHicineGroupEpisodes {
            New-VicineResult 0 @([pscustomobject]@{ Episode = 3 }, [pscustomobject]@{ Episode = 4 })
        }
        Mock Resolve-VicineHicineToken {
            param($Token, $Episode)
            $global:VicineQualifiedTokens += $Token
            New-VicineResult 0 ("https://cdn.example/{0}.mp4" -f $Token.Replace('hapi:s2-480:', ''))
        }
        Mock Invoke-VicinePlay {
            param($Url, $Name)
            $global:VicineQualifiedUrls += $Url
            0
        }
        Mock Save-VicineHistory { param($Path, $Slug, $Title, $Type, $Season, $Episode) }
        Invoke-VicineSelectedItem -Item $item -Config $cfg | Should -Be 0
        Should -Invoke Get-VicineHicineGroupEpisodes -ParameterFilter { $Token -eq 's2-480' }
        ($global:VicineQualifiedTokens -join ',') | Should -Be 'hapi:s2-480:3,hapi:s2-480:4'
        ($global:VicineQualifiedUrls -join ',') | Should -Be 'https://cdn.example/3.mp4,https://cdn.example/4.mp4'
    }

    It 'resumes an anime at the saved episode' {
        $global:VicineContinueCall = $null
        Mock Get-VicineHistory {
            @([pscustomobject]@{ Title = 'Anime'; Type = 'anime'; Slug = 'a1'; Season = 0; Episode = 4 })
        }
        Mock Get-VicineAnimeEpisodes {
            New-VicineResult 0 @(
                [pscustomobject]@{ Id = 'e3'; Number = 3 },
                [pscustomobject]@{ Id = 'e4'; Number = 4 },
                [pscustomobject]@{ Id = 'e5'; Number = 5 }
            )
        }
        Mock Format-VicineItemInfo { @() }
        Mock Invoke-VicineSelectedItem {
            param($Item, $Config)
            $global:VicineContinueCall = [pscustomobject]@{ Item = $Item; Config = $Config }
            return 0
        }
        Invoke-VicineMain @('-c', '-n', '0') | Should -Be 0
        $global:VicineContinueCall.Item.Id | Should -Be 'a1'
        $global:VicineContinueCall.Config.Episodes | Should -Be '4--1'
    }

    It 'starts an anime at the latest episode when the saved one is gone' {
        $global:VicineContinueCall = $null
        Mock Get-VicineHistory {
            @([pscustomobject]@{ Title = 'Anime'; Type = 'anime'; Slug = 'a1'; Season = 0; Episode = 9 })
        }
        Mock Get-VicineAnimeEpisodes {
            New-VicineResult 0 @([pscustomobject]@{ Id = 'e4'; Number = 4 })
        }
        Mock Format-VicineItemInfo { @() }
        Mock Invoke-VicineSelectedItem {
            param($Item, $Config)
            $global:VicineContinueCall = [pscustomobject]@{ Item = $Item; Config = $Config }
            return 0
        }
        Invoke-VicineMain @('-c', '-n', '0') | Should -Be 0
        $global:VicineContinueCall.Config.Episodes | Should -Be '-1'
    }

    It 'resumes a movie without an episode range' {
        $global:VicineContinueCall = $null
        Mock Get-VicineHistory {
            @([pscustomobject]@{ Title = 'Movie'; Type = 'movie'; Slug = 'movie-1'; Season = 0; Episode = 0 })
        }
        Mock Get-VicineHicineItem { New-VicineResult 0 @{} }
        Mock Add-VicineItemDetails { param($Item, $Details) $Item }
        Mock Format-VicineItemInfo { @() }
        Mock Invoke-VicineSelectedItem {
            param($Item, $Config)
            $global:VicineContinueCall = [pscustomobject]@{ Item = $Item; Config = $Config }
            return 0
        }
        Invoke-VicineMain @('-c', '-n', '0') | Should -Be 0
        $global:VicineContinueCall.Item.Slug | Should -Be 'movie-1'
        $global:VicineContinueCall.Config.Episodes | Should -BeNullOrEmpty
    }

    It 'shows info and stops for a continued movie with -i' {
        $global:VicineContinuePlayed = $false
        Mock Get-VicineHistory {
            @([pscustomobject]@{ Title = 'Movie'; Type = 'movie'; Slug = 'movie-1'; Season = 0; Episode = 0 })
        }
        Mock Get-VicineHicineItem { New-VicineResult 0 @{} }
        Mock Add-VicineItemDetails { param($Item, $Details) $Item }
        Mock Format-VicineItemInfo { @() }
        Mock Invoke-VicineSelectedItem { $global:VicineContinuePlayed = $true; return 0 }
        Invoke-VicineMain @('-i', '-c', '-n', '0') | Should -Be 0
        $global:VicineContinuePlayed | Should -BeFalse
    }

    It 'returns success when history is empty' {
        Mock Get-VicineHistory { @() }
        Mock Invoke-VicineSelectedItem { throw 'should not play' }
        Invoke-VicineMain @('-c') | Should -Be 0
        Should -Invoke Get-VicineHistory -Times 1
    }

    It 'returns success when continue selection is cancelled' {
        Mock Get-VicineHistory {
            @([pscustomobject]@{ Title = 'Movie'; Type = 'movie'; Slug = 'movie-1'; Season = 0; Episode = 0 })
        }
        Mock Select-VicineItem { New-VicineResult 2 $null }
        Mock Invoke-VicineSelectedItem { throw 'should not play' }
        Invoke-VicineMain @('-c') | Should -Be 0
    }

    It 'preserves the playback exit code through continue' {
        $row = [pscustomobject]@{
            Title = 'Movie'; Type = 'movie'; Slug = 'movie-1'; Season = 0; Episode = 0
            Display = 'Movie'
        }
        Mock Get-VicineHistory { @($row) }
        Mock Get-VicineHicineItem { New-VicineResult 0 @{} }
        Mock Format-VicineItemInfo { @('Title: Movie', 'Year: 2026') }
        Mock Invoke-VicineSelectedItem { 7 }
        $cfg = Get-VicineConfig @('-c')
        Invoke-VicineContinue -Row $row -Config $cfg | Should -Be 7
        Invoke-VicineMain @('-c', '-n', '0') | Should -Be 7
    }
}
