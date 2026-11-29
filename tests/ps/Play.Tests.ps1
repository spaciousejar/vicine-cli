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
        (Resolve-VicineStream -Url 'file:///etc/passwd').Code | Should -Be 1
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
