# tests/ps/Catalog.Tests.ps1
BeforeAll {
    . "$PSScriptRoot/Lib.ps1"
}

Describe 'catalog flows' {
    It 'maps trending rows from the home payload' {
        Mock Invoke-VicineRequest {
            param([string]$Uri)
            $global:LastVicineUri = $Uri
            [pscustomobject]@{
                Code = 200
                Content = '{"trending":[{"id":"show-1","title":"Show One","kind":"series","year":2026,"season":2,"latest":14}]}'
                Json = [pscustomobject]@{
                    trending = @([pscustomobject]@{
                        id = 'show-1'
                        title = 'Show One'
                        kind = 'series'
                        year = 2026
                        season = 2
                        latest = 14
                    })
                }
            }
        }

        $result = Get-VicineCatalog -Kind 'trending'

        $global:LastVicineUri | Should -Be 'https://hicine.biz/hapi/home'
        $result.Code | Should -Be 0
        @($result.Data).Count | Should -Be 1
        $result.Data[0].Title | Should -Be 'Show One'
        $result.Data[0].Type | Should -Be 'series'
        $result.Data[0].Slug | Should -Be 'show-1'
        $result.Data[0].Season | Should -Be 2
        $result.Data[0].Latest | Should -Be 14
    }

    It 'filters trending rows by type' {
        Mock Invoke-VicineRequest {
            [pscustomobject]@{
                Code = 200
                Content = '{"trending":[]}'
                Json = [pscustomobject]@{
                    trending = @(
                        [pscustomobject]@{ id = 'm1'; title = 'Movie'; kind = 'movie' },
                        [pscustomobject]@{ id = 's1'; title = 'Show'; kind = 'series' }
                    )
                }
            }
        }

        $result = Get-VicineCatalog -Kind 'trending' -Filter 'movie'

        @($result.Data).Count | Should -Be 1
        $result.Data[0].Slug | Should -Be 'm1'
    }

    It 'maps recent rows from the newEps key' {
        Mock Invoke-VicineRequest {
            [pscustomobject]@{
                Code = 200
                Content = '{"newEps":[]}'
                Json = [pscustomobject]@{
                    newEps = @([pscustomobject]@{ id = 'movie-1'; title = 'Movie One'; kind = 'movie' })
                }
            }
        }

        $result = Get-VicineCatalog -Kind 'recent'

        $result.Code | Should -Be 0
        $result.Data[0].Slug | Should -Be 'movie-1'
        $result.Data[0].Type | Should -Be 'movie'
    }

    It 'fetches browse rows from the browse endpoint' {
        Mock Invoke-VicineRequest {
            param([string]$Uri)
            $global:LastVicineUri = $Uri
            [pscustomobject]@{
                Code = 200
                Content = '{"items":[{"id":"a","title":"A","kind":"series"},{"id":"b","title":"B","kind":"movie"}]}'
                Json = [pscustomobject]@{
                    items = @(
                        [pscustomobject]@{ id = 'a'; title = 'A'; kind = 'series' },
                        [pscustomobject]@{ id = 'b'; title = 'B'; kind = 'movie' }
                    )
                }
            }
        }

        $result = Get-VicineCatalog -Kind 'browse' -Filter 'type=movie&industry=hollywood' -Page 3 -Limit 1

        $global:LastVicineUri | Should -Be 'https://hicine.biz/hapi/browse?type=movie&industry=hollywood&page=3'
        @($result.Data).Count | Should -Be 1
        $result.Data[0].Slug | Should -Be 'a'
    }

    It 'stamps the anime type for the anime collection' {
        Mock Invoke-VicineRequest {
            [pscustomobject]@{
                Code = 200
                Content = '{"items":[{"id":"a1","title":"Anime One","kind":"series"}]}'
                Json = [pscustomobject]@{
                    items = @([pscustomobject]@{ id = 'a1'; title = 'Anime One'; kind = 'series' })
                }
            }
        }

        $result = Get-VicineCatalog -Kind 'browse' -Filter 'type=anime'

        $result.Data[0].Type | Should -Be 'anime'
    }

    It 'falls back to anime on a hicine miss' {
        Mock Get-VicineHicineResults { New-VicineResult 1 @() }
        Mock Get-VicineAnimeResults {
            New-VicineResult 0 @([pscustomobject]@{ Id = 'a'; Title = 'A' })
        }

        $result = Invoke-VicineProviderChain -Query 'anime title'

        $result.Code | Should -Be 0
        $result.Data[0].Id | Should -Be 'a'
    }

    It 'does not fall back for info only' {
        Mock Get-VicineHicineResults { New-VicineResult 1 @() }
        Mock Get-VicineAnimeResults { New-VicineResult 0 @() }

        $result = Invoke-VicineProviderChain -Query 'anime title' -InfoOnly

        $result.Code | Should -Be 1
        Should -Invoke Get-VicineAnimeResults -Times 0
    }

    It 'falls back for download all even when info only is set' {
        Mock Get-VicineHicineResults { New-VicineResult 1 @() }
        Mock Get-VicineAnimeResults {
            New-VicineResult 0 @([pscustomobject]@{ Id = 'a'; Title = 'A' })
        }

        $result = Invoke-VicineProviderChain -Query 'anime title' -InfoOnly -DownloadAll

        $result.Data[0].Id | Should -Be 'a'
    }

    It 'keeps a hicine hit without calling the anime provider' {
        Mock Get-VicineHicineResults {
            New-VicineResult 0 @([pscustomobject]@{ Title = 'Movie'; Type = 'movie'; Slug = 'movie-1' })
        }
        Mock Get-VicineAnimeResults { New-VicineResult 0 @() }

        $result = Invoke-VicineProviderChain -Query 'movie'

        $result.Data[0].Slug | Should -Be 'movie-1'
        Should -Invoke Get-VicineAnimeResults -Times 0
    }

    It 'does not fall back after the user cancels selection' {
        Mock Get-VicineHicineResults {
            New-VicineResult 0 @([pscustomobject]@{ Title = 'Movie'; Type = 'movie'; Slug = 'movie-1' })
        }
        Mock Select-VicineItem { New-VicineResult 2 $null }
        Mock Get-VicineAnimeResults { New-VicineResult 0 @() }

        Invoke-VicineMain @('movie') | Should -Be 0

        Should -Invoke Get-VicineAnimeResults -Times 0
    }

    It 'keeps anime mode when download all is combined with -A' {
        $cfg = Get-VicineConfig @('-D', '-A', 'naruto')
        $cfg.SearchMode | Should -Be 'anime'
        $cfg.DownloadAll | Should -BeTrue
        $cfg.InfoOnly | Should -BeTrue

        $cfg = Get-VicineConfig @('-A', '-D', 'naruto')
        $cfg.SearchMode | Should -Be 'anime'
    }

    It 'routes anime download all through the anime provider' {
        Mock Get-VicineAnimeResults {
            New-VicineResult 0 @([pscustomobject]@{ Id = 'a1'; Title = 'Anime' })
        }
        Mock Get-VicineHicineResults { New-VicineResult 1 @() }
        Mock Select-VicineItem {
            param([object[]]$Items)
            New-VicineResult 0 $Items[0]
        }
        Mock Invoke-VicineDownloadAll {
            param($Item)
            $global:LastVicineDownloadItem = $Item
            New-VicineResult 0 ([pscustomobject]@{ Downloads = 1 })
        }

        Invoke-VicineMain @('-D', '-A', 'naruto') | Should -Be 0

        $global:LastVicineDownloadItem.Id | Should -Be 'a1'
        Should -Invoke Get-VicineHicineResults -Times 0
    }

    It 'downloads all from a catalog arm' {
        Mock Get-VicineCatalog {
            New-VicineResult 0 @([pscustomobject]@{ Title = 'Show'; Type = 'series'; Slug = 'show-1' })
        }
        Mock Select-VicineItem {
            param([object[]]$Items)
            New-VicineResult 0 $Items[0]
        }
        Mock Get-VicineHicineItem {
            New-VicineResult 0 ([pscustomobject]@{ groups = @([pscustomobject]@{ k = 'g1'; quality = '720p'; size = '1G' }) })
        }
        Mock Invoke-VicineDownloadAll {
            param($Item)
            $global:LastVicineCatalogDownload = $Item
            New-VicineResult 0 ([pscustomobject]@{ Downloads = 2 })
        }

        Invoke-VicineMain @('-D', '-t') | Should -Be 0

        $global:LastVicineCatalogDownload.Slug | Should -Be 'show-1'
        Should -Invoke Get-VicineCatalog -Times 1
    }

    It 'plays a resolved hicine stream URL' {
        Mock Get-VicineHicineResults {
            New-VicineResult 0 @([pscustomobject]@{ Title = 'Movie'; Type = 'movie'; Slug = 'movie-1' })
        }
        Mock Select-VicineItem {
            param([object[]]$Items)
            New-VicineResult 0 $Items[0]
        }
        Mock Get-VicineHicineItem {
            New-VicineResult 0 ([pscustomobject]@{
                groups = @([pscustomobject]@{ k = 'g1'; quality = '720p'; size = '1G'; season = $null })
            })
        }
        Mock Resolve-VicineHicineToken {
            New-VicineResult 0 'https://cdn.example/movie.mp4'
        }
        Mock Invoke-VicinePlay {
            param($Url)
            $global:LastVicinePlayUrl = $Url
            return 0
        }

        Invoke-VicineMain @('movie') | Should -Be 0

        $global:LastVicinePlayUrl | Should -Be 'https://cdn.example/movie.mp4'
    }

    It 'prints rich hicine info for an item' {
        Mock Get-VicineHicineItem {
            New-VicineResult 0 ([pscustomobject]@{
                links = @('https://cdn.example/file.mp4,720p,1.2G')
                season_1 = "Episode 1 : hapi:g1:1,720p,1G`nEpisode 3 : hapi:g1:3,720p,1G"
                groups = @()
            })
        }
        $item = [pscustomobject]@{ Title = 'Show'; Type = 'series'; Slug = 'show-1' }
        $cfg = Get-VicineConfig @('-i', 'show')

        $lines = @(Invoke-VicineSelectedItem -Item $item -Config $cfg)

        $lines -contains 'Available: 720p 1.2G' | Should -BeTrue
        $lines -contains 'Season 1 (2 episodes)' | Should -BeTrue
    }

    It 'prints the episode count for anime info' {
        Mock Get-VicineAnimeEpisodes {
            New-VicineResult 0 @(
                [pscustomobject]@{ Id = '1'; Number = 1 },
                [pscustomobject]@{ Id = '2'; Number = 2 },
                [pscustomobject]@{ Id = '3'; Number = 3 }
            )
        }
        $item = [pscustomobject]@{ Id = 'a1'; Title = 'Anime'; Type = 'anime' }
        $cfg = Get-VicineConfig @('-i', 'anime')

        $lines = @(Invoke-VicineSelectedItem -Item $item -Config $cfg)

        $lines -contains 'Episodes: 3' | Should -BeTrue
    }
}
