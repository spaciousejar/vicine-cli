# tests/ps/DownloadAll.Tests.ps1
BeforeAll {
    . "$PSScriptRoot/Lib.ps1"
}

Describe 'download all' {
    It 'downloads every selected hicine episode from a resolved token' {
        $global:Downloads = @()
        Mock Get-VicineHicineGroupEpisodes {
            param($Token)
            New-VicineResult 0 @([pscustomobject]@{ Episode = 1 }, [pscustomobject]@{ Episode = 2 })
        }
        Mock Resolve-VicineHicineToken {
            param($Token, $Episode)
            New-VicineResult 0 ("https://cdn.example/{0}.mp4" -f $Episode)
        }
        Mock Invoke-VicineDownload {
            param($Url, $Name, $Directory, $Referer, $Subdirectory)
            $global:Downloads += [pscustomobject]@{ Url = $Url; Name = $Name; Subdirectory = $Subdirectory }
            return 0
        }

        $item = [pscustomobject]@{
            Title = 'Show'
            Type  = 'series'
            Slug  = 'show-1'
            groups = @([pscustomobject]@{ k = 'g1'; season = 1; quality = '720p'; size = '1G' })
        }

        $result = Invoke-VicineDownloadAll -Item $item -Directory ([IO.Path]::GetTempPath())

        $result.Code | Should -Be 0
        @($global:Downloads).Count | Should -Be 2
        $global:Downloads[0].Url | Should -Be 'https://cdn.example/1.mp4'
        $global:Downloads[0].Name | Should -Be 'S1E01'
        $global:Downloads[0].Subdirectory | Should -Be 'Show/season-1'
    }

    It 'downloads a whole-season archive group as one file' {
        $global:ArchiveDownloads = @()
        Mock Get-VicineHicineGroupEpisodes { throw 'archive group has no episode list' }
        Mock Resolve-VicineHicineToken {
            param($Token, $Episode)
            $Token | Should -Be 'zip1'
            $Episode | Should -Be '-'
            New-VicineResult 0 'https://cdn.example/season.zip'
        }
        Mock Invoke-VicineDownload {
            param($Url, $Name, $Directory, $Referer, $Subdirectory)
            $global:ArchiveDownloads += [pscustomobject]@{ Url = $Url; Name = $Name; Subdirectory = $Subdirectory }
            return 0
        }

        $item = [pscustomobject]@{
            Title = 'Show'
            Type  = 'series'
            Slug  = 'show-1'
            groups = @([pscustomobject]@{ k = $null; season = 1; quality = '720p'; size = '7G'; zip = @([pscustomobject]@{ k = 'zip1' }) })
        }

        $result = Invoke-VicineDownloadAll -Item $item -Directory ([IO.Path]::GetTempPath())
        $result.Code | Should -Be 0
        $result.Data.Downloads | Should -Be 1
        $global:ArchiveDownloads[0].Name | Should -Be 'S1E00'
        $global:ArchiveDownloads[0].Subdirectory | Should -Be 'Show/season-1'
    }

    It 'honors a through-latest episode range' {
        $global:Downloads = @()
        Mock Get-VicineHicineGroupEpisodes {
            New-VicineResult 0 @([pscustomobject]@{ Episode = 1 }, [pscustomobject]@{ Episode = 2 }, [pscustomobject]@{ Episode = 3 }, [pscustomobject]@{ Episode = 4 })
        }
        Mock Resolve-VicineHicineToken {
            param($Token, $Episode)
            New-VicineResult 0 ("https://cdn.example/{0}.mp4" -f $Episode)
        }
        Mock Invoke-VicineDownload {
            param($Url, $Name)
            $global:Downloads += $Name
            return 0
        }

        $item = [pscustomobject]@{
            Title = 'Show'
            Type  = 'series'
            groups = @([pscustomobject]@{ k = 'g1'; season = 1; quality = '720p'; size = '1G' })
        }

        (Invoke-VicineDownloadAll -Item $item -Directory ([IO.Path]::GetTempPath()) -Episodes '2--1').Code | Should -Be 0
        $global:Downloads | Should -Be @('S1E02', 'S1E03', 'S1E04')
    }

    It 'selects the requested quality when a group offers several' {
        $global:LastVicineDownloadUrl = ''
        Mock Get-VicineHicineGroupEpisodes {
            New-VicineResult 0 @([pscustomobject]@{ Episode = 1 })
        }
        Mock Resolve-VicineHicineToken {
            param($Token, $Episode)
            if ($Token -like 'hapi:g480:*') { return New-VicineResult 0 'https://cdn.example/480.mp4' }
            return New-VicineResult 0 'https://cdn.example/720.mp4'
        }
        Mock Invoke-VicineDownload {
            param($Url)
            $global:LastVicineDownloadUrl = $Url
            return 0
        }

        $item = [pscustomobject]@{
            Title = 'Show'
            Type  = 'series'
            groups = @(
                [pscustomobject]@{ k = 'g480'; season = 1; quality = '480p'; size = '400M' },
                [pscustomobject]@{ k = 'g720'; season = 1; quality = '720p'; size = '1G' }
            )
        }

        (Invoke-VicineDownloadAll -Item $item -Directory ([IO.Path]::GetTempPath()) -Quality '480p').Code | Should -Be 0
        $global:LastVicineDownloadUrl | Should -Be 'https://cdn.example/480.mp4'
    }

    It 'downloads a movie from its resolved token' {
        $global:LastVicineMovieUrl = ''
        Mock Resolve-VicineHicineToken {
            param($Token, $Episode)
            $Episode | Should -Be '-'
            return New-VicineResult 0 'https://cdn.example/movie.mp4'
        }
        Mock Invoke-VicineDownload {
            param($Url, $Name)
            $global:LastVicineMovieUrl = $Url
            return 0
        }

        $item = [pscustomobject]@{
            Title = 'Movie'
            Type  = 'movie'
            Slug  = 'movie-1'
            Links = @('hapi:g1:-,720p,1G')
        }

        (Invoke-VicineDownloadAll -Item $item -Directory ([IO.Path]::GetTempPath())).Code | Should -Be 0
        $global:LastVicineMovieUrl | Should -Be 'https://cdn.example/movie.mp4'
    }

    It 'downloads anime episodes with the zoko referer and split-cour folders' {
        $global:AnimeDownloads = @()
        Mock Get-VicineAnimeEpisodes {
            New-VicineResult 0 @([pscustomobject]@{ Id = '11'; Number = 1 }, [pscustomobject]@{ Id = '12'; Number = 1 }, [pscustomobject]@{ Id = '22'; Number = 2 })
        }
        Mock Get-VicineAnimeStream {
            New-VicineResult 0 @([pscustomobject]@{ Quality = '720p'; Url = 'https://cdn.example/anime.m3u8' })
        }
        Mock Invoke-VicineDownload {
            param($Url, $Name, $Directory, $Referer, $Subdirectory)
            $global:AnimeDownloads += [pscustomobject]@{ Referer = $Referer; Subdirectory = $Subdirectory }
            return 0
        }

        $item = [pscustomobject]@{ Id = 'a1'; Title = 'Anime'; Type = 'anime' }
        $result = Invoke-VicineDownloadAll -Item $item -Directory ([IO.Path]::GetTempPath())

        $result.Code | Should -Be 0
        @($global:AnimeDownloads).Count | Should -Be 3
        $global:AnimeDownloads[0].Subdirectory | Should -Be 'Anime/season-1'
        $global:AnimeDownloads[1].Subdirectory | Should -Be 'Anime/season-2'
        $global:AnimeDownloads[2].Subdirectory | Should -Be 'Anime/season-1'
        $global:AnimeDownloads[0].Referer | Should -Be 'https://zokoanime.video/'
    }

    It 'retries missing hicine anime episodes through the anime provider' {
        $global:AnimeFallbackCount = 0
        Mock Get-VicineHicineGroupEpisodes {
            New-VicineResult 0 @([pscustomobject]@{ Episode = 1 })
        }
        Mock Resolve-VicineHicineToken {
            New-VicineResult 0 'https://cdn.example/dead.mp4'
        }
        Mock Get-VicineAnimeResults {
            New-VicineResult 0 @([pscustomobject]@{ Id = 'a1'; Title = 'Anime' })
        }
        Mock Get-VicineAnimeEpisodes {
            New-VicineResult 0 @([pscustomobject]@{ Id = '11'; Number = 1 })
        }
        Mock Get-VicineAnimeStream {
            New-VicineResult 0 @([pscustomobject]@{ Quality = '720p'; Url = 'https://cdn.example/anime.m3u8' })
        }
        Mock Invoke-VicineDownload {
            param($Url, $Name, $Directory, $Referer)
            if ($Referer -eq 'https://zokoanime.video/') { $global:AnimeFallbackCount++ }
            if (-not $Referer) { return 1 }
            return 0
        }

        $item = [pscustomobject]@{
            Title = 'Anime'
            Type  = 'anime'
            Slug  = 'anime-1'
            groups = @([pscustomobject]@{ k = 'g1'; season = 1; quality = '720p'; size = '1G' })
        }

        (Invoke-VicineDownloadAll -Item $item -Directory ([IO.Path]::GetTempPath())).Code | Should -Be 0
        $global:AnimeFallbackCount | Should -Be 1
    }

    It 'keeps a relative download subdirectory separate from the file name' {
        $dir = Join-Path ([IO.Path]::GetTempPath()) ('vicine-test-' + [guid]::NewGuid())
        New-Item -ItemType Directory -Path $dir | Out-Null
        Mock Start-Process {
            param($ArgumentList)
            $global:LastVicineDownloadArgs = $ArgumentList
            $stage = $ArgumentList[1].Trim('"')
            $parent = Split-Path $stage -Parent
            if (-not (Test-Path $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
            Set-Content -Path $stage -Value 'stub'
            [pscustomobject]@{ ExitCode = 0 }
        }

        Invoke-VicineDownload -Url 'https://cdn.example/file.mp4' -Name 'S1E01' -Directory $dir -Subdirectory 'My Show/season-1' | Should -Be 0
        Test-Path (Join-Path $dir 'My_Show/season-1/S1E01.mp4') | Should -BeTrue
        @($global:LastVicineDownloadArgs | Where-Object { $_ -notmatch '^".*"$' }).Count | Should -Be 0
        Remove-Item -Recurse -Force $dir
    }

    It 'returns failure when the staged file cannot be moved' {
        $dir = Join-Path ([IO.Path]::GetTempPath()) ('vicine-test-' + [guid]::NewGuid())
        New-Item -ItemType Directory -Path $dir | Out-Null
        Mock Start-Process {
            param($ArgumentList)
            Set-Content -Path $ArgumentList[1].Trim('"') -Value 'stub'
            [pscustomobject]@{ ExitCode = 0 }
        }
        Mock Move-Item { throw 'access denied' }

        Invoke-VicineDownload -Url 'https://cdn.example/file.mp4' -Name 'S1E01' -Directory $dir | Should -Be 1
        Remove-Item -Recurse -Force $dir
    }

    It 'keeps sparse hicine episode numbers and skips missing ones' {
        $global:SparseDownloads = @()
        Mock Get-VicineHicineGroupEpisodes {
            New-VicineResult 0 @([pscustomobject]@{ Episode = 2 }, [pscustomobject]@{ Episode = 4 }, [pscustomobject]@{ Episode = 6 })
        }
        Mock Resolve-VicineHicineToken {
            param($Token, $Episode)
            New-VicineResult 0 ("https://cdn.example/{0}.mp4" -f $Episode)
        }
        Mock Invoke-VicineDownload {
            param($Name)
            $global:SparseDownloads += $Name
            return 0
        }
        $item = [pscustomobject]@{
            Title = 'Show'
            Type = 'series'
            Slug = 'show-1'
            groups = @([pscustomobject]@{ k = 'g1'; season = 1; quality = '720p'; size = '1G' })
        }

        (Invoke-VicineDownloadAll -Item $item -Directory ([IO.Path]::GetTempPath())).Code | Should -Be 0
        $global:SparseDownloads | Should -Be @('S1E02', 'S1E04', 'S1E06')

        $global:SparseDownloads = @()
        (Invoke-VicineDownloadAll -Item $item -Directory ([IO.Path]::GetTempPath()) -Episodes '3').Code | Should -Be 0
        @($global:SparseDownloads).Count | Should -Be 0
    }

    It 'writes series history at the highest successful season and episode' {
        $global:VicineHistoryCall = $null
        Mock Get-VicineHicineGroupEpisodes {
            param($Token)
            if ($Token -eq 'g1') { return New-VicineResult 0 @([pscustomobject]@{ Episode = 1 }, [pscustomobject]@{ Episode = 2 }) }
            New-VicineResult 0 @([pscustomobject]@{ Episode = 3 }, [pscustomobject]@{ Episode = 4 })
        }
        Mock Resolve-VicineHicineToken {
            param($Token, $Episode)
            New-VicineResult 0 ("https://cdn.example/{0}.mp4" -f $Episode)
        }
        Mock Invoke-VicineDownload { return 0 }
        Mock Save-VicineHistory {
            param($Path, $Slug, $Title, $Type, $Season, $Episode)
            $global:VicineHistoryCall = [pscustomobject]@{ Path = $Path; Slug = $Slug; Type = $Type; Season = $Season; Episode = $Episode }
        }
        $item = [pscustomobject]@{
            Title = 'Show'
            Type = 'series'
            Slug = 'show-1'
            groups = @(
                [pscustomobject]@{ k = 'g1'; season = 1; quality = '720p'; size = '1G' },
                [pscustomobject]@{ k = 'g2'; season = 2; quality = '720p'; size = '1G' }
            )
        }

        (Invoke-VicineDownloadAll -Item $item -Directory ([IO.Path]::GetTempPath()) -HistoryFile 'C:\tmp\history').Code | Should -Be 0
        $global:VicineHistoryCall.Path | Should -Be 'C:\tmp\history'
        $global:VicineHistoryCall.Slug | Should -Be 'show-1'
        $global:VicineHistoryCall.Type | Should -Be 'series'
        $global:VicineHistoryCall.Season | Should -Be 2
        $global:VicineHistoryCall.Episode | Should -Be 4
    }

    It 'writes movie history after a successful download' {
        $global:VicineHistoryCall = $null
        Mock Resolve-VicineHicineToken { New-VicineResult 0 'https://cdn.example/movie.mp4' }
        Mock Invoke-VicineDownload { return 0 }
        Mock Save-VicineHistory {
            param($Path, $Slug, $Title, $Type, $Season, $Episode)
            $global:VicineHistoryCall = [pscustomobject]@{ Type = $Type; Season = $Season; Episode = $Episode }
        }
        $item = [pscustomobject]@{
            Title = 'Movie'
            Type = 'movie'
            Slug = 'movie-1'
            Links = @('hapi:g1:-,720p,1G')
        }

        (Invoke-VicineDownloadAll -Item $item -Directory ([IO.Path]::GetTempPath()) -HistoryFile 'C:\tmp\history').Code | Should -Be 0
        $global:VicineHistoryCall.Type | Should -Be 'movie'
        $global:VicineHistoryCall.Season | Should -Be 0
        $global:VicineHistoryCall.Episode | Should -Be 0
    }

    It 'writes anime batch history at the highest successful episode' {
        $global:VicineHistoryCall = $null
        Mock Get-VicineAnimeEpisodes {
            New-VicineResult 0 @([pscustomobject]@{ Id = '11'; Number = 2 }, [pscustomobject]@{ Id = '12'; Number = 2 })
        }
        Mock Get-VicineAnimeStream {
            New-VicineResult 0 @([pscustomobject]@{ Quality = '720p'; Url = 'https://cdn.example/anime.m3u8' })
        }
        Mock Invoke-VicineDownload { return 0 }
        Mock Save-VicineHistory {
            param($Path, $Slug, $Title, $Type, $Season, $Episode)
            $global:VicineHistoryCall = [pscustomobject]@{ Slug = $Slug; Type = $Type; Season = $Season; Episode = $Episode }
        }

        $item = [pscustomobject]@{ Id = 'a1'; Title = 'Anime'; Type = 'anime' }
        (Invoke-VicineDownloadAll -Item $item -Directory ([IO.Path]::GetTempPath()) -HistoryFile 'C:\tmp\history').Code | Should -Be 0
        $global:VicineHistoryCall.Slug | Should -Be 'a1'
        $global:VicineHistoryCall.Type | Should -Be 'anime'
        $global:VicineHistoryCall.Season | Should -Be 0
        $global:VicineHistoryCall.Episode | Should -Be 2
    }
}
