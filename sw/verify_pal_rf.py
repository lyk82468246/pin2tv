#!/usr/bin/env python3
"""
verify_pal_rf.py — Dual-Carrier (49.75 MHz Vision AM + 56.25 MHz FM Audio) FFT Verifier

Reads the RTL-simulated 398.000 Mbps 1-bit RF stream exported by sim/tb_rf_am_mod.v
(build/sim/tb_rf_am_mod/rf_stream.txt) and checks:
  1. Vision carrier sits at 49.750 MHz with accurate PAL-D negative AM ratios
     (Sync=100%, Blank=75%, Black=70%, Gray=41.2%, White=12.5%).
  2. Audio carrier sits at 56.250 MHz (+6.500 MHz PAL-D/K intercarrier spacing)
     at ~ -10 to -14 dB below Sync peak, and shifts cleanly to ~56.286 MHz under
     +36.15 kHz FM deviation.
"""

import pathlib
import sys
import numpy as np

FS_HZ = 398.0e6
FV_HZ = 49.75e6
FA_HZ = 56.25e6
SEG_LEN = 2048 * 8  # 16,384 bits => 24.29 kHz FFT bin spacing

SEGMENTS = [
    ("DS Sync  (100.0%)", 100.0, True,  56.250, True),
    ("DS Blank ( 74.9%)", 74.9,  True,  56.250, True),
    ("DS Black ( 70.2%)", 70.2,  True,  56.250, True),
    ("DS Gray  ( 41.2%)", 41.2,  True,  56.250, True),
    ("DS White ( 12.5%)", 12.5,  True,  56.250, True),
    ("DS FM+36k( 70.2%)", 70.2,  True,  56.286, True),
    ("PWM Black( 70.7%)", 70.7,  False, 0.0,    False),
    ("PWM White(  0.0%)", 0.0,   False, 0.0,    False),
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
    fv_bin = int(round(FV_HZ / (FS_HZ / SEG_LEN)))
    win = np.hanning(SEG_LEN)
    win_norm = np.sum(win) / 2.0

    # Audio search band: 56.0 .. 56.5 MHz
    a_band = (freqs >= 56.0e6) & (freqs <= 56.5e6)
    a_indices = np.where(a_band)[0]

    # Vision in-band noise mask: 49.75 +/- 2.5 MHz excluding carrier +/- 4 bins
    v_noise_mask = (np.abs(freqs - FV_HZ) <= 2.5e6) & (np.abs(np.arange(len(freqs)) - fv_bin) > 4)

    ref_v_mag = None
    failures = 0

    print("=" * 94)
    print(f" pin2tv Dual-Carrier FFT Verification | Fs = {FS_HZ/1e6:.3f} MHz | N = {SEG_LEN}")
    print("=" * 94)
    print(
        f"{'Segment':<18} | {'V-Peak':>8} | {'V-Amp%':>7} | {'V-SNR':>8} | "
        f"{'A-Peak':>9} | {'A/Sync':>8}"
    )
    print("-" * 94)

    for idx, (label, target_pct, has_audio, fa_target_mhz, is_ds) in enumerate(SEGMENTS):
        seg = bits[idx * SEG_LEN : (idx + 1) * SEG_LEN]
        sig = 2.0 * seg - 1.0
        sig = sig - np.mean(sig)
        spec = np.fft.rfft(sig * win)
        mag = np.abs(spec) / win_norm

        # Vision peak near 49.75 MHz (+/- 1 MHz)
        v_search = (freqs >= 48.75e6) & (freqs <= 50.75e6)
        v_idx = np.where(v_search)[0][int(np.argmax(mag[v_search]))]
        v_peak_mhz = freqs[v_idx] / 1e6
        v_mag = mag[fv_bin]
        if idx == 0:
            ref_v_mag = v_mag

        # PWM mode runs full-scale square wave (4/pi = 1.2732); DS mode runs backed-off (ref_v_mag)
        norm_denom = ref_v_mag if is_ds else (4.0 / np.pi)
        v_amp_pct = 100.0 * v_mag / norm_denom if norm_denom > 0 else 0.0
        v_sig_pwr = np.sum(mag[fv_bin - 3 : fv_bin + 4] ** 2)
        v_noi_pwr = np.sum(mag[v_noise_mask] ** 2)
        v_snr_str = "   N/A" if target_pct == 0.0 else f"{10*np.log10(v_sig_pwr/(v_noi_pwr+1e-18)):5.1f} dB"

        # Audio peak near 56.25 MHz (parabolic interpolation for sub-bin accuracy)
        a_pk_local = int(np.argmax(mag[a_band]))
        a_bin = a_indices[a_pk_local]
        if 0 < a_bin < len(mag) - 1:
            y0, y1, y2 = mag[a_bin - 1], mag[a_bin], mag[a_bin + 1]
            denom = (y0 - 2.0 * y1 + y2)
            delta = 0.5 * (y0 - y2) / denom if abs(denom) > 1e-15 else 0.0
        else:
            delta = 0.0
        a_peak_mhz = (a_bin + delta) * (FS_HZ / SEG_LEN) / 1e6
        a_mag = mag[a_bin]
        a_db = 20.0 * np.log10((a_mag + 1e-12) / ref_v_mag)

        a_peak_str = f"{a_peak_mhz:6.3f}MHz" if has_audio else "      ---"
        a_db_str = f"{a_db:5.1f} dB" if has_audio else "     ---"

        print(
            f"{label:<18} | {v_peak_mhz:5.3f}MHz | {v_amp_pct:6.2f}% | {v_snr_str:>8} | "
            f"{a_peak_str:>9} | {a_db_str:>8}"
        )

        # Assertions
        if target_pct > 0.0:
            if abs(v_peak_mhz - 49.750) > 0.03:
                print(f"  FAIL: Vision carrier {v_peak_mhz:.3f} MHz != 49.750 MHz")
                failures += 1
            if abs(v_amp_pct - target_pct) > 3.0:
                print(f"  FAIL: Vision amp {v_amp_pct:.2f}% deviates >3% from {target_pct:.1f}%")
                failures += 1
        if has_audio:
            if abs(a_peak_mhz - fa_target_mhz) > 0.02:
                print(f"  FAIL: Audio carrier {a_peak_mhz:.3f} MHz != {fa_target_mhz:.3f} MHz")
                failures += 1
            if not (-16.0 <= a_db <= -8.0):
                print(f"  FAIL: Audio carrier level {a_db:.1f} dB outside [-16, -8] dB PAL-D/K spec")
                failures += 1

    print("=" * 94)
    if failures == 0:
        print("PASS: Dual-carrier 49.75 MHz Vision AM + 56.25 MHz (+6.5 MHz) FM Audio verified!")
        return 0
    print(f"FAIL: {failures} check(s) failed.")
    return 1


if __name__ == "__main__":
    sys.exit(main())
