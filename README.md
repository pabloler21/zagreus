# Zagreus

Zagreus watches one set of a gym exercise, counts the reps, gives an experimental score and says what to correct. You film yourself, or open a video on the computer, and get a report when the set ends. It is open source and its interface is in Spanish.

It is meant for people who train without a coach next to them and want a second look at a set. It measures a few concrete things per exercise and shows where they happened in the video. It does not judge your whole technique, and it is not medical advice.

## What it offers

- **16 exercises**, from squats and deadlifts to curls and pull-ups. Choose one, or let Zagreus list the ones that fit the movement.
- **A rep by rep report:** count, score, tempo and range, with the reps that went past a limit and a cue for each.
- **Your video with the skeleton on top.** Tap a rep to jump to it.
- **Patterns across the set**, such as a range that shrinks or a torso that starts to sway.
- **No score when it is not sure.** If the movement does not match, or the camera is at the wrong angle, it says so.
- **A strength rank.** Add the kilos of a squat, bench press or deadlift set and see your place on a scale of nine.
- **Your video stays with you.** It is never uploaded, in either app.

| | Mobile app | Web app |
| --- | --- | --- |
| For | Filming at the gym | Trying it on a computer, with the webcam or a video |
| Account | None | Optional. Three analyses without one, three a day with one |
| Works offline | Yes, the analysis runs on the phone | No |
| What leaves the device | Nothing, unless you turn on the optional AI coach | Body points, processed in memory and not stored, and the profile and kilos you add |
| Manual log | Yes | No |
| Strength ranks | Yes, worked out on the phone | With an account, by seasons |
| Built with | Flutter and Dart | Astro, TypeScript, FastAPI and PostgreSQL |
| Folder | [`app/`](app/README.md) | [`web/`](web/README.md) and [`server/`](server/README.md) |

## How it works

```mermaid
flowchart LR
  V[Video] --> P[MediaPipe finds<br>33 body points]
  P --> A[Angles over time]
  A --> C[Reps]
  C --> S[Score, cues<br>and patterns]
  R[(rules/*.yaml)] --> C
  R --> S
```

Only the first step uses a machine learning model. The rest is geometry and limits written in YAML, one file per exercise. In a curl, for example, a rep is the elbow angle going down and back up, and the score drops when the upper arm moves more than 20° from the torso.

The same rules run in Dart on the phone and in Python on the server. Shared test cases check that both give the same answer.

## Status

Zagreus is in development. Nothing is published in a store or online.

- **The limits are hypotheses.** They have been tested on synthetic movements and a few licensed clips, not yet validated on people.
- **Mobile:** tested on an Android 16 emulator with a virtual camera. The [emulator guide](app/README.md#android-emulator) covers it. Trials on real Android and iOS devices remain pending.
- **Web:** tested on one Windows computer with Chrome, licensed clips and a simulated camera. Safari, slower computers, Google sign-in and real email delivery remain pending.

## Try the mobile app without filming anyone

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

Open [the local preview](http://127.0.0.1:58741/). Choose **Press de hombros**, play the motion and jump to rep **02**. The example has two reps, an uneven extension on the second and an experimental mean of 9.2. **Sin persona** shows the abstention path. The web preview uses synthetic points and skips camera capture, video decoding, pose estimation and storage.

The preparation command verifies the model hash and copies the YAML files and simulation fixtures into ignored app assets. Run it after changing any of these inputs. Avoid putting videos in the repository.

## Mobile trial

With the appropriate platform toolchain installed, use `flutter doctor` and `flutter devices`, then run `flutter run -t lib/main.dart` from `app/`. For Android, use a device with Android 9 (API 28) or later and install the Android SDK with accepted licenses. iOS requires macOS, Xcode and device signing. The [mobile guide](app/README.md) lists the other development commands.

1. Read the experimental feedback notice. **Grabar serie** lists your recent exercises and the 16 of the catalog by muscle group. Each one has a card with the camera view, framing instructions, a simulated movement and the three things the app looks at. **Ver informe de ejemplo** shows a simulated report. Examples stay out of the history.
2. When ready for a real trial, frame one person with the full body visible. Place the phone as the exercise's card says and tap **Abrir cámara**. With **No sé cuál es** you record without choosing and confirm the exercise afterwards.
3. Check the preview. Tap **Empezar a grabar** when ready, then **Terminar serie**. Recording stops automatically after 60 seconds. Keep the app in the foreground.
4. When a limit was passed, the report opens with the main thing to correct and the video stopped on the rep that went furthest past it. Tap a rep to move the video there. The score, the other observations and each rep's measurements are below. Use the top arrow or Android Back to leave. The home screen then shows what to try in the next set, or the last set when there was nothing to correct. The video is temporary. **Historial** keeps summaries of recognized and manually logged sets.
5. Try the flow in airplane mode and check that history survives a restart. The optional coach is under **Perfil**. Local analysis works without it.

| Exercise | Camera | Scored signal (experimental) |
| --- | --- | --- |
| Bench press, incline press | Side | Change in the shoulder-to-wrist direction between the start and the end of a rep |
| Push-up | Side | Hip drop below the shoulder-to-ankle line at the bottom |
| Pull-up | Front or back | Elbow angle at the top |
| Bent-over row | Side | Change in torso lean during the pull |
| Lat pulldown | Front | Gap between the two elbow angles at the bottom |
| Squat | Side | Visible knee angle at the bottom |
| Deadlift | Side | Extra torso lean as the lift starts |
| Lunge | Side | Front knee angle at the bottom |
| Hip thrust | Side | Hip angle at the top |
| Shoulder press | Front | Gap between the two elbow angles at the top |
| Lateral raise | Front | Gap between the two arm angles at the top |
| Biceps curl, triceps pushdown | Side | Change in the upper arm's angle relative to the torso |
| Crunch | Side | Range of the hip angle |
| Leg raise | Side | Hip angle at the top |

Every exercise has two more measurements that are reported and marked per rep without lowering the score, such as an incomplete extension or a torso that sways.

Choosing an exercise before recording tells the engine what to check: the movement and the view must still fit it. If they do not, the app says why and asks whether it was one of the exercises that do fit. Nothing is scored or saved before the answer. A similar exercise can still pass as the chosen one: sets of squats may be measured as lunges. Without a choice, the app lists the exercises that fit and asks which one it was before showing a score or saving, because several look alike on video. Every exercise can also be logged by hand. For example, open **Grabar serie → Pecho → Press inclinado → Registrar serie a mano** to record reps and optional load without a score.

The bench press replay draws the path of the visible wrist, with separate strokes for the descent and the ascent. It follows the wrist, not the bar. It does not measure chest contact, bar position, symmetry or distance in centimeters. A rep keeps its count and loses its score when the start or end is hidden. The bench press, incline press and hip thrust rules have only been tested on synthetic keypoints, never on a usable video.

## Web app

The browser finds the body points and the API computes the report with the same [analysis](analysis/) and [rules](rules/) as the rest of the project. To run it locally, start the API as described in [`server/`](server/README.md) and then the page as described in [`web/`](web/README.md).

## Strength ranks

A person can fill in a profile (bodyweight, age and sex or which table to compare with, all optional) and add the kilos of a squat, bench press or deadlift set. The app estimates a one-rep max from the **complete reps the analysis saw**, counting five at most, and compares it with a reference for the same bodyweight, age and table. The result is one of nine ranks, from Hierro to Ícor, per lift and overall.

The web app needs an account and restarts the rank every four months. The mobile app works it out on the phone, keeps the best set of all time and stores nothing elsewhere, so the two can differ. Each set keeps its estimate and its reference, so a later change of bodyweight does not move it. On the phone they are worked out with the first complete profile. Sets logged by hand or with kilos per side do not count.

What a rank is not:

- **Not a validated level.** The reference is the median of drug-tested powerlifting competitors without supportive equipment, who are stronger than most people in a gym. Where each rank starts is a product choice.
- **Not a verified lift.** The kilos are declared. The camera does not check them, and the limits that decide whether a rep was complete are hypotheses too.
- **Not medical advice**, and not a reason to attempt a maximum or to change your bodyweight. Ranks are for adults only.

The scale lives in [rules/strength.yaml](rules/strength.yaml) and is rebuilt with `python -m eval.strength_reference`. It uses data from the OpenPowerlifting project, https://www.openpowerlifting.org, which is in the public domain. Bench press ranks have only been tested with synthetic body points.

## What the report describes

Besides the scored signal, each repetition gets a lowering time, a lifting time, the pause at the turn and the range of the main joint angle. Side views add the torso lean, and exercises that use both arms add each arm's angle and which one stopped shorter. Each exercise also gets its three measurements per rep. The app then looks for patterns across the set: a measurement past its limit in every rep or in some, one that grows, one side shorter, a deviation that grows, a range that shrinks, a torso that sways, a short lowering or lifting phase, and a tempo that changes. It writes them in **Todas las observaciones** with the reps and numbers involved, offline. A set of four or more reps with nothing missing, no patterns and no flagged reps is described as even, which compares its beginning with its end. That is not a statement about good technique.

None of this changes the score. The limits live in [rules/coaching.yaml](rules/coaching.yaml) and are development hypotheses tested on synthetic points only. At 15 frames per second a phase time can be off by up to about 0.13 s, so patterns need larger changes over several reps. A hidden joint leaves the affected value empty instead of zero.

Each analyzed exercise has one scored projected signal. The rules in [rules](rules/) define visibility, range, timing, penalties and feedback. A 10 means the measured signal stayed within the configured limit. Missing evidence, unsupported angles and mixed movements can result in no score. Camera angle, occlusion and tracking errors affect results. This is experimental exercise feedback. It is not medical advice.

## Data and optional features

- The mobile entry point decodes local video frames and runs MediaPipe and the Dart rules. A temporary recording is used for replay. Cleanup is attempted on the next capture and when leaving the capture screen. An interruption can leave a cache file.
- SQLite stores an ID, UTC timestamp, exercise, count, entry type and optional score, rep intervals, load, rep measurements, patterns and the strength estimate with its reference. Body points are not stored. **Agregar carga** records kilograms in total or per side. **Historial** lists the sets, newest first, and can show one exercise. When timings are available, active time sums complete rep intervals and the app displays the average seconds per rep.
- **Perfil → Tus datos** optionally stores height, weight with its last change date, age and sex locally. Clearing the profile preserves history and vice versa. Weight, age and sex place the strength rank. These values, and the rank, stay out of scoring and coach requests. Calorie estimates are unavailable pending validation.
- The local report works without a key. **Ajustes del coach** stores an optional OpenRouter key and a model of your choice in platform secure storage, plus a training goal. **Consultar al coach** sends the exercise, the rep measurements, the patterns and the goal directly to OpenRouter, after showing what is sent the first time. Load, the previous set's load and the change against it are included only with **Incluir carga y serie anterior**, off by default. Video, body points, profile, dates and set IDs are never sent.
- Requests ask OpenRouter for providers that do not collect data, so a given model may be unavailable. The model picks up to three measured patterns and writes text with placeholders that the app fills with its own numbers, sides and reps. Responses with other figures, unknown patterns, a side written by hand or medical terms are discarded and the local report stays. The check is a set of word and format rules. It keeps measured data under the app's control, but it cannot catch every wording or judge whether the advice is good.

## Reproduce the checks

From the repository root with prepared assets and Flutter packages installed, run the checks below.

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

Python and Dart check the same [synthetic fixtures](eval/golden/labels.json) for exercise, side, turn times, per-rep flags, scores and means. The [coaching cases](eval/golden/coaching_labels.json) do the same for measurements and patterns, with labels derived from the generator and an exact Python/Dart comparison. These are development regression cases. Measuring precision, recall and mobile F1 requires an independent labeled set. The optional Flutter pixel test needs a local RGBA fixture. See [evaluation notes](eval/README.md).

[Regression CI](.github/workflows/regression.yml) runs Python and Flutter checks on pull requests. The Codemagic workflow prepares an unsigned iOS build with no publishing step. Before distribution, review signing, licensing, privacy and applicable legal requirements.

## License

[Apache License 2.0](LICENSE). The MediaPipe model is downloaded separately. Bundled font notices are in [app/assets/fonts](app/assets/fonts/NOTICE.txt).
