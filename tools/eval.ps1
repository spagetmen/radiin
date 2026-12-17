#requires -Version 7
<#
.SYNOPSIS
  Evaluates Lisp inside Radiin on the phone. Needs a `build.ps1 install -Dev` build.
.EXAMPLE
  ./tools/eval.ps1 '(toast "hello from the desk")'
  ./tools/eval.ps1 -File scratch.janet
#>
param([Parameter(Position = 0)] [string] $Source, [string] $File)
if ($File) { $Source = Get-Content -Raw $File }
if (-not $Source) { throw 'Nothing to evaluate.' }
$b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Source))
$reply = (adb shell "am broadcast -n dev.radiin.app/.DevReceiver --es b64 '$b64'") -join "`n"
if ($reply -match '(?s)data="(.*)"') { $Matches[1] } else { Write-Error "No reply (is this a -Dev build?): $reply" }
