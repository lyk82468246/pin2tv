<#
.SYNOPSIS
    Headless Xilinx ISE 14.7 CLI build script for pin2tv (Spartan-6 xc6slx9-2ftg256).
.DESCRIPTION
    Loads ISE 14.7 settings64.bat, isolates all generated files under build/<Target>/,
    and runs: xst -> ngdbuild -> map -> par -> trce -> bitgen.
    Parses and reports Slice LUT / FF / BRAM / DSP48A1 utilization and Timing Score.
.EXAMPLE
    .\scripts\build.ps1 -Target blinky
    .\scripts\build.ps1 -Target blinky -Clean
#>
[CmdletBinding()]
param(
    [string]$Target = "blinky",
    [string]$IseRoot = "C:\Xilinx\14.7\ISE_DS",
    [switch]$Clean
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path

# ------------------------------------------------------------------------------
# Target Registry (add new milestones here)
# ------------------------------------------------------------------------------
$Targets = @{
    "blinky" = @{
        Top     = "blinky_top"
        Part    = "xc6slx9-2-ftg256"
        Ucf     = "constraints\ax309_blinky.ucf"
        Sources = @(
            "rtl\common\blinky_top.v"
        )
    }
    "rf_probe" = @{
        Top     = "rf_probe_top"
        Part    = "xc6slx9-2-ftg256"
        Ucf     = "constraints\ax309_rf_probe.ucf"
        Sources = @(
            "rtl\common\key_debounce.v",
            "rtl\common\seg7_panel.v",
            "rtl\common\buzzer_beep.v",
            "rtl\common\rf_probe_top.v"
        )
    }
    "pal_mono" = @{
        Top     = "pal_mono_top"
        Part    = "xc6slx9-2-ftg256"
        Ucf     = "constraints\ax309_pal_mono.ucf"
        Sources = @(
            "rtl\common\key_debounce.v",
            "rtl\common\seg7_panel.v",
            "rtl\common\buzzer_beep.v",
            "rtl\pal\pal_rf_clkgen.v",
            "rtl\pal\pal_sync_gen.v",
            "rtl\pal\pal_testcard_mono.v",
            "rtl\pal\pal_audio_melody.v",
            "rtl\pal\rf_am_mod_1bit.v",
            "rtl\pal\pal_mono_top.v"
        )
    }
    "pal_uhf" = @{
        Top     = "pal_uhf_top"
        Part    = "xc6slx9-2-ftg256"
        Ucf     = "constraints\ax309_pal_uhf.ucf"
        Sources = @(
            "rtl\common\key_debounce.v",
            "rtl\common\seg7_panel.v",
            "rtl\common\buzzer_beep.v",
            "rtl\pal\pal_rf_clkgen.v",
            "rtl\pal\pal_sync_gen.v",
            "rtl\pal\pal_testcard_mono.v",
            "rtl\pal\pal_audio_melody.v",
            "rtl\pal\rf_uhf_mod_1bit.v",
            "rtl\pal\pal_uhf_top.v"
        )
    }
}

if (-not $Targets.ContainsKey($Target)) {
    $valid = ($Targets.Keys | Sort-Object) -join ", "
    Write-Error "Unknown target '$Target'. Valid targets: $valid"
    exit 1
}

$Cfg = $Targets[$Target]
$Top = $Cfg.Top
$Part = $Cfg.Part
$UcfAbs = Join-Path $RepoRoot $Cfg.Ucf

if (-not (Test-Path $UcfAbs)) {
    Write-Error "Constraint file not found: $UcfAbs"
    exit 1
}

$SourceAbsList = @()
foreach ($src in $Cfg.Sources) {
    $abs = Join-Path $RepoRoot $src
    if (-not (Test-Path $abs)) {
        Write-Error "RTL source file not found: $abs"
        exit 1
    }
    $SourceAbsList += $abs
}

# ------------------------------------------------------------------------------
# Load Xilinx ISE 14.7 environment via settings64.bat
# ------------------------------------------------------------------------------
$SettingsBat = Join-Path $IseRoot "settings64.bat"
if (-not (Test-Path $SettingsBat)) {
    Write-Error "Xilinx ISE 14.7 settings64.bat not found at: $SettingsBat`nPass -IseRoot <path> if installed elsewhere."
    exit 1
}

Write-Host "========================================================================" -ForegroundColor Cyan
Write-Host " pin2tv Headless ISE 14.7 Build | Target: $Target ($Top @ $Part)" -ForegroundColor Cyan
Write-Host "========================================================================" -ForegroundColor Cyan

Write-Host "[ENV] Loading $SettingsBat ..." -ForegroundColor DarkGray
$envDump = cmd.exe /d /c "call `"$SettingsBat`" >nul 2>&1 && set"
if ($LASTEXITCODE -ne 0) {
    Write-Error "Failed to execute settings64.bat (exit code $LASTEXITCODE)."
    exit 1
}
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

# Suppress VC++ 2008 runtime check warning on Windows 11
if (-not $env:XILINX_VC_CHECK_NOOP) {
    $env:XILINX_VC_CHECK_NOOP = "1"
}

# Auto-discover local Xilinx license under %USERPROFILE%\.Xilinx if XILINXD_LICENSE_FILE is unset
if (-not $env:XILINXD_LICENSE_FILE) {
    $userXilinxDir = Join-Path $env:USERPROFILE ".Xilinx"
    if (Test-Path $userXilinxDir) {
        $licFiles = @(Get-ChildItem -Path $userXilinxDir -Filter "*.lic" -File -ErrorAction SilentlyContinue)
        if ($licFiles.Count -gt 0) {
            $env:XILINXD_LICENSE_FILE = ($licFiles | ForEach-Object { $_.FullName }) -join ";"
            Write-Host "[ENV] Auto-set XILINXD_LICENSE_FILE = $env:XILINXD_LICENSE_FILE" -ForegroundColor DarkGray
        }
    }
}

# Verify core tools are reachable
foreach ($tool in @("xst.exe", "ngdbuild.exe", "map.exe", "par.exe", "trce.exe", "bitgen.exe")) {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        Write-Error "Required ISE tool '$tool' not found in PATH after loading settings64.bat."
        exit 1
    }
}

# ------------------------------------------------------------------------------
# Prepare isolated build directory: build/<Target>
# ------------------------------------------------------------------------------
$BuildDir = Join-Path $RepoRoot "build\$Target"
if ($Clean -and (Test-Path $BuildDir)) {
    Write-Host "[CLEAN] Removing $BuildDir" -ForegroundColor Yellow
    Remove-Item -Path $BuildDir -Recurse -Force
}

$XstTmpDir = Join-Path $BuildDir "xst\projnav.tmp"
New-Item -ItemType Directory -Path $XstTmpDir -Force | Out-Null

# Write .prj file
$PrjPath = Join-Path $BuildDir "$Target.prj"
$PrjLines = @()
foreach ($srcAbs in $SourceAbsList) {
    $PrjLines += "verilog work `"$srcAbs`""
}
Set-Content -Path $PrjPath -Value $PrjLines -Encoding ASCII

# Write .xst script
$XstPath = Join-Path $BuildDir "$Target.xst"
$XstContent = @"
set -tmpdir "./xst/projnav.tmp"
set -xsthdpdir "./xst"
run
-ifn $Target.prj
-ofn $Target
-ofmt NGC
-p $Part
-top $Top
-opt_mode Speed
-opt_level 1
-power NO
-iuc NO
-keep_hierarchy No
-netlist_hierarchy As_Optimized
-rtlview Yes
-glob_opt AllClockNets
-read_cores YES
-write_timing_constraints NO
-cross_clock_analysis NO
-hierarchy_separator /
-bus_delimiter <>
-case Maintain
-slice_utilization_ratio 100
-bram_utilization_ratio 100
-dsp_utilization_ratio 100
-lc Auto
-reduce_control_sets Auto
-fsm_extract YES -fsm_encoding Auto
-safe_implementation No
-fsm_style LUT
-ram_extract Yes
-ram_style Auto
-rom_extract Yes
-shreg_extract YES
-rom_style Auto
-auto_bram_packing NO
-resource_sharing YES
-async_to_sync NO
-shreg_min_size 2
-use_dsp48 Auto
-iobuf YES
-max_fanout 100000
-bufg 16
-register_duplication YES
-register_balancing No
-optimize_primitives NO
-use_clock_enable Auto
-use_sync_set Auto
-use_sync_reset Auto
-iob Auto
-equivalent_register_removal YES
-slice_utilization_ratio_maxmargin 5
"@
Set-Content -Path $XstPath -Value $XstContent -Encoding ASCII

# Helper to invoke each ISE stage cleanly and fail fast with highlighted errors
function Invoke-IseStage {
    param(
        [string]$StageName,
        [string]$Exe,
        [string[]]$Arguments,
        [string]$LogFile
    )
    Write-Host "`n[$StageName] $Exe $($Arguments -join ' ')" -ForegroundColor Green
    $sw = [System.Diagnostics.Stopwatch]::StartNew()

    # Capture stdout + stderr to both log file and inspection buffer
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $output = & $Exe @Arguments 2>&1
    $exitCode = $LASTEXITCODE
    $ErrorActionPreference = $prevEap

    $sw.Stop()
    $outputLines = $output | ForEach-Object { $_.ToString() }
    Set-Content -Path $LogFile -Value $outputLines -Encoding UTF8

    if ($exitCode -ne 0) {
        Write-Host "[$StageName] FAILED (exit code $exitCode) in $([math]::Round($sw.Elapsed.TotalSeconds, 2))s" -ForegroundColor Red
        Write-Host "--- Key Errors from $StageName ---" -ForegroundColor Red
        $errLines = $outputLines | Where-Object { $_ -match "ERROR:|FATAL|Exception" }
        if ($errLines) {
            $errLines | ForEach-Object { Write-Host $_ -ForegroundColor Red }
        } else {
            ($outputLines | Select-Object -Last 30) | ForEach-Object { Write-Host $_ -ForegroundColor Red }
        }
        Write-Host "Full log: $LogFile" -ForegroundColor Yellow
        throw "ISE stage '$StageName' failed with exit code $exitCode."
    }

    $warnCount = @($outputLines | Where-Object { $_ -match "^WARNING:" }).Count
    Write-Host "[$StageName] OK ($([math]::Round($sw.Elapsed.TotalSeconds, 2))s, $warnCount warnings)" -ForegroundColor DarkGreen
}

# ------------------------------------------------------------------------------
# Execute full 6-stage ISE CLI pipeline inside build/<Target>
# ------------------------------------------------------------------------------
$totalSw = [System.Diagnostics.Stopwatch]::StartNew()
Push-Location $BuildDir
try {
    # 1. XST Synthesis
    Invoke-IseStage -StageName "1/6 XST" -Exe "xst.exe" `
        -Arguments @("-intstyle", "ise", "-ifn", "$Target.xst", "-ofn", "$Target.syr") `
        -LogFile (Join-Path $BuildDir "${Target}_xst_cli.log")

    # 2. NGDBuild Translate
    Invoke-IseStage -StageName "2/6 NGDBUILD" -Exe "ngdbuild.exe" `
        -Arguments @("-intstyle", "ise", "-dd", "_ngo", "-nt", "timestamp", "-uc", $UcfAbs, "-p", $Part, "$Target.ngc", "$Target.ngd") `
        -LogFile (Join-Path $BuildDir "${Target}_ngdbuild_cli.log")

    # 3. MAP
    Invoke-IseStage -StageName "3/6 MAP" -Exe "map.exe" `
        -Arguments @("-intstyle", "ise", "-p", $Part, "-w", "-logic_opt", "off", "-ol", "high", "-t", "1", "-xt", "0", "-register_duplication", "off", "-r", "4", "-global_opt", "off", "-mt", "off", "-ir", "off", "-pr", "off", "-lc", "off", "-power", "off", "-o", "${Target}_map.ncd", "$Target.ngd", "$Target.pcf") `
        -LogFile (Join-Path $BuildDir "${Target}_map_cli.log")

    # 4. PAR (Place & Route)
    Invoke-IseStage -StageName "4/6 PAR" -Exe "par.exe" `
        -Arguments @("-w", "-intstyle", "ise", "-ol", "high", "-mt", "off", "${Target}_map.ncd", "$Target.ncd", "$Target.pcf") `
        -LogFile (Join-Path $BuildDir "${Target}_par_cli.log")

    # 5. TRCE (Static Timing Analysis)
    Invoke-IseStage -StageName "5/6 TRCE" -Exe "trce.exe" `
        -Arguments @("-intstyle", "ise", "-v", "3", "-s", "2", "-n", "3", "-fastpaths", "-xml", "$Target.twx", "$Target.ncd", "-o", "$Target.twr", "$Target.pcf") `
        -LogFile (Join-Path $BuildDir "${Target}_trce_cli.log")

    # 6. BITGEN (Bitstream Generation)
    Invoke-IseStage -StageName "6/6 BITGEN" -Exe "bitgen.exe" `
        -Arguments @("-intstyle", "ise", "-w", "-g", "StartupClk:Cclk", "$Target.ncd", "$Target.bit", "$Target.pcf") `
        -LogFile (Join-Path $BuildDir "${Target}_bitgen_cli.log")
}
finally {
    Pop-Location
}
$totalSw.Stop()

# ------------------------------------------------------------------------------
# Parse MAP (.mrp) and TRCE (.twr) Reports for Summary
# ------------------------------------------------------------------------------
$MrpPath = Join-Path $BuildDir "${Target}_map.mrp"
$TwrPath = Join-Path $BuildDir "$Target.twr"
$BitPath = Join-Path $BuildDir "$Target.bit"

function Get-MrpMetric {
    param([string[]]$Lines, [string]$Pattern)
    $m = $Lines | Where-Object { $_ -match $Pattern } | Select-Object -First 1
    if ($m) { return ($m.Trim() -replace "\s{2,}", " ") }
    return "N/A"
}

$mrpLines = if (Test-Path $MrpPath) { Get-Content $MrpPath } else { @() }
$twrLines = if (Test-Path $TwrPath) { Get-Content $TwrPath } else { @() }

$sliceRegs = Get-MrpMetric $mrpLines "Number of Slice Registers:"
$sliceLuts = Get-MrpMetric $mrpLines "Number of Slice LUTs:"
$ramb16    = Get-MrpMetric $mrpLines "Number of RAMB16BWERs:"
$ramb8     = Get-MrpMetric $mrpLines "Number of RAMB8BWERs:"
$dsp48     = Get-MrpMetric $mrpLines "Number of DSP48A1s:"
$iobs      = Get-MrpMetric $mrpLines "Number of bonded IOBs:"
$dcms      = Get-MrpMetric $mrpLines "Number of DCM/DCM_CLKGENs:"
$plls      = Get-MrpMetric $mrpLines "Number of PLL_ADVs:"
$bufplls   = Get-MrpMetric $mrpLines "Number of BUFPLLs:"
$oserdes   = Get-MrpMetric $mrpLines "Number of OSERDES2s:"

$timingScore = $null
$timingErrors = $null
$twrSummaryLine = $twrLines | Where-Object { $_ -match "Timing errors:\s*(\d+)\s+Score:\s*(\d+)" } | Select-Object -First 1
if ($twrSummaryLine -and ($twrSummaryLine -match "Timing errors:\s*(\d+)\s+Score:\s*(\d+)")) {
    $timingErrors = [int]$Matches[1]
    $timingScore  = [int]$Matches[2]
} else {
    $ParPath = Join-Path $BuildDir "$Target.par"
    if (Test-Path $ParPath) {
        $parScoreLine = Get-Content $ParPath | Where-Object { $_ -match "Timing Score:\s*(\d+)" } | Select-Object -First 1
        if ($parScoreLine -and ($parScoreLine -match "Timing Score:\s*(\d+)")) {
            $timingScore = [int]$Matches[1]
        }
    }
}
$allMet = ($twrLines | Where-Object { $_ -match "All constraints were met\." } | Select-Object -First 1) -ne $null
$minPeriodLine = $twrLines | Where-Object { $_ -match "Minimum period:" } | Select-Object -Last 1
$minPeriodText = if ($minPeriodLine) { ($minPeriodLine.Trim() -replace "\{\d+\}", "" -replace "\s{2,}", " ") } else { $null }

Write-Host "`n========================================================================" -ForegroundColor Cyan
Write-Host " BUILD SUMMARY ($Target) | Elapsed: $([math]::Round($totalSw.Elapsed.TotalSeconds, 2))s" -ForegroundColor Cyan
Write-Host "========================================================================" -ForegroundColor Cyan
Write-Host "  $sliceLuts"
Write-Host "  $sliceRegs"
Write-Host "  $ramb16"
Write-Host "  $ramb8"
Write-Host "  $dsp48"
Write-Host "  $iobs"
if ($dcms    -ne "N/A") { Write-Host "  $dcms" }
if ($plls    -ne "N/A") { Write-Host "  $plls" }
if ($bufplls -ne "N/A") { Write-Host "  $bufplls" }
if ($oserdes -ne "N/A") { Write-Host "  $oserdes" }
Write-Host "------------------------------------------------------------------------" -ForegroundColor DarkGray

if ($null -eq $timingScore) {
    Write-Host "  Timing Score : UNKNOWN (check $TwrPath)" -ForegroundColor Yellow
} elseif ($timingScore -eq 0 -and $allMet) {
    $errNote = if ($null -ne $timingErrors) { "$timingErrors timing errors; " } else { "" }
    Write-Host "  Timing Score : 0 (${errNote}All constraints were met)" -ForegroundColor Green
} else {
    Write-Host "  Timing Score : $timingScore (TIMING VIOLATION! Check $TwrPath)" -ForegroundColor Red
}
if ($minPeriodText) {
    Write-Host "  Timing Stat  : $minPeriodText"
}

if (Test-Path $BitPath) {
    $bitSize = (Get-Item $BitPath).Length
    Write-Host "  Bitstream    : $BitPath ($bitSize bytes)" -ForegroundColor Green
} else {
    Write-Error "Expected bitstream was not created: $BitPath"
    exit 1
}
Write-Host "========================================================================" -ForegroundColor Cyan

if ($null -ne $timingScore -and $timingScore -ne 0) {
    Write-Error "Build completed with non-zero Timing Score ($timingScore). Failing per Verification-First policy."
    exit 2
}
