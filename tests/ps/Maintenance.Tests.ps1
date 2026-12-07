# tests/ps/Maintenance.Tests.ps1
BeforeAll {
    . "$PSScriptRoot/Lib.ps1"
    $script:RepoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent

    function Get-VicineManifest {
        $path = Join-Path $script:RepoRoot 'bucket/vicine.json'
        Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
    }

    function New-VicineTestInstall {
        param([string]$Version = '1.7.0')
        $dir = Join-Path ([IO.Path]::GetTempPath()) ('vicine-maint-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $dir | Out-Null
        $path = Join-Path $dir 'vicine.ps1'
        Set-Content -LiteralPath $path -Value @(
            '#Requires -Version 7.7'
            "`$script:Version = '$Version'"
            "Write-Host 'old'"
        )
        return [pscustomobject]@{ Directory = $dir; Path = $path }
    }

    function New-VicinePayload {
        param([string]$Version = '1.7.1', [string]$Tail = "Write-Host 'new'")
        (@('#Requires -Version 7.7', "`$script:Version = '$Version'", $Tail) -join "`n") + "`n"
    }

    function Remove-VicineTestInstall {
        param([string]$Directory)
        if ($Directory) { Remove-Item -LiteralPath $Directory -Recurse -Force -ErrorAction SilentlyContinue }
    }

    function Reset-VicineTestState {
        $script:TestInstall = $null
        $script:OldUpdateUrl = $env:VICINE_UPDATE_URL
        $script:OldHistFile = $env:VICINE_HISTFILE
    }

    function Restore-VicineTestState {
        Remove-VicineTestInstall $script:TestInstall.Directory
        if ($null -eq $script:OldUpdateUrl) { Remove-Item Env:VICINE_UPDATE_URL -ErrorAction SilentlyContinue }
        else { $env:VICINE_UPDATE_URL = $script:OldUpdateUrl }
        if ($null -eq $script:OldHistFile) { Remove-Item Env:VICINE_HISTFILE -ErrorAction SilentlyContinue }
        else { $env:VICINE_HISTFILE = $script:OldHistFile }
    }
}

Describe 'maintenance' {
    BeforeEach { Reset-VicineTestState }
    AfterEach { Restore-VicineTestState }

    It 'keeps the sanitizer fallback stable' {
        Test-VicineNtfsName '///' | Should -Match '^vicine_[0-9a-f]{8}$'
    }

    It 'adds PowerShell 7 to the Scoop manifest' {
        $manifest = Get-VicineManifest
        $manifest.depends | Should -Contain 'pwsh'
        $manifest.depends | Should -Contain 'git'
        $manifest.depends | Should -Not -Contain 'powershell'
        $manifest.bin | Should -Contain 'vicine.cmd'
    }

    It 'pins a hash that matches the committed PowerShell script' {
        $manifest = Get-VicineManifest
        $scriptPath = Join-Path $script:RepoRoot 'vicine.ps1'
        $expected = (Get-FileHash -LiteralPath $scriptPath -Algorithm SHA256).Hash.ToLowerInvariant()
        $manifest.hash | Should -Be $expected
    }

    It 'downloads the raw PowerShell script over HTTPS' {
        (Get-VicineManifest).url | Should -Match '^https://raw\.githubusercontent\.com/spaciousejar/vicine-cli/refs/tags/v[0-9.]+/vicine\.ps1$'
    }

    It 'keeps no executable artifact and no POSIX dependencies' {
        $manifest = Get-VicineManifest
        $manifest.installer.script | Should -Match 'pwsh'
        $manifest.installer.script | Should -Match 'vicine\.cmd'
        $manifest.PSObject.Properties.Name | Should -Not -Contain 'extract_dir'
        foreach ($dep in @('jq', 'fzf')) {
            $manifest.depends | Should -Not -Contain $dep
        }
    }
}

Describe 'maintenance update' {
    BeforeEach { Reset-VicineTestState }
    AfterEach { Restore-VicineTestState }

    It 'replaces the install with a newer payload' {
        $script:TestInstall = New-VicineTestInstall '1.7.0'
        $global:VicinePayload = New-VicinePayload '1.7.1'
        $global:VicineUpdateUri = ''
        Mock Invoke-VicineRequest {
            param([string]$Uri)
            $global:VicineUpdateUri = $Uri
            [pscustomobject]@{ Code = 200; Content = $global:VicinePayload; Json = $null }
        }

        Update-VicineScript -Path $script:TestInstall.Path | Should -Be 0
        (Get-Content -LiteralPath $script:TestInstall.Path -Raw).TrimEnd() | Should -Be $global:VicinePayload.TrimEnd()
        $global:VicineUpdateUri | Should -Be 'https://raw.githubusercontent.com/spaciousejar/vicine-cli/master/vicine.ps1'
        @(Get-ChildItem -LiteralPath $script:TestInstall.Directory -Force | Where-Object { $_.Name -like '.vicine.*' }).Count | Should -Be 0
    }

    It 'leaves the install untouched when versions match' {
        $script:TestInstall = New-VicineTestInstall '1.7.0'
        $global:VicinePayload = New-VicinePayload '1.7.0'
        Mock Invoke-VicineRequest {
            [pscustomobject]@{ Code = 200; Content = $global:VicinePayload; Json = $null }
        }
        $before = (Get-FileHash -LiteralPath $script:TestInstall.Path -Algorithm SHA256).Hash

        Update-VicineScript -Path $script:TestInstall.Path | Should -Be 0
        (Get-FileHash -LiteralPath $script:TestInstall.Path -Algorithm SHA256).Hash | Should -Be $before
    }

    It 'refuses an older remote version' {
        $script:TestInstall = New-VicineTestInstall '1.7.0'
        $global:VicinePayload = New-VicinePayload '1.6.0'
        Mock Invoke-VicineRequest {
            [pscustomobject]@{ Code = 200; Content = $global:VicinePayload; Json = $null }
        }
        $before = (Get-FileHash -LiteralPath $script:TestInstall.Path -Algorithm SHA256).Hash

        Update-VicineScript -Path $script:TestInstall.Path | Should -Be 1
        (Get-FileHash -LiteralPath $script:TestInstall.Path -Algorithm SHA256).Hash | Should -Be $before
    }

    It 'refuses a body without a version marker' {
        $script:TestInstall = New-VicineTestInstall '1.7.0'
        $global:VicinePayload = 'not a script at all'
        Mock Invoke-VicineRequest {
            [pscustomobject]@{ Code = 200; Content = $global:VicinePayload; Json = $null }
        }
        $before = (Get-FileHash -LiteralPath $script:TestInstall.Path -Algorithm SHA256).Hash

        Update-VicineScript -Path $script:TestInstall.Path | Should -Be 1
        (Get-FileHash -LiteralPath $script:TestInstall.Path -Algorithm SHA256).Hash | Should -Be $before
    }

    It 'refuses a newer payload that fails parsing' {
        $script:TestInstall = New-VicineTestInstall '1.7.0'
        $global:VicinePayload = New-VicinePayload '1.7.1' '(('
        Mock Invoke-VicineRequest {
            [pscustomobject]@{ Code = 200; Content = $global:VicinePayload; Json = $null }
        }
        $before = (Get-FileHash -LiteralPath $script:TestInstall.Path -Algorithm SHA256).Hash

        Update-VicineScript -Path $script:TestInstall.Path | Should -Be 1
        (Get-FileHash -LiteralPath $script:TestInstall.Path -Algorithm SHA256).Hash | Should -Be $before
    }

    It 'leaves the install untouched when the fetch fails' {
        $script:TestInstall = New-VicineTestInstall '1.7.0'
        Mock Invoke-VicineRequest {
            [pscustomobject]@{ Code = 404; Content = ''; Json = $null }
        }
        $before = (Get-FileHash -LiteralPath $script:TestInstall.Path -Algorithm SHA256).Hash

        Update-VicineScript -Path $script:TestInstall.Path | Should -Be 1
        (Get-FileHash -LiteralPath $script:TestInstall.Path -Algorithm SHA256).Hash | Should -Be $before
    }

    It 'refuses a foreign update host' {
        $script:TestInstall = New-VicineTestInstall '1.7.0'
        $env:VICINE_UPDATE_URL = 'https://evil.example/spaciousejar/vicine-cli/master/vicine.ps1'
        Mock Invoke-VicineRequest { throw 'Update must not fetch a foreign host.' }
        $before = (Get-FileHash -LiteralPath $script:TestInstall.Path -Algorithm SHA256).Hash

        Update-VicineScript -Path $script:TestInstall.Path | Should -Be 1
        (Get-FileHash -LiteralPath $script:TestInstall.Path -Algorithm SHA256).Hash | Should -Be $before
    }

    It 'refuses a plaintext update URL' {
        $script:TestInstall = New-VicineTestInstall '1.7.0'
        $env:VICINE_UPDATE_URL = 'http://raw.githubusercontent.com/spaciousejar/vicine-cli/master/vicine.ps1'
        Mock Invoke-VicineRequest { throw 'Update must not fetch a plaintext URL.' }
        $before = (Get-FileHash -LiteralPath $script:TestInstall.Path -Algorithm SHA256).Hash

        Update-VicineScript -Path $script:TestInstall.Path | Should -Be 1
        (Get-FileHash -LiteralPath $script:TestInstall.Path -Algorithm SHA256).Hash | Should -Be $before
    }

    It 'refuses a dot segment in the update path' {
        $script:TestInstall = New-VicineTestInstall '1.7.0'
        $env:VICINE_UPDATE_URL = 'https://raw.githubusercontent.com/spaciousejar/vicine-cli/../../elsewhere/vicine.ps1'
        Mock Invoke-VicineRequest { throw 'Update must not fetch a dot segment.' }
        $before = (Get-FileHash -LiteralPath $script:TestInstall.Path -Algorithm SHA256).Hash

        Update-VicineScript -Path $script:TestInstall.Path | Should -Be 1
        (Get-FileHash -LiteralPath $script:TestInstall.Path -Algorithm SHA256).Hash | Should -Be $before
    }
}

Describe 'maintenance uninstall' {
    BeforeEach { Reset-VicineTestState }
    AfterEach { Restore-VicineTestState }

    It 'keeps the script when the user cancels' {
        $script:TestInstall = New-VicineTestInstall
        Mock Read-Host { 'n' }

        Uninstall-VicineScript -Path $script:TestInstall.Path | Should -Be 0
        Test-Path -LiteralPath $script:TestInstall.Path | Should -BeTrue
    }

    It 'removes the script after confirmation and keeps history' {
        $script:TestInstall = New-VicineTestInstall
        $historyDir = Join-Path $script:TestInstall.Directory 'history'
        New-Item -ItemType Directory -Path $historyDir | Out-Null
        $env:VICINE_HISTFILE = Join-Path $historyDir 'history'
        Mock Read-Host { 'y' }

        Uninstall-VicineScript -Path $script:TestInstall.Path | Should -Be 0
        Test-Path -LiteralPath $script:TestInstall.Path | Should -BeFalse
        Test-Path -LiteralPath $historyDir | Should -BeTrue
    }

    It 'reports a missing install without deleting anything' {
        $missing = Join-Path ([IO.Path]::GetTempPath()) ('vicine-missing-' + [guid]::NewGuid().ToString('N'))

        Uninstall-VicineScript -Path $missing | Should -Be 1
        Test-Path -LiteralPath $missing | Should -BeFalse
    }
}

Describe 'maintenance dispatch' {
    BeforeEach { Reset-VicineTestState }
    AfterEach { Restore-VicineTestState }

    It 'wires update and uninstall modes into the main dispatcher' {
        Mock Update-VicineScript { param([string]$Path) return 7 }
        Mock Uninstall-VicineScript { param([string]$Path) return 8 }

        Invoke-VicineMain @('--update') | Should -Be 7
        Invoke-VicineMain @('--uninstall') | Should -Be 8
    }
}
