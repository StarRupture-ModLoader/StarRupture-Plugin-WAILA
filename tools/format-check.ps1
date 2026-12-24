<#
.SYNOPSIS
  Format check for every C/C++ source file of the repository.

.DESCRIPTION
  Runs clang-format --dry-run over every tracked C/C++ source file (and any a git add
  has not seen yet) against .clang-format. Submodules (the SDKs) and generated files
  are not ours and are skipped.
  Prints one "file:line: format" line per finding and exits 1 when there are any.
  Exits 0 with a one-line summary when clean.

  clang-format is taken from -ClangFormat, then from PATH. When it is not installed
  (a fresh clone, CI) the check prints "skipped" and exits 0. A -ClangFormat path
  that does not exist fails.

.PARAMETER ClangFormat
  Path to clang-format.exe. Default: the one on PATH.

.EXAMPLE
  tools\format-check.ps1
#>
param(
    [string]$ClangFormat
)
$ErrorActionPreference = 'Continue'
$repo = Split-Path -Parent $PSScriptRoot
Set-Location $repo

if ($ClangFormat -and -not (Test-Path -LiteralPath $ClangFormat -PathType Leaf)) {
    Write-Host "format-check: -ClangFormat '$ClangFormat' does not exist"
    exit 1
}
$tool = $null
if ($ClangFormat) { $tool = $ClangFormat }
else { $tool = (Get-Command clang-format -ErrorAction SilentlyContinue).Source }
if (-not $tool) { Write-Host 'format-check: skipped, clang-format not found'; exit 0 }

$source = '\.(c|cc|cpp|h|hpp|inl)$'
$notOurs = '^(StarRupture SDK|plugin-sdk)/|\.generated\.'
$tracked = @(git -c core.quotepath=off ls-files)
$fresh = @(git -c core.quotepath=off ls-files --others --exclude-standard)
$files = @($tracked + $fresh | Where-Object { $_ -match $source -and $_ -notmatch $notOurs -and (Test-Path -LiteralPath $_ -PathType Leaf) } | Sort-Object -Unique)

$findings = @()
foreach ($f in $files) {
    $out = & $tool --dry-run --Werror --style=file $f 2>&1 | ForEach-Object { "$_" }
    $seen = @{}
    foreach ($o in $out) {
        if ($o -match '^(.+?):(\d+):\d+: (error|warning)') {
            $key = $Matches[2]
            if (-not $seen.ContainsKey($key)) { $seen[$key] = $true; $findings += ('{0}:{1}: format' -f $f, $key) }
        }
    }
}

if ($findings.Count -gt 0) {
    $findings | ForEach-Object { Write-Host $_ }
    Write-Host ("format-check: {0} finding(s) in {1} file(s)" -f $findings.Count, $files.Count)
    exit 1
}
Write-Host ("format-check: clean, {0} file(s)" -f $files.Count)
exit 0
