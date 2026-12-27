<#
.SYNOPSIS
    Self-checking Verilog-2001 simulation runner for pin2tv.
.DESCRIPTION
    Uses Icarus Verilog (iverilog + vvp) with strict -g2001 compliance checks.
    All compiled simulation binaries, logs, and optional VCD waveforms are strictly
    isolated under build/sim/<Testbench>/.
    If iverilog/vvp is not installed, prints clear installation instructions.
.EXAMPLE
    .\scripts\sim.ps1 -Testbench tb_blinky
    .\scripts\sim.ps1 -Testbench tb_blinky -Wave
#>
[CmdletBinding()]
param(
    [string]$Testbench = "tb_blinky",
    [switch]$Wave
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path

# ------------------------------------------------------------------------------
# Testbench Registry (add new milestone testbenches here)
# ------------------------------------------------------------------------------
$Testbenches = @{
    "tb_blinky" = @{
        Top     = "tb_blinky"
        Sources = @(
            "rtl\common\blinky_top.v",
            "sim\tb_blinky.v"
        )
    }
}

if (-not $Testbenches.ContainsKey($Testbench)) {
    $valid = ($Testbenches.Keys | Sort-Object) -join ", "
    Write-Error "Unknown testbench '$Testbench'. Valid testbenches: $valid"
    exit 1
}

$Cfg = $Testbenches[$Testbench]
$Top = $Cfg.Top
$SourceAbsList = @()
foreach ($src in $Cfg.Sources) {
    $abs = Join-Path $RepoRoot $src
    if (-not (Test-Path $abs)) {
        Write-Error "Source file not found: $abs"
        exit 1
    }
    $SourceAbsList += $abs
}

# Check iverilog + vvp availability
$iverilogCmd = Get-Command "iverilog" -ErrorAction SilentlyContinue
$vvpCmd      = Get-Command "vvp"      -ErrorAction SilentlyContinue

if (-not $iverilogCmd -or -not $vvpCmd) {
    Write-Host "========================================================================" -ForegroundColor Yellow
    Write-Host " Verilog Simulator Not Found: 'iverilog' / 'vvp' missing in PATH" -ForegroundColor Yellow
    Write-Host "========================================================================" -ForegroundColor Yellow
    Write-Host "Recommended install options on Windows 11:"
    Write-Host "  1) OSS CAD Suite (bundles iverilog, vvp, verilator, gtkwave, openFPGALoader):"
    Write-Host "     https://github.com/YosysHQ/oss-cad-suite-build/releases"
    Write-Host "     Extract and add '<oss-cad-suite>\bin' and '<oss-cad-suite>\lib' to PATH."
    Write-Host "  2) Standalone Icarus Verilog Windows installer:"
    Write-Host "     https://bleyer.org/icarus/"
    Write-Host "  3) MSYS2 UCRT64:"
    Write-Host "     pacman -S mingw-w64-ucrt-x86_64-iverilog"
    Write-Host "------------------------------------------------------------------------" -ForegroundColor DarkGray
    Write-Host "Note: Xilinx ISE 14.7 build flow (.\scripts\build.ps1) does not depend on iverilog."
    exit 1
}

# Prepare isolated sim output directory
$SimDir = Join-Path $RepoRoot "build\sim\$Testbench"
New-Item -ItemType Directory -Path $SimDir -Force | Out-Null

Write-Host "========================================================================" -ForegroundColor Cyan
Write-Host " pin2tv Simulation | Testbench: $Testbench | Simulator: iverilog + vvp" -ForegroundColor Cyan
Write-Host "========================================================================" -ForegroundColor Cyan

$simOutput = @()
$simExit   = 0

Push-Location $SimDir
try {
    $vvpOut = Join-Path $SimDir "$Testbench.vvp"
    $ivArgs = @("-g2001", "-Wall", "-s", $Top, "-o", $vvpOut)
    if ($Wave) { $ivArgs += "-DDUMP_VCD" }
    $ivArgs += $SourceAbsList

    Write-Host "[IVERILOG] iverilog $($ivArgs -join ' ')" -ForegroundColor Green
    & iverilog @ivArgs
    if ($LASTEXITCODE -ne 0) {
        throw "iverilog compilation failed (exit code $LASTEXITCODE)."
    }

    Write-Host "[VVP] Running $vvpOut ..." -ForegroundColor Green
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $simOutput = & vvp $vvpOut 2>&1
    $simExit = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
}
finally {
    Pop-Location
}

$lines = $simOutput | ForEach-Object { $_.ToString() }
$logPath = Join-Path $SimDir "${Testbench}_sim.log"
Set-Content -Path $logPath -Value $lines -Encoding UTF8

foreach ($l in $lines) {
    if ($l -match "\bFAIL\b|ERROR:") {
        Write-Host $l -ForegroundColor Red
    } elseif ($l -match "\bPASS\b") {
        Write-Host $l -ForegroundColor Green
    } else {
        Write-Host $l
    }
}

$hasFail = ($lines | Where-Object { $_ -match "\bFAIL\b" } | Select-Object -First 1) -ne $null
$hasPass = ($lines | Where-Object { $_ -match "\bPASS\b" } | Select-Object -First 1) -ne $null

Write-Host "------------------------------------------------------------------------" -ForegroundColor DarkGray
if ($simExit -ne 0 -or $hasFail -or -not $hasPass) {
    Write-Host "SIMULATION FAILED (exit=$simExit, hasPass=$hasPass, hasFail=$hasFail). Log: $logPath" -ForegroundColor Red
    exit 1
}

Write-Host "SIMULATION PASSED ($Testbench). Log: $logPath" -ForegroundColor Green
if ($Wave) {
    $vcdPath = Join-Path $SimDir "$Testbench.vcd"
    if (Test-Path $vcdPath) {
        Write-Host "Waveform VCD: $vcdPath" -ForegroundColor Cyan
    }
}
