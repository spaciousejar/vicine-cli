# tests/ps/Hicine.Tests.ps1
BeforeAll {
    . "$PSScriptRoot/Lib.ps1"
}

Describe 'hicine API' {
    It 'maps search items to title, type, and slug' {
        Mock Invoke-VicineRequest {
            [pscustomobject]@{
                Code = 200
                Content = '{"items":[{"id":"batman-1989","title":"Batman","kind":"movie","year":1989}]}'
                Json = [pscustomobject]@{ items = @([pscustomobject]@{ id = 'batman-1989'; title = 'Batman'; kind = 'movie'; year = 1989 }) }
            }
        }
        $result = Get-VicineHicineResults 'batman'
        $result.Code | Should -Be 0
        $result.Data[0].Title | Should -Be 'Batman'
        $result.Data[0].Type | Should -Be 'movie'
        $result.Data[0].Slug | Should -Be 'batman-1989'
        $result.Data[0].Year | Should -Be 1989
    }

    It 'rejects unrelated search results' {
        Mock Invoke-VicineRequest {
            [pscustomobject]@{
                Code = 200
                Content = '{"items":[{"id":"tangled","title":"Tangled","kind":"movie"}]}'
                Json = [pscustomobject]@{ items = @([pscustomobject]@{ id = 'tangled'; title = 'Tangled'; kind = 'movie' }) }
            }
        }
        (Get-VicineHicineResults 'zzzznotareal').Code | Should -Be 1
    }

    It 'resolves a token through live dl options across hosts' {
        Mock Invoke-VicineRequest {
            param($Uri, $Headers, $TimeoutSec, $Method)
            if ($Uri -like '*/hapi/g?k=grp*') {
                return [pscustomobject]@{
                    Code = 200; Content = ''
                    Json = [pscustomobject]@{ items = @([pscustomobject]@{
                        ep = 1
                        hosts = @(
                            [pscustomobject]@{ id = 'gdirect'; k = 'host1' },
                            [pscustomobject]@{ id = 'vcloud'; k = 'host2' }
                        )
                    }) }
                }
            }
            if ($Uri -like '*/hapi/dl?k=host1*') { return [pscustomobject]@{ Code = 404; Content = ''; Json = $null } }
            if ($Uri -like '*/hapi/dl?k=host2*') {
                return [pscustomobject]@{
                    Code = 200; Content = ''
                    Json = [pscustomobject]@{ options = @(
                        [pscustomobject]@{ kind = 'direct'; k = 'dead' },
                        [pscustomobject]@{ kind = 'direct'; k = 'live' }
                    ) }
                }
            }
            if ($Uri -like '*/hapi/go?k=dead*') { return [pscustomobject]@{ Code = 200; Content = ''; Json = [pscustomobject]@{ url = '' } } }
            if ($Uri -like '*/hapi/go?k=live*') { return [pscustomobject]@{ Code = 200; Content = ''; Json = [pscustomobject]@{ url = 'https://cdn.example/live.mp4' } } }
            return [pscustomobject]@{ Code = 404; Content = ''; Json = $null }
        }
        $result = Resolve-VicineHicineToken -Token 'hapi:grp:1'
        $result.Code | Should -Be 0
        $result.Data | Should -Be 'https://cdn.example/live.mp4'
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

    It 'returns only a result object when prompting' {
        Mock Read-Host { '1' }
        $items = @(
            [pscustomobject]@{ Title = 'A' },
            [pscustomobject]@{ Title = 'B' }
        )
        $result = @(Select-VicineItem -Items $items -SelectNth $null -Menu 'vicine-no-such-menu')
        $result.Count | Should -Be 1
        $result[0].Code | Should -Be 0
        $result[0].Data.Title | Should -Be 'A'
    }

    It 'auto-picks a single result without prompting' {
        Mock Read-Host { throw 'unexpected prompt' }
        $result = Select-VicineItem -Items @([pscustomobject]@{ Title = 'Only' }) -SelectNth $null
        $result.Code | Should -Be 0
        $result.Data.Title | Should -Be 'Only'
    }

    It 'rejects a non-numeric select index' {
        $items = @([pscustomobject]@{ Title = 'A' })
        { Select-VicineItem -Items $items -SelectNth 'x' } | Should -Throw '*non-negative integer*'
    }
}
