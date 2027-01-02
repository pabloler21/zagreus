# Zagreus mobile

Prepare the full pose model in the repository root as described in the [setup guide](../README.md).
Run `uv run python -m analysis.prepare_app` from the root each time the rules,
model, example data or rank emblems (`web/src/ranks`) change. This verifies the model hash and copies the
shared inputs into the ignored local assets folder.
For the real examples on home, also run `uv run python -m eval.clips` and `uv run python -m eval.demos`.
Without them home draws a plain figure.

The bundled MediaPipe runtime requires Android 9 (API 28) or later.
After preparing the assets, use `flutter build apk --debug` from this directory to generate
`build/app/outputs/flutter-apk/app-debug.apk`. The debug build is intended for local testing.
The camera uses the app cache and records without audio.
From this directory run `flutter pub get`, `flutter analyze` and `flutter test`.
Run `flutter run -t lib/main.dart` with a mobile device or `flutter run -d chrome -t lib/preview.dart`
to explore the synthetic examples without a camera. The web preview never saves sets.

The mobile entry point uses local decoding, MediaPipe, Dart rules and SQLite.
The optional coach sends the exercise, rep measurements, detected patterns and goal
to OpenRouter only when requested. Load and the previous set need a separate permission.
A response can only explain measured patterns, and the app fills in every number.
The strength rank is worked out on the phone with `strength.yaml`. It must match `server/strength.py`:
both are tested with `tests/server/strength_cases.json`.
Keep keys out of source files and build arguments.

## Android emulator

For a local trial without a phone, create a dedicated Android 16 (API 36) virtual device.
We used the Pixel 6 profile and an x86_64 system image on Windows.
Prepare the assets and debug APK above. With the Android SDK emulator and platform tools
on your path, use an unused emulator port and a local synthetic MP4. Replace the example
AVD name and file path with your own.

```bash
emulator -avd Zagreus_API_36 -port 5554 -no-audio -camera-front none -camera-back "videofile:/absolute/path/to/animation.mp4"
```

Once Android starts, run these commands in a second terminal from `app/`.
Check that the first command prints the expected AVD name before installing.

```bash
adb -s emulator-5554 emu avd name
adb -s emulator-5554 install -r -t build/app/outputs/flutter-apk/app-debug.apk
adb -s emulator-5554 shell am start -n dev.pablolerner.zagreus/.MainActivity
```

Use **Ver informe de ejemplo** on any exercise card for the built-in examples. To exercise the full pipeline,
open **Grabar serie → Hombros → Press de hombros → Abrir cámara** and check that both hands and feet are visible. A portrait camera
can crop a landscape file. Tap **Empezar a grabar**, complete a movement and tap **Terminar serie**. Inspect the
replay. Check the skeleton against the video on a rep of the strip. Camera runs save a summary
in the virtual device's local history even when the source is an animation. Use a separate
test device and keep clips outside version control. Emulator timings and scores do not
establish accuracy or performance on physical phones.
