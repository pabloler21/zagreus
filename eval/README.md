# Synthetic evaluation

The versioned examples in golden/ were generated from simple joint trajectories. Their labels are independent expectations. The model hash identifies the full reference model and is checked by the mobile preparation command. The fixture generator never calls MediaPipe.

Run `uv run pytest tests/test_golden.py tests/test_simulated_batch.py` from the root. Use the same checkout for `flutter test test/parity_test.dart` in app/. The negative examples cover a missing person, the wrong squat view, a moving ankle and a horizontal bench press that must not get a shoulder press score.

## Optional pixel test

Use a synthetic front-view shoulder press clip on local disk. The development check used the animated seated dumbbell press from [workout-free-videos](https://github.com/namnq/workout-free-videos). Keep the video and raw frame data outside version control.

```bash
uv run python -m eval.press_frames out/press.mp4
cd app
flutter test --dart-define=SYNTHETIC_RGBA=../out/sim.rgba test/vision_test.dart
```

This exercises the native MediaPipe runtime on the host and the Dart rules. The mock channel replaces only the platform video reader. The stream starts with two little-endian unsigned 32-bit integers for width and height, then packed RGBA frames sampled at 15 Hz.

## Independent evaluation

Prepare a UTF-8 CSV with columns `video,exercise,start_ms,end_ms,errors`. Use one row per repetition, with a half-open interval containing the turn. Leave errors empty for an assessed clean rep or use the rule ID for a flagged rep. Use a question mark for unknown technique across the whole set. Use `unknown,0,0,?` after the filename for a negative control. Keep source clips and edits together in one split.

Generate schema 2 reports via `uv run python -m analysis VIDEO --experimental --out out/reports`. Run `uv run python -m eval labels.csv out/reports` to compare classification, repetition timing and flags against the independent annotations.
