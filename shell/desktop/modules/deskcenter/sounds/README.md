# DeskCenter / Dock Widget Chime Assets

Original mathematically synthesized chime tones for `WidgetHostService` (`shell.play-sound`), licensed under the repository's GPL-3.0 license (zero third-party audio recordings).

## Files

- `break-end.wav` (~2.25 s, 48 kHz, stereo, 16-bit PCM WAV):
  - `0.00 s – 0.75 s`: smooth `-48 dB` `100 Hz` pre-wake sine pad (15 ms raised-cosine fade-in/out) so `SUSPENDED` HDMI/DP/Bluetooth sinks wake and unmute cleanly before the first chime note even after S3 suspend/resume.
  - `0.75 s – 2.25 s`: ascending 3-note bell chime — C5 (`523.25 Hz` @ `0.75 s`), E5 (`659.25 Hz` @ `0.97 s`), G5 (`783.99 Hz`) + soft C6 (`1046.50 Hz`) shimmer @ `1.19 s`, peak-normalized to `-2.0 dB`.
- `alert.wav` (~1.85 s, 48 kHz, stereo, 16-bit PCM WAV):
  - `0.00 s – 0.75 s`: same `-48 dB` `100 Hz` stereo pre-wake sine pad.
  - `0.75 s – 1.85 s`: calming 2-note descending bell chime — G5 (`783.99 Hz` @ `0.75 s`), E5 (`659.25 Hz` @ `0.98 s`), peak-normalized to `-3.5 dB`.
