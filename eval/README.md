# Synthetic evaluation

The versioned examples in golden/ were generated from simple joint trajectories. Their labels are independent expectations. The model hash identifies the full reference model and is checked by the mobile preparation command. The fixture generator never calls MediaPipe.

Run `uv run pytest tests/test_golden.py tests/test_simulated_batch.py` from the root. Use the same checkout for `flutter test test/parity_test.dart` in app/. The negative examples cover a missing person, the wrong squat view, a moving ankle and a horizontal bench press that must not get a shoulder press score.

The `bench_*` cases come from `tests/bench_cases.py`, a two-link arm with prescribed angles. They cover returns below, at and above the limit, both arms, portrait and landscape, irregular sampling, hidden endpoints, partial clips, a moving camera, an inclined torso, a push-up, an unracking gesture, a wrong or unproven view and a set mixed with curls. The points cannot tell a barbell from dumbbells. These cases check the arithmetic and the abstentions, not the quality of the rule on people.

The `coach_*` cases come from `tests/coaching_cases.py`: even, fast, drifting, three-rep, paused and partly hidden sets for each exercise, plus values below, at and above each limit in `rules/coaching.yaml`. `coaching_labels.json` is derived from the generator's parameters, never from the engine. `coach_reference.json` pins the exact Python output so the Dart port must equal it. It is not a source of labels. Rebuild it with `uv run python -m tests.test_coaching_golden --reference` after an intended change, and check the labels first.

The `cat_*` cases come from `tests/catalog_cases.py` and cover the 16 exercises: an even set, each fault in the whole set, each fault that grows, values just inside each limit, hidden points, cut recordings and a wrong view. Labels in `catalog_labels.json` come from the generator's parameters, never from the engine. Known limits: a deadlift set that starts and ends standing counts one rep less, and the wrist-to-leg limit has not been checked on people.

## Open test clips

`clips.json` lists one openly licensed clip for 10 of the 16 exercises, with its source, licence, interval and the reps counted by eye. All show real people: nine are public domain videos from DVIDS (US Marine Corps) and one is a CC BY 3.0 video by FitnessScape. The appearance of U.S. Department of War visual information does not imply or constitute its endorsement. Several show a variant, such as a band, a cable or dumbbells. They check recognition and counting only, and were never used to set a limit.

The nine public domain ones are also the examples on the app's home. After downloading them, `uv run python -m eval.demos` writes one tracked repetition of each, in black and white, to the ignored app assets. They are processed video and never go to the repository.

`uv run python -m eval.clips` downloads them to `out/clips`, verifies each hash and extracts the points. After that `uv run pytest tests/test_clips.py` counts every clip. Without them those tests are skipped, as in CI.

With the exercise chosen, 9 clips match the count by eye. The shoulder press gives 2 of 3, because the elbows close as the last rep ends. Bench press, incline press, hip thrust, curl, lateral raise and leg raise have no clip: they have only been tested on synthetic points and simulated videos.

## Optional pixel test

Use any front-view shoulder press video on local disk. Keep the video and raw frame data outside version control.

```bash
uv run python -m eval.press_frames out/press.mp4
cd app
flutter test --dart-define=SYNTHETIC_RGBA=../out/sim.rgba test/vision_test.dart
```

This exercises the native MediaPipe runtime on the host and the Dart rules. The mock channel replaces only the platform video reader. The stream starts with two little-endian unsigned 32-bit integers for width and height, then packed RGBA frames sampled at 15 Hz.

## Simulated videos

`eval/sim` films a mannequin in Blender doing the `cat_*` movements, so the right answer of every video is known. There are 224 clips: 16 exercises, 7 cases each (correct, each of the 3 faults, near the limit, a fault in some reps and a turned camera) and 2 bodies. Each is read three times: the label of the case, the engine on the mannequin's real joints and the engine on what MediaPipe sees in the video. A clip agrees when the count and the flags are the label's; the angles may still differ, and the report lists them. The bones are posed to reproduce the label, so the second reading checks the animation, not the rules. In side views the far joints are written with visibility 0.8, so the engine reads the near side.

It tests whether the pose model and the rules find a known movement in a real video file. It is not validation with people: one mannequin, drawn angles, plain clothes and a clean scene say nothing about other bodies, rooms, cameras or how people move. It does not set or confirm any limit.

It needs two programs that are not Python dependencies and do not run in CI:

| Program | SHA-256 of the download |
|---|---|
| Blender 5.3.1, portable `blender-5.3.1-windows-x64.zip` from [blender.org](https://www.blender.org/download/) | `7545c1e6e505297e8ba63d2cd6939daeba6c90c91946a8f6b7ef741e334b8005` |
| [MPFB](https://extensions.blender.org/add-ons/mpfb/) 2.0.18, GPL, installed in that Blender | `c075b3e9b94b8e5556a5f03f4653602d02ea306de08126e8f55ed6dee28a2dad` |

Set `ZAGREUS_BLENDER` to the absolute path of `blender.exe`, then from the root:

```bash
uv run python -m eval.sim prepare   # cases from the catalog
uv run python -m eval.sim render    # videos, takes hours
uv run python -m eval.sim compare   # MediaPipe and the engine
uv run python -m eval.sim report
```

`--only TEXT` limits a command to the clips whose name contains the text. The detected points are kept while the video does not change; after changing the pose model use `compare --fresh`. Videos and intermediate files go to `out/sim/`, which is ignored; the summary is `eval/sim/results.json`.

## Independent evaluation

Prepare a UTF-8 CSV with columns `video,exercise,start_ms,end_ms,errors`. Use one row per repetition, with a half-open interval containing the turn. Leave errors empty for an assessed clean rep or use the rule ID for a flagged rep. Use a question mark for unknown technique across the whole set. Use `unknown,0,0,?` after the filename for a negative control. Keep source clips and edits together in one split.

Generate schema 2 reports via `uv run python -m analysis VIDEO --experimental --out out/reports`. Run `uv run python -m eval labels.csv out/reports` to compare classification, repetition timing and flags against the independent annotations.
