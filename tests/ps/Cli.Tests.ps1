# tests/ps/Cli.Tests.ps1
BeforeAll {
    . "$PSScriptRoot/Lib.ps1"
}

Describe 'vicine CLI' {
    It 'reports the version' {
        Invoke-VicineMain @('--version') | Should -Be 0
    }

    It 'rejects a negative select index' {
        { Invoke-VicineMain @('-n', '-1', 'batman') } | Should -Throw '*non-negative integer*'
    }

    It 'normalizes 4K to 2160p' {
        $cfg = Get-VicineConfig @('-q', '4K', 'batman')
        $cfg.Quality | Should -Be '2160p'
    }

    It 'maps trending type arguments to filters' {
        (Get-VicineConfig @('-t', 'movies')).TrendingType | Should -Be 'movie'
        (Get-VicineConfig @('-t', 'series')).TrendingType | Should -Be 'series'
    }

    It 'maps browse collections to filters' {
        $cfg = Get-VicineConfig @('-b', 'bollywood_movies')
        $cfg.BrowseType | Should -Be 'type=movie&industry=bollywood'
    }

    It 'strips NTFS reserved characters' {
        Test-VicineNtfsName 'a/b:c*d?e"f<g>h|i' | Should -Be 'abcdefghi'
    }
}
