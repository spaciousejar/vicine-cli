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
