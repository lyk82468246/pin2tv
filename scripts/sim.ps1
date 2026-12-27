<#
.SYNOPSIS
    Self-checking Verilog-2001 simulation runner for pin2tv.
.DESCRIPTION
    Uses Icarus Verilog (iverilog + vvp) with strict -g2001 -Wall compliance checks.
    Automatically supports both native Windows iverilog/vvp and WSL iverilog/vvp.
    All compiled simulation binaries, logs, and optional VCD waveforms are strictly
    isolated under build/sim/<Testbench>/.
.EXAMPLE
    .\scripts\sim.ps1 -Testbench tb_blinky
    .\scripts\sim.ps1 -Testbench tb_pal_sync
    .\scripts\sim.ps1 -Testbench tb_rf_am_mod -Wave
#>
[CmdletBinding()]
param(
    [string]$Testbench = "tb_blinky",
    [ValidateSet("auto", "native", "wsl")]
    [string]$Backend = "auto",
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
    "tb_pal_sync" = @{
        Top     = "tb_pal_sync"
        Sources = @(
            "rtl\pal\pal_sync_gen.v",
            "sim\tb_pal_sync.v"
        )
    }
    "tb_rf_am_mod" = @{
        Top     = "tb_rf_am_mod"
        Sources = @(
            "rtl\pal\pal_audio_melody.v",
            "rtl\pal\rf_am_mod_1bit.v",
            "sim\tb_rf_am_mod.v"
        )
    }
    "tb_pal_uhf" = @{
        Top     = "tb_pal_uhf"
        Sources = @(
            "rtl\pal\pal_sync_gen.v",
            "rtl\pal\pal_audio_melody.v",
            "rtl\pal\rf_uhf_mod_1bit.v",
            "sim\tb_pal_uhf.v"
        )
    }
    "tb_console" = @{
        Top     = "tb_console"
        Sources = @(
            "rtl\common\key_debounce.v",
            "rtl\common\seg7_panel.v",
            "rtl\common\buzzer_beep.v",
            "sim\tb_console.v"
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

function Convert-WinToWslPath {
    param([string]$WinPath)
    if ($WinPath -match "^([A-Za-z]):\\(.*)$") {
        $drive = $Matches[1].ToLower()
        $rest  = ($Matches[2] -replace "\\", "/")
        return "/mnt/$drive/$rest"
    }
    return ($WinPath -replace "\\", "/")
}

# Detect native vs WSL iverilog + vvp
$hasNative = ((Get-Command "iverilog" -ErrorAction SilentlyContinue) -ne $null) -and
             ((Get-Command "vvp"      -ErrorAction SilentlyContinue) -ne $null)

$hasWsl = $false
if (Get-Command "wsl" -ErrorAction SilentlyContinue) {
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $null = wsl bash -lc "command -v iverilog >/dev/null 2>&1 && command -v vvp >/dev/null 2>&1" 2>$null
    $hasWsl = ($LASTEXITCODE -eq 0)
    $ErrorActionPreference = $prevEap
}

$chosen = $Backend
if ($chosen -eq "auto") {
    if ($hasNative) {
        $chosen = "native"
    } elseif ($hasWsl) {
        $chosen = "wsl"
    } else {
        Write-Host "========================================================================" -ForegroundColor Yellow
        Write-Host " Verilog Simulator Not Found: 'iverilog' / 'vvp' missing (Native & WSL)" -ForegroundColor Yellow
        Write-Host "========================================================================" -ForegroundColor Yellow
        Write-Host "Install options:"
        Write-Host "  1) WSL Ubuntu/Debian: sudo apt update && sudo apt install -y iverilog"
        Write-Host "  2) OSS CAD Suite (Windows): https://github.com/YosysHQ/oss-cad-suite-build/releases"
        Write-Host "  3) Standalone Icarus Verilog: https://bleyer.org/icarus/"
        exit 1
    }
}

# Prepare isolated sim output directory
$SimDir = Join-Path $RepoRoot "build\sim\$Testbench"
New-Item -ItemType Directory -Path $SimDir -Force | Out-Null

Write-Host "========================================================================" -ForegroundColor Cyan
Write-Host " pin2tv Simulation | Testbench: $Testbench | Backend: iverilog ($chosen)" -ForegroundColor Cyan
Write-Host "========================================================================" -ForegroundColor Cyan

$simOutput = @()
$simExit   = 0

if ($chosen -eq "native") {
    if (-not $hasNative) {
        Write-Error "Native 'iverilog'/'vvp' not found in PATH."
        exit 1
    }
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
}
elseif ($chosen -eq "wsl") {
    if (-not $hasWsl) {
        Write-Error "WSL 'iverilog'/'vvp' not found."
        exit 1
    }
    $wslSimDir = Convert-WinToWslPath $SimDir
    $wslVvpOut = "$wslSimDir/$Testbench.vvp"
    $wslSources = ($SourceAbsList | ForEach-Object { "'$(Convert-WinToWslPath $_)'" }) -join " "
    $waveFlag = if ($Wave) { "-DDUMP_VCD " } else { "" }

    $compileCmd = "cd '$wslSimDir' && iverilog -g2001 -Wall ${waveFlag}-s $Top -o '$wslVvpOut' $wslSources"
    Write-Host "[WSL IVERILOG] $compileCmd" -ForegroundColor Green
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $compOut = wsl bash -lc $compileCmd 2>&1
    $compExit = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
    if ($compOut) {
        $compOut | ForEach-Object { Write-Host $_ }
    }
    if ($compExit -ne 0) {
        throw "WSL iverilog compilation failed (exit code $compExit)."
    }

    $runCmd = "cd '$wslSimDir' && vvp '$wslVvpOut'"
    Write-Host "[WSL VVP] $runCmd" -ForegroundColor Green
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $simOutput = wsl bash -lc $runCmd 2>&1
    $simExit = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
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

Write-Host "SIMULATION PASSED ($Testbench via $chosen). Log: $logPath" -ForegroundColor Green
if ($Wave) {
    $vcdPath = Join-Path $SimDir "$Testbench.vcd"
    if (Test-Path $vcdPath) {
        Write-Host "Waveform VCD: $vcdPath" -ForegroundColor Cyan
    }
}
