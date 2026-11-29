# tests/ps/Download.Tests.ps1
BeforeAll {
    . "$PSScriptRoot/Lib.ps1"
}

Describe 'downloads' {
    It 'expands N-M episode ranges' {
        (Get-VicineEpisodeSelection -Range '2-4' -Max 6).Data.Episodes | Should -Be @(2, 3, 4)
    }

    It 'uses -1 for the latest episode' {
        (Get-VicineEpisodeSelection -Range '-1' -Max 6).Data.Episodes | Should -Be @(6)
    }

    It 'expands N--1 through the latest episode' {
        (Get-VicineEpisodeSelection -Range '2--1' -Max 6).Data.Episodes | Should -Be @(2, 3, 4, 5, 6)
    }

    It 'clamps an N-M range that ends beyond the last episode' {
        $result = Get-VicineEpisodeSelection -Range '4-99' -Max 6
        $result.Code | Should -Be 0
        $result.Data.Episodes | Should -Be @(4, 5, 6)
    }

    It 'returns no episodes when N--1 starts beyond the last episode' {
        $result = Get-VicineEpisodeSelection -Range '9--1' -Max 6
        $result.Code | Should -Be 0
        @($result.Data.Episodes).Count | Should -Be 0
    }

    It 'returns no episodes when an exact episode is missing' {
        $result = Get-VicineEpisodeSelection -Range '9' -Max 6
        $result.Code | Should -Be 0
        @($result.Data.Episodes).Count | Should -Be 0
    }

    It 'returns no episodes when Max is zero' {
        @((Get-VicineEpisodeSelection -Range '' -Max 0).Data.Episodes).Count | Should -Be 0
        @((Get-VicineEpisodeSelection -Range '-1' -Max 0).Data.Episodes).Count | Should -Be 0
    }

    It 'sanitizes the output file name' {
        $dir = Join-Path ([IO.Path]::GetTempPath()) ('vicine-test-' + [guid]::NewGuid())
        New-Item -ItemType Directory -Path $dir | Out-Null
        Mock Start-Process {
            param($FilePath, $ArgumentList, $Wait, $PassThru)
            Set-Content -Path (Join-Path $dir 'abc.part') -Value 'stub'
            [pscustomobject]@{ ExitCode = 0 }
        }
        $code = Invoke-VicineDownload -Url 'https://cdn.example/file.mp4' -Name 'a/b:c' -Directory $dir
        $code | Should -Be 0
        Test-Path (Join-Path $dir 'abc.mp4') | Should -BeTrue
        Remove-Item -Recurse -Force $dir
    }
}
