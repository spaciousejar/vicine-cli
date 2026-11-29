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

    It 'parses hianime watch links and decodes title entities' {
        Mock Invoke-VicineRequest {
            [pscustomobject]@{
                Code = 200
                Content = '<a href="/watch/one-piece-1" title="One Piece &#x27;TV&#x27; &amp; more" data-id="1234">One Piece</a>'
                Json = $null
            }
        }
        $rows = Get-VicineAnimeResults 'one piece'
        $rows.Data[0].Id | Should -Be '1234'
        $rows.Data[0].Title | Should -Be "One Piece 'TV' & more"
    }

    It 'parses episode ids and numbers from the JSON html field' {
        $script:LastAnimeUri = ''
        Mock Invoke-VicineRequest {
            param([string]$Uri, [int]$TimeoutSec)
            $script:LastAnimeUri = $Uri
            [pscustomobject]@{
                Code = 200
                Content = ''
                Json = [pscustomobject]@{
                    html = '<a data-number="2" data-id="22"></a> <a data-number="2" data-id="22"></a> <a data-number="1" data-id="11"></a>'
                }
            }
        }
        $episodes = Get-VicineAnimeEpisodes 'show-1-abc'
        $script:LastAnimeUri | Should -Match '/api/theme/episode/list/abc$'
        @($episodes.Data).Count | Should -Be 2
        $episodes.Data[0].Number | Should -Be 2
        $episodes.Data[0].Id | Should -Be '22'
    }

    It 'decodes the zoko payload and returns m3u8 variants best first' {
        $blob = 'FFYSGRYPX08KERBdBQtAWwkHBgNUCA8HAUlYUxoOG0QYTBYZBxdKQEVEV0sVBB5IC1ADBwcPCw=='
        $master = "https://hls.1embed.buzz/master.m3u8`n#EXT-X-STREAM-INF:BANDWIDTH=1000,RESOLUTION=1280x720`n720/index.m3u8`n#EXT-X-STREAM-INF:BANDWIDTH=2000,RESOLUTION=1920x1080`n1080/index.m3u8"
        Mock Invoke-VicineRequest {
            param([string]$Uri, [hashtable]$Headers, [int]$TimeoutSec)
            if ($Uri -like '*episode/servers*') {
                return [pscustomobject]@{
                    Code = 200
                    Content = ('<div class="server-item" data-type="dub" data-server-name="ZokoAnime" data-hash="{0}"></div>' -f [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('https://embed.example/e')))
                    Json = $null
                }
            }
            if ($Uri -eq 'https://embed.example/e') {
                return [pscustomobject]@{ Code = 200; Content = ('window.__P="{0}"' -f $blob); Json = $null }
            }
            return [pscustomobject]@{ Code = 200; Content = $master; Json = $null }
        }
        $variants = Get-VicineAnimeStream '42' -Mode 'dub'
        @($variants.Data).Count | Should -Be 2
        $variants.Data[0].Quality | Should -Be '1080p'
        $variants.Data[0].Url | Should -Be 'https://hls.1embed.buzz/1080/index.m3u8'
        (Select-VicineAnimeQuality -Variants $variants.Data -Quality 'worst').Quality | Should -Be '720p'
        (Select-VicineAnimeQuality -Variants $variants.Data -Quality '480p').Quality | Should -Be '1080p'
    }

    It 'fails when the requested mode has no matching zoko server' {
        $blob = 'FFYSGRYPX08KERBdBQtAWwkHBgNUCA8HAUlYUxoOG0QYTBYZBxdKQEVEV0sVBB5IC1ADBwcPCw=='
        $master = "https://hls.example/master.m3u8`n#EXT-X-STREAM-INF:RESOLUTION=1280x720`n720/index.m3u8"
        Mock Invoke-VicineRequest {
            param([string]$Uri, [hashtable]$Headers, [int]$TimeoutSec)
            if ($Uri -like '*episode/servers*') {
                return [pscustomobject]@{
                    Code = 200
                    Content = ('<div class="server-item" data-type="sub" data-server-name="ZokoAnime" data-hash="{0}"></div>' -f [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('https://embed.example/sub')))
                    Json = $null
                }
            }
            if ($Uri -eq 'https://embed.example/sub') {
                return [pscustomobject]@{ Code = 200; Content = ('window.__P="{0}"' -f $blob); Json = $null }
            }
            return [pscustomobject]@{ Code = 200; Content = $master; Json = $null }
        }
        $result = Get-VicineAnimeStream '42' -Mode 'dub'
        $result.Code | Should -Be 1
        @($result.Data).Count | Should -Be 0
    }
}
