# Zagreus

Zagreus is an experimental Flutter app that records one exercise set, counts repetitions and shows technique feedback after recording ends. The interface is in Spanish. Analysis and history run locally. You can explore four simulated examples without a camera, account or API key.

**Development status** — The shared rules have been tested on synthetic keypoints. The Flutter analysis path has also processed an animated press through MediaPipe on Windows. On an Android 16 emulator, the debug APK recorded an animated shoulder press from a virtual camera and recognized it locally. The [emulator guide](app/README.md#android-emulator) covers this test. The iOS build and physical device trials remain pending. Verify camera orientation, performance and accuracy on people before relying on these measurements. There is no production release in this repository.

## Try it without filming anyone

Use Python 3.13, uv and Flutter 3.50.4 with Dart 3.14.4. Run the following from the repository root in Bash. The first setup downloads the model and package dependencies.

```bash
uv sync --locked
mkdir -p models
curl -fL https://storage.googleapis.com/mediapipe-models/pose_landmarker/pose_landmarker_full/float16/latest/pose_landmarker_full.task -o models/pose_landmarker_full.task
uv run python -m analysis.prepare_app
cd app
flutter pub get
flutter build web --no-web-resources-cdn -t lib/preview.dart
python -m http.server 58741 --bind 127.0.0.1 --directory build/web
```

Open [the local preview](http://127.0.0.1:58741/). Choose **Press de hombros**, play the motion and jump to **Rep 02**. The example has two reps, an uneven extension on the second and an experimental mean of 9.2. **Sin persona** shows the abstention path. The web preview uses synthetic points and skips camera capture, video decoding, pose estimation and storage.

The preparation command verifies the model hash and copies the YAML files and simulation fixtures into ignored app assets. Run it after changing any of these inputs. Avoid putting videos in the repository.

## Mobile trial

With the appropriate platform toolchain installed, use `flutter doctor` and `flutter devices`, then run `flutter run -t lib/main.dart` from `app/`. For Android, use a device with Android 9 (API 28) or later and install the Android SDK with accepted licenses. iOS requires macOS, Xcode and device signing. The [mobile guide](app/README.md) lists the other development commands.

1. Read the experimental feedback notice. Use **Probar sin cámara** first. Examples stay out of the history.
2. When ready for a real trial, frame one person with the full body visible. Choose the camera view in the table. The app picks the exercise after recording.
3. Open **Cómo ubicar la cámara** for framing instructions. **Grabar serie** opens the preview. Tap **Empezar a grabar** when ready, then **Terminar serie**. Recording stops automatically after 60 seconds. Keep the app in the foreground.
4. Review the count, experimental score and technique cues. Play the video or tap a rep to jump to its turn. Use the top arrow, Android Back or **Volver al inicio** to leave the report. The video is temporary. **Historial** keeps only summaries of recognized sets.
5. Try the flow in airplane mode and check that history survives a restart. The optional coach and private server sync are under **Ajustes**. Neither is required for local analysis.

| Exercise | Camera | Experimental measurement |
| --- | --- | --- |
| Biceps curl | Side | Change in the visible upper arm's angle relative to the torso |
| Shoulder press | Front | Gap between the two elbow angles at the turn |
| Squat | Side | Visible knee angle at the bottom of the movement |

Each exercise measures one projected signal. The rules in [rules](rules/) define visibility, range, timing, penalties and feedback. A 10 means the measured signal stayed within the configured limit. Missing evidence, unsupported angles and mixed movements can result in no score. Camera angle, occlusion and tracking errors affect results. This is experimental exercise feedback. It is not medical advice.

## Data and optional features

- The mobile entry point decodes local video frames and runs MediaPipe and the Dart rules. A temporary recording is used for replay. Cleanup is attempted on the next capture and when leaving the capture screen. An interruption can leave a cache file.
- SQLite stores an ID, UTC timestamp, exercise, count and score. **Historial** groups sets by exercise and shows the score over time.
- Local tips work without a key. **Ajustes del coach** stores an optional OpenRouter key in platform secure storage. **Priorizar con OpenRouter** sends only rep numbers, error IDs and deviations directly to the provider for ranking. Invalid references are rejected. Local cues remain visible if the provider is unavailable.
- **Sincronizar** is an explicit exchange of summaries with a [private sync service](deploy/README.md). One deployment serves one user. It requires a separate bearer token and HTTPS. Clearing local history does not delete the server copy.
- The earlier development API in `server/api.py` and `server/worker.py` is separate. It receives video, processes jobs through PostgreSQL and retains reports with pose data. The mobile default does not use it. `uv run python -m server.backup` snapshots its local jobs table into `out/backups` using ZAGREUS_DATABASE_URL.

## Reproduce the checks

From the repository root with prepared assets and Flutter packages installed, run the checks below. Put PostgreSQL tools including initdb, pg_ctl, pg_dump and pg_restore on PATH for the integration tests. They use a temporary database. Without PostgreSQL, those tests can be skipped.

```bash
uv run ruff format --check .
uv run ruff check .
uv run pytest
uv run python -m analysis squat_left.mp4 --keypoints eval/golden/squat_left.json --experimental --out out
cd app
flutter analyze
flutter test
```

The sample CLI command reuses synthetic landmarks. No video file is required. For your own local file, omit `--keypoints` and use its path as the first argument. The CLI can also render an overlay with `--video-out out/replay.mp4`.

Python and Dart check the same [synthetic fixtures](eval/golden/labels.json) for exercise, side, turn times, per-rep flags, scores and means. These are development regression cases. Measuring precision, recall and mobile F1 requires an independent labeled set. The optional Flutter pixel test needs a local RGBA fixture. See [evaluation notes](eval/README.md).

[Regression CI](eval/regression.yml.example) and [image publishing](deploy/image.yml.example) are inactive examples. The Codemagic workflow prepares an unsigned iOS build with no publishing step. Before distribution, review signing, licensing, privacy and applicable legal requirements.

## License

[Apache License 2.0](LICENSE). The MediaPipe model is downloaded separately. Bundled font notices are in [app/assets/fonts](app/assets/fonts/NOTICE.txt).
