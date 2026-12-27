<#
.SYNOPSIS
    Flash a compiled bitstream (.bit) to the ALINX AX309 FPGA SRAM via openFPGALoader.
.DESCRIPTION
    Loads build/<Target>/<Target>.bit into volatile FPGA SRAM (configuration is lost on power cycle).
    Since AX309 uses an external JTAG cable (14-pin Xilinx header), specify -Cable if needed
    (e.g., xpc, ft2232, digilent_hs2, ch347_jtag, cmsisdap).
.EXAMPLE
    .\scripts\flash.ps1 -Target blinky
    .\scripts\flash.ps1 -Target blinky -Cable xpc
#>
[CmdletBinding()]
param(
    [string]$Target = "blinky",
    [string]$Cable = "",
    [string[]]$ExtraArgs = @()
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$BitPath  = Join-Path $RepoRoot "build\$Target\$Target.bit"

if (-not (Test-Path $BitPath)) {
    Write-Error "Bitstream not found: $BitPath`nRun '.\scripts\build.ps1 -Target $Target' first."
    exit 1
}

$loader = Get-Command "openFPGALoader" -ErrorAction SilentlyContinue
if (-not $loader) {
    Write-Host "========================================================================" -ForegroundColor Yellow
    Write-Host " 'openFPGALoader' was not found in PATH." -ForegroundColor Yellow
    Write-Host "========================================================================" -ForegroundColor Yellow
    Write-Host "Install options on Windows 11:"
    Write-Host "  1) OSS CAD Suite (includes openFPGALoader + iverilog + gtkwave):"
    Write-Host "     https://github.com/YosysHQ/oss-cad-suite-build/releases"
    Write-Host "  2) MSYS2 UCRT64:  pacman -S mingw-w64-ucrt-x86_64-openFPGALoader"
    Write-Host "  3) Alternative: Use Xilinx ISE iMPACT to download the bitstream directly:"
    Write-Host "     $BitPath" -ForegroundColor Cyan
    exit 1
}

$argsList = @()
if ($Cable) {
    $argsList += @("-c", $Cable)
}
if ($ExtraArgs.Count -gt 0) {
    $argsList += $ExtraArgs
}
$argsList += $BitPath

Write-Host "[FLASH] openFPGALoader $($argsList -join ' ')" -ForegroundColor Green
& openFPGALoader @argsList
if ($LASTEXITCODE -ne 0) {
    Write-Error "openFPGALoader failed with exit code $LASTEXITCODE."
    exit $LASTEXITCODE
}

Write-Host "[FLASH] Successfully programmed SRAM with $BitPath" -ForegroundColor Green
