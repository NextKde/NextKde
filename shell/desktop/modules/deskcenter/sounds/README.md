# DeskCenter / Dock Widget Chime Assets

Original mathematically synthesized chime tones for `WidgetHostService` (`shell.play-sound`), licensed under the repository's GPL-3.0 license (zero third-party audio recordings).

## Files

- `break-end.wav` (~1.85 s, 48 kHz, mono, 16-bit PCM WAV):
  - `0.00 s – 0.35 s`: smooth `-52 dB` `100 Hz` pre-wake sine pad (15 ms raised-cosine fade-in/out) to wake suspended HDMI/DP/Bluetooth audio sinks silently before the first note without clicks.
  - `0.35 s – 1.85 s`: ascending 3-note bell chime — C5 (`523.25 Hz` @ `0.35 s`), E5 (`659.25 Hz` @ `0.57 s`), G5 (`783.99 Hz`) + soft C6 (`1046.50 Hz`) shimmer @ `0.79 s`, peak-normalized to `-2.0 dB`.
- `alert.wav` (~1.45 s, 48 kHz, mono, 16-bit PCM WAV):
  - `0.00 s – 0.35 s`: same `-52 dB` pre-wake sine pad.
  - `0.35 s – 1.45 s`: calming 2-note descending bell chime — G5 (`783.99 Hz` @ `0.35 s`), E5 (`659.25 Hz` @ `0.58 s`), peak-normalized to `-3.5 dB`.
