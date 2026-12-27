#!/usr/bin/env python3
"""
verify_pal_rf.py — Dual-Carrier PAL-D/K RF FFT Verifier (VHF DS-1 & UHF DS-13)

Modes:
  --mode vhf (default): 398.000 Mbps 1st-Nyquist VHF DS-1 (49.750 MHz Vision + 56.250 MHz Audio)
  --mode uhf          : 377.000 Mbps 3rd-Nyquist UHF DS-13 (471.250 MHz Vision + 477.750 MHz Audio)
                        with exact Zero-Order Hold (ZOH) sinc(f/fs) attenuation weighting.
"""

import argparse
import pathlib
import sys
import numpy as np


def run_vhf(repo_root: pathlib.Path) -> int:
    fs_hz = 398.0e6
    fv_hz = 49.75e6
    seg_len = 2048 * 8

    segments = [
        ("DS Sync  (100.0%)", 100.0, True,  56.250, True),
        ("DS Blank ( 74.9%)", 74.9,  True,  56.250, True),
        ("DS Black ( 70.2%)", 70.2,  True,  56.250, True),
        ("DS Gray  ( 41.2%)", 41.2,  True,  56.250, True),
        ("DS White ( 12.5%)", 12.5,  True,  56.250, True),
        ("DS FM+36k( 70.2%)", 70.2,  True,  56.286, True),
        ("PWM Black( 70.7%)", 70.7,  False, 0.0,    False),
        ("PWM White(  0.0%)", 0.0,   False, 0.0,    False),
    ]

    stream_path = repo_root / "build" / "sim" / "tb_rf_am_mod" / "rf_stream.txt"
    if not stream_path.exists():
        print(f"ERROR: {stream_path} not found. Run '.\\scripts\\sim.ps1 -Testbench tb_rf_am_mod' first.")
        return 1

    bits = np.loadtxt(stream_path, dtype=np.float64)
    freqs = np.fft.rfftfreq(seg_len, d=1.0 / fs_hz)
    fv_bin = int(round(fv_hz / (fs_hz / seg_len)))
    win = np.hanning(seg_len)
    win_norm = np.sum(win) / 2.0

    a_band = (freqs >= 56.0e6) & (freqs <= 56.5e6)
    a_indices = np.where(a_band)[0]
    v_noise_mask = (np.abs(freqs - fv_hz) <= 2.5e6) & (np.abs(np.arange(len(freqs)) - fv_bin) > 4)

    ref_v_mag = None
    failures = 0

    print("=" * 94)
    print(f" pin2tv VHF DS-1 FFT Verification | Fs = {fs_hz/1e6:.3f} MHz | N = {seg_len}")
    print("=" * 94)
    print(f"{'Segment':<18} | {'V-Peak':>8} | {'V-Amp%':>7} | {'V-SNR':>8} | {'A-Peak':>9} | {'A/Sync':>8}")
    print("-" * 94)

    for idx, (label, target_pct, has_audio, fa_target_mhz, is_ds) in enumerate(segments):
        seg = bits[idx * seg_len : (idx + 1) * seg_len]
        sig = (2.0 * seg - 1.0)
        sig = sig - np.mean(sig)
        mag = np.abs(np.fft.rfft(sig * win)) / win_norm

        v_search = (freqs >= 48.75e6) & (freqs <= 50.75e6)
        v_idx = np.where(v_search)[0][int(np.argmax(mag[v_search]))]
        v_peak_mhz = freqs[v_idx] / 1e6
        v_mag = mag[fv_bin]
        if idx == 0:
            ref_v_mag = v_mag

        norm_denom = ref_v_mag if is_ds else (4.0 / np.pi)
        v_amp_pct = 100.0 * v_mag / norm_denom if norm_denom > 0 else 0.0
        v_sig_pwr = np.sum(mag[fv_bin - 3 : fv_bin + 4] ** 2)
        v_noi_pwr = np.sum(mag[v_noise_mask] ** 2)
        v_snr_str = "   N/A" if target_pct == 0.0 else f"{10*np.log10(v_sig_pwr/(v_noi_pwr+1e-18)):5.1f} dB"

        a_bin = a_indices[int(np.argmax(mag[a_band]))]
        y0, y1, y2 = mag[a_bin - 1], mag[a_bin], mag[a_bin + 1]
        denom = (y0 - 2.0 * y1 + y2)
        delta = 0.5 * (y0 - y2) / denom if abs(denom) > 1e-15 else 0.0
        a_peak_mhz = (a_bin + delta) * (fs_hz / seg_len) / 1e6
        a_db = 20.0 * np.log10((mag[a_bin] + 1e-12) / ref_v_mag)

        a_peak_str = f"{a_peak_mhz:6.3f}MHz" if has_audio else "      ---"
        a_db_str = f"{a_db:5.1f} dB" if has_audio else "     ---"
        print(f"{label:<18} | {v_peak_mhz:5.3f}MHz | {v_amp_pct:6.2f}% | {v_snr_str:>8} | {a_peak_str:>9} | {a_db_str:>8}")

        if target_pct > 0.0 and (abs(v_peak_mhz - 49.750) > 0.03 or abs(v_amp_pct - target_pct) > 3.0):
            failures += 1
        if has_audio and (abs(a_peak_mhz - fa_target_mhz) > 0.02 or not (-16.0 <= a_db <= -8.0)):
            failures += 1

    print("=" * 94)
    print("PASS: VHF DS-1 verified!" if failures == 0 else f"FAIL: {failures} check(s) failed.")
    return 0 if failures == 0 else 1


def run_uhf(repo_root: pathlib.Path) -> int:
    fs_hz = 377.0e6
    fv_if = 94.25e6
    fv_rf = fs_hz + fv_if  # 471.250 MHz (3rd Nyquist, no spectral inversion)
    seg_len = 16384

    # (label, target_v_pct, has_audio, fa_target_mhz, mode_kind)
    segments = [
        ("DS Sync   (100.0%)", 100.0, True,  477.750, "ds"),
        ("DS Blank  ( 74.9%)", 74.9,  True,  477.750, "ds"),
        ("DS Black  ( 70.2%)", 70.2,  True,  477.750, "ds"),
        ("DS Gray   ( 41.2%)", 41.2,  True,  477.750, "ds"),
        ("DS White  ( 12.5%)", 12.5,  True,  477.750, "ds"),
        ("DS FM+34k ( 70.2%)", 70.2,  True,  477.784, "ds"),
        ("CAr Sync  ( 1100 )", 100.0, False, 0.0,     "car_ref"),
        ("CAr Black ( 0100 )", 70.7,  False, 0.0,     "car"),
        ("CAr White ( 0000 )", 0.0,   False, 0.0,     "car"),
    ]

    stream_path = repo_root / "build" / "sim" / "tb_pal_uhf" / "rf_uhf_stream.txt"
    if not stream_path.exists():
        print(f"ERROR: {stream_path} not found. Run '.\\scripts\\sim.ps1 -Testbench tb_pal_uhf' first.")
        return 1

    bits = np.loadtxt(stream_path, dtype=np.float64)
    if len(bits) < len(segments) * seg_len:
        print(f"ERROR: Expected {len(segments)*seg_len} bits, got {len(bits)}")
        return 1

    freqs_if = np.fft.rfftfreq(seg_len, d=1.0 / fs_hz)
    freqs_rf = fs_hz + freqs_if  # 3rd Nyquist Zone: [377.0 .. 565.5 MHz]
    zoh_sinc = np.abs(np.sinc(freqs_rf / fs_hz))
    fv_bin = int(round(fv_if / (fs_hz / seg_len)))
    win = np.hanning(seg_len)
    win_norm = np.sum(win) / 2.0

    a_band = (freqs_rf >= 477.5e6) & (freqs_rf <= 478.0e6)
    a_indices = np.where(a_band)[0]
    v_noise_mask = (np.abs(freqs_rf - fv_rf) <= 2.5e6) & (np.abs(np.arange(len(freqs_rf)) - fv_bin) > 4)

    ref_ds_mag = None
    ref_car_mag = None
    failures = 0

    print("=" * 102)
    print(f" pin2tv UHF DS-13 3rd-Nyquist FFT (incl. ZOH sinc) | Fs = {fs_hz/1e6:.3f} MHz | N = {seg_len}")
    print("=" * 102)
    print(f"{'Segment':<19} | {'V-Peak':>9} | {'V-Amp%':>7} | {'V-SNR':>8} | {'A-Peak':>10} | {'A/Sync':>8} | {'Note'}")
    print("-" * 102)

    for idx, (label, target_pct, has_audio, fa_target_mhz, kind) in enumerate(segments):
        seg = bits[idx * seg_len : (idx + 1) * seg_len]
        sig = 2.0 * seg - 1.0
        sig = sig - np.mean(sig)
        mag_rf = (np.abs(np.fft.rfft(sig * win)) / win_norm) * zoh_sinc

        v_search = (freqs_rf >= 470.25e6) & (freqs_rf <= 472.25e6)
        v_idx = np.where(v_search)[0][int(np.argmax(mag_rf[v_search]))]
        v_peak_mhz = freqs_rf[v_idx] / 1e6
        v_mag = mag_rf[fv_bin]

        if kind == "ds" and ref_ds_mag is None:
            ref_ds_mag = v_mag
        if kind == "car_ref":
            ref_car_mag = v_mag

        denom_v = ref_ds_mag if kind == "ds" else ref_car_mag
        v_amp_pct = 100.0 * v_mag / denom_v if denom_v and denom_v > 0 else 0.0

        v_sig_pwr = np.sum(mag_rf[fv_bin - 3 : fv_bin + 4] ** 2)
        v_noi_pwr = np.sum(mag_rf[v_noise_mask] ** 2)
        v_snr_str = "   N/A" if target_pct == 0.0 else f"{10*np.log10(v_sig_pwr/(v_noi_pwr+1e-18)):5.1f} dB"

        a_bin = a_indices[int(np.argmax(mag_rf[a_band]))]
        y0, y1, y2 = mag_rf[a_bin - 1], mag_rf[a_bin], mag_rf[a_bin + 1]
        d = (y0 - 2.0 * y1 + y2)
        delta = 0.5 * (y0 - y2) / d if abs(d) > 1e-15 else 0.0
        a_peak_mhz = (fs_hz + (a_bin + delta) * (fs_hz / seg_len)) / 1e6
        a_db = 20.0 * np.log10((mag_rf[a_bin] + 1e-12) / ref_ds_mag)

        a_peak_str = f"{a_peak_mhz:7.3f}MHz" if has_audio else "       ---"
        a_db_str = f"{a_db:5.1f} dB" if has_audio else "     ---"
        note = ""
        if kind == "car_ref":
            boost_db = 20.0 * np.log10(ref_car_mag / ref_ds_mag)
            note = f"{boost_db:+.2f} dB vs DS-Sync"
            if boost_db < 2.0:
                print(f"  FAIL: Expected CAr-On boost >= +2.0 dB, got {boost_db:+.2f} dB")
                failures += 1

        print(
            f"{label:<19} | {v_peak_mhz:6.3f}MHz | {v_amp_pct:6.2f}% | {v_snr_str:>8} | "
            f"{a_peak_str:>10} | {a_db_str:>8} | {note}"
        )

        if target_pct > 0.0:
            if abs(v_peak_mhz - 471.250) > 0.03:
                print(f"  FAIL: Vision peak {v_peak_mhz:.3f} MHz != 471.250 MHz")
                failures += 1
            if abs(v_amp_pct - target_pct) > 2.5:
                print(f"  FAIL: Vision amp {v_amp_pct:.2f}% deviates >2.5% from {target_pct:.1f}%")
                failures += 1
        elif v_amp_pct > 0.1:
            print(f"  FAIL: White OOK expected 0.0%, got {v_amp_pct:.2f}%")
            failures += 1

        if has_audio:
            if abs(a_peak_mhz - fa_target_mhz) > 0.02:
                print(f"  FAIL: Audio peak {a_peak_mhz:.3f} MHz != {fa_target_mhz:.3f} MHz")
                failures += 1
            if not (-14.5 <= a_db <= -9.5):
                print(f"  FAIL: Audio level {a_db:.1f} dB outside [-14.5, -9.5] dB PAL-D/K spec")
                failures += 1

    print("=" * 102)
    if failures == 0:
        print("PASS: UHF DS-13 471.250 MHz Vision AM + 477.750 MHz (+6.5 MHz PAL-D/K) FM Audio verified!")
        return 0
    print(f"FAIL: {failures} check(s) failed.")
    return 1


def main() -> int:
    parser = argparse.ArgumentParser(description="pin2tv PAL-D/K RF FFT Verifier")
    parser.add_argument("--mode", choices=["vhf", "uhf"], default="vhf")
    args = parser.parse_args()
    repo_root = pathlib.Path(__file__).resolve().parent.parent
    return run_uhf(repo_root) if args.mode == "uhf" else run_vhf(repo_root)


if __name__ == "__main__":
    sys.exit(main())
