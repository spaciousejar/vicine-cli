# tests/ps/Lib.ps1
$env:VICINE_LIB = '1'
$repoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
. (Join-Path $repoRoot 'vicine.ps1')

function Reset-VicineState {
    $script:VicineConfig = Get-VicineConfig @()
}
