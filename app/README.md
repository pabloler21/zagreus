# Zagreus mobile

Prepare the full pose model in the repository root as described in the [setup guide](../README.md).
Run `uv run python -m analysis.prepare_app` from the root each time the rules,
model or example data change. This verifies the model hash and copies the
shared inputs into the ignored local assets folder.

The bundled MediaPipe runtime requires Android 9 (API 28) or later.
After preparing the assets, use `flutter build apk --debug` from this directory to generate
`build/app/outputs/flutter-apk/app-debug.apk`. The debug build is intended for local testing.
The camera uses the app cache and records without audio.
From this directory run `flutter pub get`, `flutter analyze` and `flutter test`.
Run `flutter run -t lib/main.dart` with a mobile device or `flutter run -d chrome -t lib/preview.dart`
to explore the synthetic examples without a camera. The web preview never saves sets.

The mobile entry point uses local decoding, MediaPipe, Dart rules and SQLite.
The optional coach sends measured error identifiers, rep numbers and deviations
to OpenRouter only when requested. A response can prioritize existing cues only.
Keep keys out of source files and build arguments.
