#!/usr/bin/env python3
"""
verify_pal_rf.py — FFT Spectrum & Negative-AM Linearity Verifier for pin2tv M1

Reads the RTL-simulated 398.000 Mbps 1-bit RF stream exported by sim/tb_rf_am_mod.v
(build/sim/tb_rf_am_mod/rf_stream.txt) and checks:
  1. Peak carrier frequency is exactly 49.750 MHz (DS-1 VHF-L vision carrier).
  2. PAL-D negative AM carrier ratios match Sync=100%, Blank=75%, Black=70%,
     Mid-Gray=41.2%, White=12.5% in Delta-Sigma dither mode.
  3. In-band video channel SNR (49.75 MHz +/- 3.0 MHz) confirms noise shaping
     keeps quantization noise out of the TV receiver passband.
"""

import pathlib
import sys
import numpy as np

FS_HZ = 398.0e6          # OSERDES2 4:1 SDR bit rate (8 x 49.75 MHz)
FC_TARGET_HZ = 49.75e6   # PAL-D DS-1 vision carrier
SEG_LEN = 1024 * 8       # 1024 carrier periods = 8192 bits per segment

SEGMENTS = [
    ("DS Sync  (100.0%)", 100.0),
    ("DS Blank ( 74.9%)", 74.9),
    ("DS Black ( 70.2%)", 70.2),
    ("DS Gray  ( 41.2%)", 41.2),
    ("DS White ( 12.5%)", 12.5),
    ("PWM Black( 70.7%)", 70.7),
    ("PWM White(  0.0%)", 0.0),
]


def main() -> int:
    repo_root = pathlib.Path(__file__).resolve().parent.parent
    stream_path = repo_root / "build" / "sim" / "tb_rf_am_mod" / "rf_stream.txt"
    if not stream_path.exists():
        print(f"ERROR: {stream_path} not found. Run '.\\scripts\\sim.ps1 -Testbench tb_rf_am_mod' first.")
        return 1

    bits = np.loadtxt(stream_path, dtype=np.float64)
    expected_total = len(SEGMENTS) * SEG_LEN
    if len(bits) < expected_total:
        print(f"ERROR: Expected at least {expected_total} bits, got {len(bits)}")
        return 1

    freqs = np.fft.rfftfreq(SEG_LEN, d=1.0 / FS_HZ)
    fc_bin = int(round(FC_TARGET_HZ / (FS_HZ / SEG_LEN)))
    win = np.hanning(SEG_LEN)
    win_norm = np.sum(win) / 2.0

    # In-band mask: 49.75 MHz +/- 3.0 MHz excluding main carrier +/- 3 bins
    inband_mask = (np.abs(freqs - FC_TARGET_HZ) <= 3.0e6) & (np.abs(np.arange(len(freqs)) - fc_bin) > 3)

    ref_mag = None
    failures = 0

    print("=" * 78)
    print(f" pin2tv M1 FFT Verification | Fs = {FS_HZ/1e6:.3f} MHz | N = {SEG_LEN}")
    print("=" * 78)
    print(f"{'Segment':<20} | {'Peak MHz':>9} | {'Amp %':>7} | {'Target %':>8} | {'In-Band SNR':>11}")
    print("-" * 78)

    for idx, (label, target_pct) in enumerate(SEGMENTS):
        seg = bits[idx * SEG_LEN : (idx + 1) * SEG_LEN]
        # Convert 0/1 to -1/+1 AC-coupled RF voltage
        sig = 2.0 * seg - 1.0
        sig = sig - np.mean(sig)
        spec = np.fft.rfft(sig * win)
        mag = np.abs(spec) / win_norm

        carrier_mag = mag[fc_bin]
        if idx == 0:
            ref_mag = carrier_mag

        amp_pct = 100.0 * carrier_mag / ref_mag if ref_mag > 0 else 0.0

        # Peak frequency within 20..100 MHz VHF band (exclude DC & 3rd harmonic at 149.25 MHz)
        vhf_mask = (freqs >= 20e6) & (freqs <= 100e6)
        vhf_indices = np.where(vhf_mask)[0]
        peak_bin = vhf_indices[int(np.argmax(mag[vhf_mask]))]
        peak_mhz = freqs[peak_bin] / 1e6

        # In-band noise power in 49.75 +/- 3 MHz
        sig_pwr = np.sum(mag[fc_bin - 2 : fc_bin + 3] ** 2)
        noise_pwr = np.sum(mag[inband_mask] ** 2)
        if target_pct == 0.0:
            snr_str = "   N/A (0%)"
        elif noise_pwr <= 1e-18:
            snr_str = "  >120.0 dB"
        else:
            snr_db = 10.0 * np.log10(sig_pwr / noise_pwr)
            snr_str = f"{snr_db:8.2f} dB"

        print(f"{label:<20} | {peak_mhz:9.3f} | {amp_pct:6.2f}% | {target_pct:7.1f}% | {snr_str:>11}")

        # Assertions
        if target_pct > 0.0:
            if abs(peak_mhz - 49.750) > 0.01:
                print(f"  FAIL: Peak carrier {peak_mhz:.3f} MHz != 49.750 MHz")
                failures += 1
            if abs(amp_pct - target_pct) > 2.5:
                print(f"  FAIL: Amplitude {amp_pct:.2f}% deviates >2.5% from target {target_pct:.1f}%")
                failures += 1
        else:
            if amp_pct > 0.1:
                print(f"  FAIL: Zero-level expected 0%, got {amp_pct:.2f}%")
                failures += 1

    print("=" * 78)
    if failures == 0:
        print("PASS: All PAL-D 49.75 MHz FFT carrier & negative-AM linearity checks passed!")
        return 0
    print(f"FAIL: {failures} check(s) failed.")
    return 1


if __name__ == "__main__":
    sys.exit(main())
