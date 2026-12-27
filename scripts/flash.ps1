<#
.SYNOPSIS
    Flash a compiled bitstream (.bit) to the ALINX AX309 FPGA SRAM automatically.
.DESCRIPTION
    Loads build/<Target>/<Target>.bit into volatile FPGA SRAM (configuration is lost on power cycle).
    Supports two headless CLI backends:
      1) openFPGALoader (if installed in PATH)
      2) Xilinx ISE 14.7 iMPACT batch mode (impact.exe -batch, works out-of-the-box with Digilent JTAG-HS1/HS2/HS3 & Xilinx Platform Cable USB)
    All temporary iMPACT batch files/logs are strictly isolated inside build/<Target>/.
.EXAMPLE
    .\scripts\flash.ps1 -Target blinky
    .\scripts\flash.ps1 -Target blinky -Tool impact
    .\scripts\flash.ps1 -Target blinky -Tool impact -ImpactCable auto
    .\scripts\flash.ps1 -Target blinky -Tool openFPGALoader -Cable digilent_hs2
#>
[CmdletBinding()]
param(
    [string]$Target = "blinky",
    [ValidateSet("auto", "impact", "openFPGALoader")]
    [string]$Tool = "auto",
    [string]$Cable = "",
    [string]$ImpactCable = "digilent_plugin",
    [string]$IseRoot = "C:\Xilinx\14.7\ISE_DS",
    [string[]]$ExtraArgs = @()
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$BuildDir = Join-Path $RepoRoot "build\$Target"
$BitPath  = Join-Path $BuildDir "$Target.bit"

if (-not (Test-Path $BitPath)) {
    Write-Error "Bitstream not found: $BitPath`nRun '.\scripts\build.ps1 -Target $Target' first."
    exit 1
}

$hasOpenFpgaLoader = (Get-Command "openFPGALoader" -ErrorAction SilentlyContinue) -ne $null
$settingsBat       = Join-Path $IseRoot "settings64.bat"
$hasImpact         = (Test-Path (Join-Path $IseRoot "ISE\bin\nt64\impact.exe")) -and (Test-Path $settingsBat)

$chosen = $Tool
if ($chosen -eq "auto") {
    if ($hasOpenFpgaLoader) {
        $chosen = "openFPGALoader"
    } elseif ($hasImpact) {
        $chosen = "impact"
    } else {
        Write-Error ("No FPGA programming tool found.`n" +
                     "Install openFPGALoader or verify Xilinx ISE 14.7 is installed at $IseRoot.")
        exit 1
    }
}

Write-Host "========================================================================" -ForegroundColor Cyan
Write-Host " pin2tv Auto Flash (SRAM) | Target: $Target | Backend: $chosen" -ForegroundColor Cyan
Write-Host "========================================================================" -ForegroundColor Cyan

if ($chosen -eq "openFPGALoader") {
    if (-not $hasOpenFpgaLoader) {
        Write-Error "'openFPGALoader' not found in PATH. Run with '-Tool impact' to use ISE iMPACT."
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
    exit 0
}

if ($chosen -eq "impact") {
    if (-not $hasImpact) {
        Write-Error "Xilinx ISE iMPACT not found under $IseRoot."
        exit 1
    }

    # Load ISE 14.7 environment into current process
    $envDump = cmd.exe /d /c "call `"$settingsBat`" >nul 2>&1 && set"
    foreach ($line in $envDump) {
        $eqIdx = $line.IndexOf('=')
        if ($eqIdx -gt 0) {
            $name = $line.Substring(0, $eqIdx)
            $val  = $line.Substring($eqIdx + 1)
            if ($name -and -not $name.StartsWith("=")) {
                [System.Environment]::SetEnvironmentVariable($name, $val, "Process")
            }
        }
    }
    if (-not $env:XILINX_VC_CHECK_NOOP) {
        $env:XILINX_VC_CHECK_NOOP = "1"
    }
    if (-not $env:XILINXD_LICENSE_FILE) {
        $userXilinxDir = Join-Path $env:USERPROFILE ".Xilinx"
        if (Test-Path $userXilinxDir) {
            $licFiles = @(Get-ChildItem -Path $userXilinxDir -Filter "*.lic" -File -ErrorAction SilentlyContinue)
            if ($licFiles.Count -gt 0) {
                $env:XILINXD_LICENSE_FILE = ($licFiles | ForEach-Object { $_.FullName }) -join ";"
            }
        }
    }

    # Prepare iMPACT batch command strictly inside build/<Target>/
    $bitUnix = $BitPath -replace "\\", "/"
    $cableLine = if ($ImpactCable -eq "auto") {
        "setCable -port auto"
    } else {
        "setCable -target `"$ImpactCable`""
    }

    $cmdPath = Join-Path $BuildDir "${Target}_flash.cmd"
    $logPath = Join-Path $BuildDir "${Target}_impact_cli.log"
    $cmdContent = @"
setMode -bs
$cableLine
identify -inferir
assignFile -p 1 -file "$bitUnix"
program -p 1
quit
"@
    Set-Content -Path $cmdPath -Value $cmdContent -Encoding ASCII

    Write-Host "[IMPACT] Programming $BitPath via '$ImpactCable' ..." -ForegroundColor Green
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    Push-Location $BuildDir
    try {
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        $output = & impact.exe -batch $cmdPath 2>&1
        $exitCode = $LASTEXITCODE
        $ErrorActionPreference = $prevEap
    }
    finally {
        Pop-Location
    }
    $sw.Stop()

    $lines = $output | ForEach-Object { $_.ToString() }
    Set-Content -Path $logPath -Value $lines -Encoding UTF8

    $succeeded = ($lines | Where-Object { $_ -match "Programmed successfully|Programming completed successfully|Program Succeeded" } | Select-Object -First 1) -ne $null
    if ($exitCode -ne 0 -or -not $succeeded) {
        Write-Host "[IMPACT] FAILED (exit=$exitCode) in $([math]::Round($sw.Elapsed.TotalSeconds, 2))s" -ForegroundColor Red
        $errLines = $lines | Where-Object { $_ -match "ERROR:|Failed|Cannot|No cable" }
        if ($errLines) {
            $errLines | ForEach-Object { Write-Host $_ -ForegroundColor Red }
        } else {
            ($lines | Select-Object -Last 25) | ForEach-Object { Write-Host $_ -ForegroundColor Red }
        }
        Write-Host "Full log: $logPath" -ForegroundColor Yellow
        Write-Host "Tip: If using Xilinx Platform Cable USB instead of Digilent JTAG, retry with '-ImpactCable auto'." -ForegroundColor DarkYellow
        exit 1
    }

    # Print key confirmation lines
    $lines | Where-Object { $_ -match "Product Name:|JTAG Clock|Added Device|Programmed successfully|Programming completed successfully" } | ForEach-Object {
        Write-Host "  $_" -ForegroundColor DarkGreen
    }
    Write-Host "[FLASH] SRAM Program Succeeded in $([math]::Round($sw.Elapsed.TotalSeconds, 2))s ($BitPath)" -ForegroundColor Green
}
