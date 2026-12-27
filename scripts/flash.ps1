<#
.SYNOPSIS
    Flash a compiled bitstream (.bit) to ALINX AX309 FPGA SRAM or onboard M25P16 SPI Flash.
.DESCRIPTION
    Default mode loads build/<Target>/<Target>.bit into volatile FPGA SRAM.
    With -SpiFlash, converts the .bit to .mcs via Xilinx promgen (-spi, 2048 KB) and
    burns it into the onboard 16 Mbit M25P16 SPI Flash (erase + verify + loadfpga) so
    the board boots standalone on power-up without a JTAG cable.

    Supports two headless CLI backends:
      1) openFPGALoader (if installed in PATH)
      2) Xilinx ISE 14.7 iMPACT batch mode (impact.exe -batch + promgen.exe)
    All temporary batch/MCS/log files are strictly isolated inside build/<Target>/.
.EXAMPLE
    .\scripts\flash.ps1 -Target pal_mono
    .\scripts\flash.ps1 -Target pal_mono -SpiFlash
    .\scripts\flash.ps1 -Target pal_mono -SpiFlash -ImpactCable auto
#>
[CmdletBinding()]
param(
    [string]$Target = "blinky",
    [switch]$SpiFlash,
    [string]$FlashPart = "M25P16",
    [int]$FlashSizeKB = 2048,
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

$modeLabel = if ($SpiFlash) { "SPI Flash ($FlashPart)" } else { "SRAM (Volatile)" }
Write-Host "========================================================================" -ForegroundColor Cyan
Write-Host " pin2tv Auto Flash | Mode: $modeLabel | Target: $Target | Backend: $chosen" -ForegroundColor Cyan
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
    if ($SpiFlash) {
        $argsList += "-f"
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

    Write-Host "[FLASH] Successfully programmed $modeLabel with $BitPath" -ForegroundColor Green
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

    $cableLine = if ($ImpactCable -eq "auto") {
        "setCable -port auto"
    } else {
        "setCable -target `"$ImpactCable`""
    }

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    Push-Location $BuildDir
    try {
        if ($SpiFlash) {
            # Step 1: Convert .bit -> .mcs (SPI non-bit-swapped format) strictly inside build/<Target>/
            $McsPath = Join-Path $BuildDir "$Target.mcs"
            $promLog = Join-Path $BuildDir "${Target}_promgen_cli.log"
            Write-Host "[PROMGEN] Generating $McsPath ($FlashPart, ${FlashSizeKB} KB, -spi) ..." -ForegroundColor Green

            $prevEap = $ErrorActionPreference
            $ErrorActionPreference = "Continue"
            $promOut = & promgen.exe -w -p mcs -c FF -o "$Target.mcs" -s $FlashSizeKB -u 0000 "$Target.bit" -spi 2>&1
            $promExit = $LASTEXITCODE
            $ErrorActionPreference = $prevEap

            Set-Content -Path $promLog -Value ($promOut | ForEach-Object { $_.ToString() }) -Encoding UTF8
            if ($promExit -ne 0 -or -not (Test-Path $McsPath)) {
                $promOut | ForEach-Object { Write-Host $_ -ForegroundColor Red }
                throw "promgen failed (exit code $promExit). Log: $promLog"
            }

            $mcsUnix = $McsPath -replace "\\", "/"
            $cmdPath = Join-Path $BuildDir "${Target}_flash_spi.cmd"
            $logPath = Join-Path $BuildDir "${Target}_impact_spi_cli.log"
            $cmdContent = @"
setMode -bs
$cableLine
identify -inferir
attachflash -position 1 -spi "$FlashPart"
assignfiletoattachedflash -position 1 -file "$mcsUnix"
program -p 1 -dataWidth 1 -spionly -e -v -loadfpga
quit
"@
            Set-Content -Path $cmdPath -Value $cmdContent -Encoding ASCII
            Write-Host "[IMPACT] Erasing, programming & verifying SPI Flash $FlashPart via '$ImpactCable' (takes ~15-30s) ..." -ForegroundColor Green
        } else {
            $bitUnix = $BitPath -replace "\\", "/"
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
            Write-Host "[IMPACT] Programming SRAM with $BitPath via '$ImpactCable' ..." -ForegroundColor Green
        }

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
    $hasError  = ($lines | Where-Object { $_ -match "^ERROR:|Programming failed|Verification failed" } | Select-Object -First 1) -ne $null

    if ($exitCode -ne 0 -or -not $succeeded -or $hasError) {
        Write-Host "[IMPACT] FAILED (exit=$exitCode) in $([math]::Round($sw.Elapsed.TotalSeconds, 2))s" -ForegroundColor Red
        $errLines = $lines | Where-Object { $_ -match "ERROR:|Failed|failed|Cannot|No cable" }
        if ($errLines) {
            $errLines | ForEach-Object { Write-Host $_ -ForegroundColor Red }
        } else {
            ($lines | Select-Object -Last 30) | ForEach-Object { Write-Host $_ -ForegroundColor Red }
        }
        Write-Host "Full log: $logPath" -ForegroundColor Yellow
        exit 1
    }

    $lines | Where-Object { $_ -match "Product Name:|JTAG Clock|Added Device|Attached|Erase|Verify|Programmed successfully|Programming completed successfully|loaded" } | ForEach-Object {
        Write-Host "  $_" -ForegroundColor DarkGreen
    }
    Write-Host "[FLASH] $modeLabel Program Succeeded in $([math]::Round($sw.Elapsed.TotalSeconds, 2))s" -ForegroundColor Green
}
