<#
.SYNOPSIS
  Builds WAILA in one of two modes and runs the unit tests.

.DESCRIPTION
  Dev      Incremental build of the "Client Release" configuration with parallel compile.
           Unit tests run only when the code they cover changed since the last passing run.
  Release  Clean rebuild of the same solution and configuration release.yml builds, then
           the unit tests always. It also runs tools\check-source.ps1, which reports
           findings without failing the build.

  Release and -Strict builds run tools\format-check.ps1 (every source file against
  .clang-format) first and fail on a finding. Without clang-format it is skipped.

  Release also fails on a PLUGINCL004 warning (a stale PluginGameBuiltCL).

  Both modes stamp the version with /p:ModLoaderBuildTag=<Version> and verify the
  version string is inside the DLL.

.PARAMETER Mode
  Dev or Release.

.PARAMETER Version
  The label stamped into the DLL. Defaults to the contents of the root `version` file,
  or "dev" without one. Release refuses "dev" and any label containing "-dev", so
  pass -Version for a Release build.

.PARAMETER GameSdkRoot
  Game SDK checkout (/p:GameSDKRoot). Default: as Shared.props picks it.

.PARAMETER PluginSdkRoot
  Plugin SDK checkout root; its include folder is passed as /p:PluginSDKInclude.
  Default: as Shared.props picks it.

.PARAMETER Strict
  Level4 warnings, as errors, on this plugin's own files (SDK sources stay quiet).
  Opt-in in either mode; off by default.

.PARAMETER ClangFormat
  Path to clang-format.exe for the format check. Default: the one on PATH.

.PARAMETER SkipTests
  Skip the unit tests.

.EXAMPLE
  tools\Build.ps1 -Mode Dev
.EXAMPLE
  tools\Build.ps1 -Mode Release -Version 0.2.0 -Strict
#>
param(
    [Parameter(Mandatory = $true)][ValidateSet('Dev', 'Release')][string]$Mode,
    [string]$Version,
    [string]$GameSdkRoot,
    [string]$PluginSdkRoot,
    [switch]$Strict,
    [string]$ClangFormat,
    [switch]$SkipTests
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
Set-Location $repo
$clock = [System.Diagnostics.Stopwatch]::StartNew()

if (-not $Version) {
    $versionFile = Join-Path $repo 'version'
    $Version = if (Test-Path -LiteralPath $versionFile) { (Get-Content -LiteralPath $versionFile -Raw).Trim() } else { 'dev' }
}
if ($Mode -eq 'Release' -and ($Version -eq 'dev' -or $Version -match '-dev')) {
    Write-Host "refused: Release mode will not stamp the dev label '$Version'. Pass -Version <release label>."
    exit 1
}

if ($Mode -eq 'Release') {
    Write-Host '--- Hygiene (report only)'
    & (Join-Path $PSScriptRoot 'check-source.ps1')
}
if ($Mode -eq 'Release' -or $Strict) {
    Write-Host '--- Format'
    & (Join-Path $PSScriptRoot 'format-check.ps1') -ClangFormat $ClangFormat
    if ($LASTEXITCODE -ne 0) { Write-Host 'FAIL: format check found problems'; exit 1 }
}

$msbuild = (Get-Command msbuild -ErrorAction SilentlyContinue).Source
if (-not $msbuild) {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    $msbuild = & $vswhere -latest -products * -requires Microsoft.Component.MSBuild -find 'MSBuild\**\Bin\MSBuild.exe' | Select-Object -First 1
}
if (-not $msbuild) { Write-Host 'refused: msbuild not found'; exit 1 }

$props = @('/p:Platform=x64', "/p:ModLoaderBuildTag=$Version", '/p:CL_MP=true', '/m', '/nodeReuse:false', '/v:minimal')
if ($GameSdkRoot) { $props += "/p:GameSDKRoot=$GameSdkRoot" }
if ($PluginSdkRoot) {
    $root = $PluginSdkRoot.TrimEnd('\', '/')
    $props += "/p:PluginSDKInclude=$root\include"
    $props += "/p:StarRupturePluginSDKRoot=$root\"
}
if ($Strict) { $props += '/p:WailaStrict=1' }
$target = if ($Mode -eq 'Dev') { 'Build' } else { 'Rebuild' }

Write-Host "MODE=$Mode VERSION=$Version TARGET=$target STRICT=$([bool]$Strict)"

& $msbuild StarRupture-Plugin-Waila.sln "/t:$target" '/p:Configuration=Client Release' @props | Tee-Object -Variable buildOutput | Out-Host
if ($LASTEXITCODE -ne 0) { Write-Host 'BUILDFAIL'; exit 1 }
if ($Mode -eq 'Release' -and ($buildOutput -match 'PLUGINCL004')) { Write-Host 'FAIL: PLUGINCL004 in the build output'; exit 1 }

$dll = Join-Path $repo 'build\Client Release\Plugins\Waila.dll'
$text = [System.Text.Encoding]::GetEncoding('iso-8859-1').GetString([System.IO.File]::ReadAllBytes($dll))
if ($text.IndexOf($Version, [System.StringComparison]::Ordinal) -lt 0) { Write-Host "FAIL: '$Version' is not in $dll"; exit 1 }
Write-Host "DLL: $dll"
Write-Host "DLL version string '$Version': present"
Write-Host "DLL md5: $((Get-FileHash -LiteralPath $dll -Algorithm MD5).Hash)"

if (-not $SkipTests) {
    $covered = @('Waila\rail_network.h', 'Waila\package_rates.h', 'Waila\machine_state.h',
                 'Tests\RailNetworkTests\RailNetworkTests.vcxproj', 'Tests\RailNetworkTests\rail_network_tests.cpp',
                 'Tests\RailNetworkTests\fixtures\supermagnet-platform.txt')
    $sha = [System.Security.Cryptography.SHA1]::Create()
    $all = ($covered | ForEach-Object { (Get-FileHash -LiteralPath (Join-Path $repo $_) -Algorithm SHA1).Hash }) -join ''
    $hash = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::ASCII.GetBytes($all)))
    $stampFile = Join-Path $repo 'build\tests\.last-pass'
    $exe = Join-Path $repo 'build\tests\rail_network_tests.exe'
    if ($Mode -eq 'Dev' -and (Test-Path $stampFile) -and (Test-Path $exe) -and ((Get-Content $stampFile -Raw).Trim() -eq $hash)) {
        Write-Host '--- Tests: skipped (the code they cover is unchanged since the last pass)'
    } else {
        Write-Host '--- Tests'
        & $msbuild Tests\RailNetworkTests\RailNetworkTests.vcxproj '/p:Configuration=Release' @props
        if ($LASTEXITCODE -ne 0) { Write-Host 'TESTBUILDFAIL'; exit 1 }
        & $exe
        $code = $LASTEXITCODE
        Write-Host "TESTS EXIT=$code"
        if ($code -ne 0) { exit 1 }
        Set-Content -LiteralPath $stampFile -Value $hash
    }
}

$clock.Stop()
Write-Host ("EXIT=0 MODE={0} elapsed {1:N1}s" -f $Mode, $clock.Elapsed.TotalSeconds)
exit 0
