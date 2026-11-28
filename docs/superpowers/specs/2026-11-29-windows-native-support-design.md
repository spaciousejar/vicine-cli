# Windows native support design

Date: 2026-11-29
Status: Proposed

## Context

`vicine` is a POSIX shell script. Windows users run it through the Git Bash
shim in the Scoop bucket. The user requested a PowerShell-native port with
full feature parity. The port targets PowerShell 7.7.0.

## Goals

- Implement every flow in `vicine`: hicine movies and series, hianime anime,
  provider fallback, history, self-update, and all command line flags.
- Add one PowerShell file, `vicine.ps1`, at the repository root.
- Keep the shell script and its shell tests unchanged.
- Add Pester 5 tests on Windows.
- Ship the port through Scoop.

## Non-goals

- No `.exe` binary.
- No Windows PowerShell 5.1 support.
- No PowerShell module layout.
- No changes to the providers or to scraping rules.
- No removal of the shell script.

## Architecture

`vicine.ps1` is the single source of Windows behavior. It mirrors the shell
function names and the shell call order. This lets a reviewer verify every
function against the shell script. The file uses no module and no new
configuration file.

HTTP calls use `Invoke-RestMethod` and `Invoke-WebRequest`. The port keeps the
headers, timeouts, retries, and referer rules from the shell script. JSON
parsing uses `ConvertFrom-Json`. Item, episode, and link rows become PowerShell
objects. Temporary files remain only where an external tool needs a file.

Selection uses `fzf` when available. Otherwise it uses a numbered `Read-Host`
menu. Playback and downloads call `mpv`, `vlc`, `aria2c`, and `yt-dlp` as
external tools with argument arrays. File names keep the shell sanitizer
rules. Temporary files go to `$env:TEMP`. History goes to
`$env:LOCALAPPDATA\vicine\history` unless `VICINE_HISTFILE` overrides it.

## Error handling

Functions return status objects. These objects preserve the shell exit
meanings, including no results and user cancellation. The entry point exits
with the shell script codes. A `throw` marks a fatal error only. Cleanup
removes temporary files on normal exit and on fatal error.

## Tests

Pester 5 tests replace the 30 shell test files for the Windows port. Tests
stub network calls and external tools. The shell suite stays unchanged. A
Windows CI job installs PowerShell 7.7.0 and runs the full Pester suite.
PowerShell 7.7.0 is also available on this machine. Windows-specific behavior
still needs verification on Windows.

## Packaging and documentation

`bucket/vicine.json` adds the `powershell` dependency. It replaces the Git
Bash shim with `vicine.cmd`, which runs
`pwsh -NoProfile -ExecutionPolicy Bypass -File vicine.ps1`. The README Windows
section describes the PowerShell command and the new dependency. `hacking.md`
states that `vicine.ps1` mirrors `vicine` and points to the Pester suite.

## Success criteria

- The Pester suite passes on Windows with PowerShell 7.7.0.
- Every flag and flow in `hacking.md` has a matching PowerShell path.
- Scoop installs `vicine.cmd` and `vicine.ps1` without Git Bash.
- The shell suite still passes on Linux and macOS.
