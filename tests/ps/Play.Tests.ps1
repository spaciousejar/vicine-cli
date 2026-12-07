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
        (Invoke-VicinePlay -Url 'file:///etc/passwd' -Player 'mpv') | Should -Be 1
    }

    It 'plays a movie with the default player and saves history' {
        $global:VicinePlayPlayer = $null
        $global:VicineSavedSlug = $null
        Mock Get-VicineHicineItem {
            New-VicineResult 0 ([pscustomobject]@{ groups = @([pscustomobject]@{ k = 'g1'; season = $null; quality = '720p' }) })
        }
        Mock Resolve-VicineHicineToken { New-VicineResult 0 'https://cdn.example/m.mp4' }
        Mock Invoke-VicinePlay {
            param($Url, $Name, $Referer, $Player, $NoDetach, $ExitAfterPlay)
            $global:VicinePlayPlayer = $Player
            return 0
        }
        Mock Save-VicineHistory { param($Path, $Slug, $Title, $Type, $Season, $Episode) $global:VicineSavedSlug = $Slug }

        $cfg = Get-VicineConfig @('batman')
        $code = Invoke-VicineSelectedItem -Item ([pscustomobject]@{ Title = 'Batman'; Slug = 'batman-1989' }) -Config $cfg
        $code | Should -Be 0
        $global:VicinePlayPlayer | Should -Be 'mpv'
        $global:VicineSavedSlug | Should -Be 'batman-1989'
    }

    It 'downloads anime with -d instead of playing it' {
        $global:VicineAnimeDownloadName = $null
        $global:VicineAnimeSavedSlug = $null
        Mock Get-VicineAnimeEpisodes { New-VicineResult 0 @([pscustomobject]@{ Id = 'e1'; Number = 1 }) }
        Mock Get-VicineAnimeStream { New-VicineResult 0 @([pscustomobject]@{ Quality = '720p'; Url = 'https://cdn.example/a.m3u8' }) }
        Mock Invoke-VicineDownload {
            param($Url, $Name, $Directory, $Referer, $Subdirectory)
            $global:VicineAnimeDownloadName = $Name
            return 0
        }
        Mock Invoke-VicinePlay { throw 'should download, not play' }
        Mock Save-VicineHistory { param($Path, $Slug, $Title, $Type, $Season, $Episode) $global:VicineAnimeSavedSlug = $Slug }

        $cfg = Get-VicineConfig @('-A', '-d', '-e', '1', 'one piece')
        $code = Invoke-VicineSelectedItem -Item ([pscustomobject]@{ Id = 'a1'; Title = 'One Piece' }) -Config $cfg
        $code | Should -Be 0
        $global:VicineAnimeDownloadName | Should -Be 'S1E01'
        $global:VicineAnimeSavedSlug | Should -Be 'a1'
    }

    It 'waits between episodes in a series range' {
        $global:VicineWaits = @()
        Mock Get-VicineHicineGroupEpisodes {
            New-VicineResult 0 @([pscustomobject]@{ Episode = 3 }, [pscustomobject]@{ Episode = 4 })
        }
        Mock Resolve-VicineHicineToken { param($Token, $Episode) New-VicineResult 0 ("https://cdn.example/{0}.mp4" -f $Episode) }
        Mock Invoke-VicinePlay {
            param($Url, $Name, $Referer, $Player, $NoDetach, $ExitAfterPlay)
            $global:VicineWaits += $NoDetach
            return 0
        }
        Mock Save-VicineHistory { param($Path, $Slug, $Title, $Type, $Season, $Episode) }

        $item = [pscustomobject]@{
            Title = 'Show'; Type = 'series'; Slug = 'show-1'
            groups = @([pscustomobject]@{ k = 's2'; season = 2; quality = '720p' })
        }
        $cfg = Get-VicineConfig @('-e', '3-4')
        $cfg | Add-Member -NotePropertyName Season -NotePropertyValue 2
        $code = Invoke-VicineSelectedItem -Item $item -Config $cfg
        $code | Should -Be 0
        ($global:VicineWaits -join ',') | Should -Be 'True,True'
    }

    It 'keeps the referer header for mpv' {
        Mock Start-Process { [pscustomobject]@{ Id = 123; ExitCode = 0 } }
        $code = Invoke-VicinePlay -Url 'https://cdn.example/stream.m3u8' -Referer 'https://zokoanime.video/' -Player 'mpv' -NoDetach $true
        $code | Should -Be 0
        Should -Invoke Start-Process -ParameterFilter {
            $ArgumentList -contains '--http-header-fields=Referer:https://zokoanime.video/'
        }
    }

    It 'passes a media title with spaces as one argument' {
        Mock Start-Process {
            param($ArgumentList)
            $global:LastVicinePlayArgs = $ArgumentList
            [pscustomobject]@{ Id = 123; ExitCode = 0 }
        }
        Invoke-VicinePlay -Url 'https://cdn.example/stream.m3u8' -Name 'My Movie 2026' -Player 'mpv' -NoDetach $true | Out-Null
        $global:LastVicinePlayArgs | Should -Contain '"--force-media-title=My Movie 2026"'
    }
}
