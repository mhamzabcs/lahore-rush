"""Cuts the race-start voice clips in assets/voice: python3 tools/build_voice.py [phrase.wav] [out folder]
or re-renders a take first with --render:       python3 tools/build_voice.py --render [out folder]

The committed clips (three/two/one/go.mp3) are cut from one excited take of "Three! Two! One! Go!" rendered
with Chatterbox TTS (exaggeration 0.9, cfg_weight 0.5, temperature 0.8) using a female reference prompt made
with edge-tts (Microsoft neural voice en-US-EmmaNeural, rate +10%, pitch +5 Hz). Each word is trimmed,
high-passed, faded, levelled so the count builds into the GO! and encoded as mono 44.1 kHz MP3.
Needs ffmpeg + numpy to slice; --render also needs edge-tts, chatterbox-tts, torch and torchaudio.
Only to change the voice, not to play or build. --render gives a new random take, so adjust CUTS to its pauses."""
import os, subprocess, sys, tempfile
import numpy as np

REF_VOICE, REF_RATE, REF_PITCH = 'en-US-EmmaNeural', '+10%', '+5Hz'
REF_TEXT = 'Get ready everybody, the race is about to begin! Drivers, start your engines!'
PHRASE, EXAGGERATION, CFG_WEIGHT, TEMPERATURE = 'Three! Two! One! Go!', 0.9, 0.5, 0.8
# (clip, start s, end s, target RMS dB) — pauses in the committed take; GO! is the loudest and longest
CUTS = [('three', 0.055, 0.450, -15.0), ('two', 0.565, 1.000, -14.5), ('one', 1.140, 1.575, -14.0), ('go', 1.650, 2.250, -13.0)]
SR = 44100
FADE_IN, FADE_OUT = 0.004, 0.045
PEAK = 10 ** (-1.0 / 20)   # -1 dBFS ceiling


def render_phrase(path):
    import torch, torchaudio
    from chatterbox.tts import ChatterboxTTS
    edge = os.environ.get('EDGE_TTS') or 'edge-tts'
    prompt = path + '.prompt.mp3'
    subprocess.run([edge, '--voice=' + REF_VOICE, '--rate=' + REF_RATE, '--pitch=' + REF_PITCH, '--text=' + REF_TEXT, '--write-media=' + prompt],
                   check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    dev = 'mps' if torch.backends.mps.is_available() else 'cpu'
    model = ChatterboxTTS.from_pretrained(device=dev)
    wav = model.generate(PHRASE, audio_prompt_path=prompt, exaggeration=EXAGGERATION, cfg_weight=CFG_WEIGHT, temperature=TEMPERATURE)
    torchaudio.save(path, wav, model.sr)


def main():
    args = sys.argv[1:]
    here = os.path.dirname(os.path.abspath(__file__))
    if args and args[0] == '--render':
        out = args[1] if len(args) > 1 else os.path.join(here, '..', 'assets', 'voice')
        tmp = tempfile.TemporaryDirectory()
        phrase = os.path.join(tmp.name, 'phrase.wav')
        render_phrase(phrase)
    elif args:
        phrase, out = args[0], (args[1] if len(args) > 1 else os.path.join(here, '..', 'assets', 'voice'))
    else:
        sys.exit(__doc__)
    os.makedirs(out, exist_ok=True)
    raw = subprocess.run(['ffmpeg', '-v', 'error', '-i', phrase, '-ac', '1', '-ar', str(SR), '-af', 'highpass=f=80', '-f', 'f32le', '-'],
                         capture_output=True, check=True).stdout
    x = np.frombuffer(raw, np.float32).astype(float)
    for name, a, b, target_rms_db in CUTS:
        y = x[int(a * SR):int(b * SR)].copy()
        n_in, n_out = int(FADE_IN * SR), int(FADE_OUT * SR)
        y[:n_in] *= np.linspace(0, 1, n_in)
        y[-n_out:] *= np.linspace(1, 0, n_out)
        gain = min(10 ** (target_rms_db / 20) / np.sqrt(np.mean(y ** 2)), PEAK / np.abs(y).max())
        y *= gain
        subprocess.run(['ffmpeg', '-v', 'error', '-y', '-f', 'f32le', '-ar', str(SR), '-ac', '1', '-i', '-', '-map_metadata', '-1',
                        '-c:a', 'libmp3lame', '-b:a', '112k', os.path.join(out, name + '.mp3')], input=y.astype(np.float32).tobytes(), check=True)
        print(f"{name}.mp3  {len(y) / SR:.3f}s  rms {20 * np.log10(np.sqrt(np.mean(y ** 2))):.1f} dB  peak {20 * np.log10(np.abs(y).max()):.1f} dB")


if __name__ == '__main__':
    main()
