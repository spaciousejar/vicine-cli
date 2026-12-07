# tests/ps/History.Tests.ps1
BeforeAll {
    . "$PSScriptRoot/Lib.ps1"
}

Describe 'history' {
    It 'writes and deduplicates a slug' {
        $path = Join-Path ([IO.Path]::GetTempPath()) ('vicine-history-' + [guid]::NewGuid())
        Save-VicineHistory -Path $path -Slug '005' -Title 'A' -Type 'series' -Season 1 -Episode 5
        Save-VicineHistory -Path $path -Slug '005' -Title 'B' -Type 'series' -Season 1 -Episode 6
        $rows = Get-VicineHistory -Path $path
        @($rows).Count | Should -Be 1
        $rows[0].Title | Should -Be 'B'
        $rows[0].Episode | Should -Be 6
        Remove-Item $path -Force
    }

    It 'keeps numeric-looking slugs distinct' {
        $path = Join-Path ([IO.Path]::GetTempPath()) ('vicine-history-' + [guid]::NewGuid())
        Save-VicineHistory -Path $path -Slug '005' -Title 'Five' -Type 'movie' -Season 0 -Episode 0
        Save-VicineHistory -Path $path -Slug '5' -Title 'Five' -Type 'movie' -Season 0 -Episode 0
        @(Get-VicineHistory -Path $path).Count | Should -Be 2
        Remove-Item $path -Force
    }

    It 'deduplicates slugs case sensitively' {
        $path = Join-Path ([IO.Path]::GetTempPath()) ('vicine-history-' + [guid]::NewGuid())
        Save-VicineHistory -Path $path -Slug 'abc' -Title 'A' -Type 'movie' -Season 0 -Episode 0
        Save-VicineHistory -Path $path -Slug 'ABC' -Title 'B' -Type 'movie' -Season 0 -Episode 0
        @(Get-VicineHistory -Path $path).Count | Should -Be 2
        Remove-Item $path -Force
    }

    It 'flattens tabs and newlines in a title' {
        $path = Join-Path ([IO.Path]::GetTempPath()) ('vicine-history-' + [guid]::NewGuid())
        Save-VicineHistory -Path $path -Slug 'slug-two' -Title "Evil`nTitle`tHere`rEnd" -Type 'movie' -Season 0 -Episode 0
        $rows = @(Get-VicineHistory -Path $path)
        $rows.Count | Should -Be 1
        $rows[0].Title | Should -Be 'Evil Title Here End'
        Remove-Item $path -Force
    }

    It 'clears history' {
        $path = Join-Path ([IO.Path]::GetTempPath()) ('vicine-history-' + [guid]::NewGuid())
        Set-Content -Path $path -Value 'row'
        Clear-VicineHistory -Path $path
        Test-Path $path | Should -BeFalse
    }

    It 'breaks a stale history lock left by a dead pid' {
        $path = Join-Path ([IO.Path]::GetTempPath()) ('vicine-history-' + [guid]::NewGuid())
        Set-Content -Path "$path.lock" -Value '999999'
        Save-VicineHistory -Path $path -Slug 'a1' -Title 'A' -Type 'movie' -Season 0 -Episode 0
        @(Get-VicineHistory -Path $path).Count | Should -Be 1
        Test-Path "$path.lock" | Should -BeFalse
        Remove-Item $path -Force -ErrorAction SilentlyContinue
    }

    It 'asks before clearing history from main' {
        $path = Join-Path ([IO.Path]::GetTempPath()) ('vicine-history-' + [guid]::NewGuid())
        Set-Content -Path $path -Value 'row'
        $env:VICINE_HISTFILE = $path
        try {
            Mock Read-Host { 'n' }
            Invoke-VicineMain @('-C') | Should -Be 0
            Test-Path $path | Should -BeTrue
            Mock Read-Host { 'y' }
            Invoke-VicineMain @('-C') | Should -Be 0
            Test-Path $path | Should -BeFalse
        } finally {
            Remove-Item Env:VICINE_HISTFILE -ErrorAction SilentlyContinue
            Remove-Item $path -Force -ErrorAction SilentlyContinue
        }
    }
}
