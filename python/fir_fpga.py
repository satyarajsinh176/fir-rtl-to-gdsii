



#!/usr/bin/env python3
"""
PC <-> Nexys A7 FIR demo.
  1. generate a clean motor-vibration signal (50/150/300 Hz) + 1 kHz tone + random noise
  2. quantise to Q1.15 and send over UART (2 bytes/sample, big-endian)
  3. read the filtered samples back
  4. compare against a bit-exact software golden model and plot

  python fir_fpga.py --port COM5            # real board (Linux: /dev/ttyUSB1)
  python fir_fpga.py --simulate             # no board: use the golden model only
"""
import argparse, struct, time
import numpy as np
import matplotlib.pyplot as plt

FS = 4000
H = np.array([39, 43, -38, -179, -222, 0, 428, 676, 292, -734, -1663, -1328, 992, 4790,
              8370, 9838, 8370, 4790, 992, -1328, -1663, -734, 292, 676, 428, 0, -222,
              -179, -38, 43, 39], dtype=np.int64)
GROUP_DELAY = (len(H) - 1) // 2          # 15 samples


def make_signal(n=2000, seed=0):
    rng = np.random.default_rng(seed)
    t = np.arange(n) / FS
    clean = (0.25 * np.sin(2*np.pi*50*t) + 0.15 * np.sin(2*np.pi*150*t)
             + 0.10 * np.sin(2*np.pi*300*t))
    noisy = clean + 0.20 * np.sin(2*np.pi*1000*t) + 0.05 * rng.standard_normal(n)
    q = lambda v: np.clip(np.round(v * 32768), -32768, 32767).astype(np.int16)
    return t, q(clean), q(noisy)


def golden_fir(x):
    """Bit-exact model of fir_symmetric.v (zero initial state, round, saturate)."""
    acc = np.convolve(x.astype(np.int64), H)[:len(x)]
    y = (acc + (1 << 14)) >> 15
    return np.clip(y, -32768, 32767).astype(np.int16)


def send_verdict(port, baud, ok):
    """Tell the board the verification result so it can show PASS / FAIL on the 7-segment display.
    Reserved 16-bit frames: 0x8000 = PASS, 0x8001 = FAIL (they are not filtered as samples)."""
    import serial
    with serial.Serial(port, baud, timeout=1) as ser:
        ser.write(struct.pack(">H", 0x8000 if ok else 0x8001))
        ser.flush()


def run_fpga(port, baud, x, chunk=128):
    import serial
    if np.any(x <= -32767):
        raise ValueError("samples -32768 and -32767 are reserved for board commands")
    ser = serial.Serial(port, baud, timeout=3)
    time.sleep(0.1); ser.reset_input_buffer()
    # Flush: the FPGA delay line keeps the last 30 samples of the previous run, so push
    # 31 zeros through first (same as pressing CPU RESET) and discard their outputs.
    PRIME = len(H)
    x = np.concatenate([np.zeros(PRIME, dtype=np.int16), x])
    out = []
    for i in range(0, len(x), chunk):
        blk = x[i:i+chunk]
        ser.write(struct.pack(f">{len(blk)}h", *blk))
        raw = ser.read(2 * len(blk))
        if len(raw) != 2 * len(blk):
            raise RuntimeError(f"timeout: got {len(raw)} of {2*len(blk)} bytes "
                               "(check port, baud, reset FPGA with CPU RESET)")
        out += struct.unpack(f">{len(blk)}h", raw)
    ser.close()
    return np.array(out[PRIME:], dtype=np.int16)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port"); ap.add_argument("--baud", type=int, default=115200)
    ap.add_argument("--n", type=int, default=2000)
    ap.add_argument("--simulate", action="store_true")
    a = ap.parse_args()

    t, clean, noisy = make_signal(a.n)
    gold = golden_fir(noisy)
    if a.simulate:
        y = gold
    else:
        if not a.port: ap.error("--port required unless --simulate")
        y = run_fpga(a.port, a.baud, noisy)

    mism = int(np.count_nonzero(y != gold))
    bad = np.flatnonzero(y != gold)
    if len(bad): print(f"first/last mismatching sample index: {bad[0]} / {bad[-1]}  (count {len(bad)})")
    print(f"samples: {len(y)}   mismatches vs golden model: {mism}  "
          f"{'PASS (bit-exact)' if mism == 0 else 'FAIL'}")
    if not a.simulate:
        send_verdict(a.port, a.baud, mism == 0)     # board shows PASS (or FAIL) on its display
        print("verdict sent to the board:", "PASS" if mism == 0 else "FAIL")
    # SNR before / after (filtered output is delayed by 15 samples)
    d = GROUP_DELAY
    ref = clean[:-d].astype(float)
    snr = lambda s, r: 10*np.log10(np.sum(r**2) / np.sum((s - r)**2))
    print(f"SNR in : {snr(noisy[:-d].astype(float), ref):5.1f} dB")
    print(f"SNR out: {snr(y[d:].astype(float), ref):5.1f} dB  (delay-compensated)")

    show_ms = 100                       # time window shown (ms)
    m = slice(0, int(show_ms * FS / 1000)); tm = t[m] * 1e3
    src = "golden model (simulation)" if a.simulate else f"FPGA via {a.port}"

    # ---------- Window 1 : three separate waveforms ----------
    fig1, ax = plt.subplots(3, 1, figsize=(11, 9), sharex=True, sharey=True)
    ax[0].plot(tm, clean[m]/32768, c="green", lw=2)
    ax[0].set_title("1) Ideal signal (50 + 150 + 300 Hz)")
    ax[1].plot(tm, noisy[m]/32768, c="tab:blue", lw=1.2)
    ax[1].set_title("2) Ideal + noise (what is sent to the FPGA)")
    ax[2].plot(tm, y[m]/32768, c="tab:orange", lw=2)
    ax[2].set_title(f"3) Filtered output from {src}  (delayed by 15 samples = 3.75 ms)")
    for x_ in ax: x_.set_ylabel("Amplitude"); x_.grid(alpha=.3)
    ax[2].set_xlabel("Time (ms)")
    fig1.suptitle("Time-domain signals", fontsize=14, fontweight="bold")
    fig1.tight_layout(); fig1.savefig("fir_time_domain.png", dpi=130)

    # ---------- Window 2 : spectrum + magnitude response ----------
    f = np.fft.rfftfreq(len(y), 1/FS); w = np.hanning(len(y))
    sp = lambda s: 20*np.log10(np.abs(np.fft.rfft(s * w)) * 2 / np.sum(w) / 32768 + 1e-9)
    Hf = np.fft.rfft(H / 32768, 8192); ff = np.fft.rfftfreq(8192, 1/FS)

    fig2, bx = plt.subplots(2, 1, figsize=(11, 9))
    bx[0].plot(f, sp(noisy), c="tab:blue", alpha=.7, label="Noisy input")
    bx[0].plot(f, sp(y), c="tab:orange", lw=1.5, label="Filter output")
    bx[0].axvline(400, c="g", ls="--"); bx[0].axvline(800, c="r", ls="--")
    bx[0].set(title="Spectrum", xlabel="Frequency (Hz)", ylabel="Magnitude (dBFS)", xlim=(0, 2000))
    bx[0].legend(); bx[0].grid(alpha=.3)
    bx[1].plot(ff, 20*np.log10(np.abs(Hf) + 1e-9), lw=2)
    bx[1].axvline(400, c="g", ls="--", label="Passband edge 400 Hz")
    bx[1].axvline(800, c="r", ls="--", label="Stopband edge 800 Hz")
    bx[1].set(title="Filter magnitude response", xlabel="Frequency (Hz)", ylabel="Gain (dB)",
              xlim=(0, 2000), ylim=(-100, 5))
    bx[1].legend(); bx[1].grid(alpha=.3)
    fig2.suptitle("Frequency domain", fontsize=14, fontweight="bold")
    fig2.tight_layout(); fig2.savefig("fir_frequency_domain.png", dpi=130)
    plt.show()                           # opens both windows

    np.savetxt("noisy_q15.txt", noisy, fmt="%d"); np.savetxt("filtered_q15.txt", y, fmt="%d")


if __name__ == "__main__":
    main()