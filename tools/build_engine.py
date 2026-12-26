"""Cuts the V8 loops in assets/engine: python3 tools/build_engine.py <folder with the raw recordings> [out folder]
Needs numpy and ffmpeg; only to change the engine, not to play or build. Prints the numbers for ENGINE_LOOPS in 00_core.js.
All CC0, save each as <name>.mp3:  gt1, gt3, gt4, gt9  Mustang GT500 by VacekH, freesound.org/s/205501, /205505, /205506, /205511
                                   stang85             Ford Mustang (1985) by lmbubec, freesound.org/s/119449
Each loop is one long stretch at steady revs, evened out in pitch and level and joined once, where the waves already line up."""
import os, subprocess, sys
import numpy as np

SR, PAD, XF = 32000, 0.1, 0.18  # PAD: wrapped audio either side of the loop, so MP3 padding never reaches the join; XF: crossfade
raw, out = sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else os.path.join(os.path.dirname(__file__), '..', 'assets', 'engine')
os.makedirs(out, exist_ok=True)
rms = lambda x: np.sqrt(np.mean(x ** 2) + 1e-12)

def load(name, a, b):
    p = subprocess.run(['ffmpeg', '-v', 'error', '-i', os.path.join(raw, name + '.mp3'), '-ac', '1', '-ar', str(SR), '-f', 'f32le', '-'], capture_output=True, check=True)
    return np.frombuffer(p.stdout, np.float32).astype(float)[int(a * SR):int(b * SR)]

def shape(x, gain):
    f = np.fft.rfftfreq(len(x), 1 / SR)
    return np.fft.irfft(np.fft.rfft(x) * gain(np.maximum(f, 0.1)), len(x))

def steady(x, lo, hi, N=8192):
    """follow the strongest line between lo and hi Hz and resample so it holds one pitch; returns the audio and that pitch"""
    f = np.fft.rfftfreq(4 * N, 1 / SR); band = np.where((f > lo) & (f < hi))[0]; T, F = [], []
    for i in range(0, len(x) - N, 1600):
        s = np.abs(np.fft.rfft(x[i:i + N] * np.hanning(N), 4 * N))[band]; T.append((i + N / 2) / SR); F.append(f[band[s.argmax()]])
    T, F = np.array(T), np.array(F)
    ok = abs(F - np.convolve(np.pad(F, 4, 'edge'), np.ones(9) / 9, 'valid')) < np.median(F) * 0.06
    line = np.polyval(np.polyfit(T[ok], F[ok], 4 if ok.sum() > 12 else 2), np.arange(len(x)) / SR)
    f0 = np.median(line); at = np.cumsum(line) / f0 / SR
    return np.interp(np.arange(int(at[-1] * SR)) / SR, at, x), f0

def level(x):
    k = SR // 2; c = np.cumsum(np.pad(np.pad(x ** 2, k // 2, 'reflect'), (1, 0)))
    return x / np.sqrt((c[k:] - c[:-k])[:len(x)] / k + 1e-9) * rms(x)

def join(x, longest):
    n = int(XF * SR); low = shape(x, lambda f: 1 / np.sqrt(1 + (f / 400) ** 4)); reach = min(int(longest * SR), len(x) - n - 1); best = (-2, 0, 0)
    for a in range(0, max(1, len(x) - n - reach), SR // 20):
        ref = low[a:a + n]; lo = a + max(int(reach * 0.7), SR); span = low[lo:min(a + reach, len(x) - n) + n]
        m = len(span) + n; c = np.fft.irfft(np.fft.rfft(span, m) * np.conj(np.fft.rfft(ref, m)), m)[:len(span) - n + 1]
        e = np.cumsum(np.pad(span ** 2, (1, 0))); c = c / (np.sqrt((e[n:] - e[:-n]) * np.dot(ref, ref)) + 1e-9)
        if c.max() > best[0]: best = (c.max(), a, lo + int(c.argmax()))
    r, a, b = best; y = x[a:b].copy(); t = 0.5 - 0.5 * np.cos(np.pi * np.arange(n) / n)
    y[:n] = y[:n] * t + x[b:b + n] * (1 - t)
    return y, r

def cut(name, src, a, b, lo, hi, order, longest):  # order: the followed line as a multiple of the engine cycle (two turns of the crank)
    x, f0 = steady(load(src, a, b), lo, hi)
    y, r = join(level(shape(x, lambda f: 1 / np.sqrt(1 + (28 / f) ** 6) / np.sqrt(1 + (f / 9000) ** 6))), longest)
    y *= min(0.17 / rms(y), 0.95 / abs(y).max()); p = int(PAD * SR)
    subprocess.run(['ffmpeg', '-v', 'error', '-y', '-f', 'f32le', '-ar', str(SR), '-ac', '1', '-i', '-', '-map_metadata', '-1', '-b:a', '96k', os.path.join(out, name + '.mp3')],
                   input=np.concatenate([y[-p:], y, y[:p], np.zeros(SR // 20)]).astype(np.float32).tobytes(), check=True)
    print(f"['{name}', {f0 / order * 120:.0f}, {len(y) / SR:.5f}],  // join {r:.2f}")

cut('idle', 'stang85', 3, 17, 40, 60, 8, 6)
cut('low', 'gt4', 3.5, 7.3, 58, 70, 5, 3.2)
cut('mid', 'gt9', 25, 31.8, 150, 190, 8, 5)
cut('high', 'gt1', 2.8, 4.6, 320, 400, 8, 1.4)
cut('top', 'gt3', 2.9, 5.4, 380, 450, 8, 2)
