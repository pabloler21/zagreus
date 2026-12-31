import 'package:camera/camera.dart';
import 'package:flutter/widgets.dart';

abstract interface class Recorder {
  Future<void> open();
  Widget preview();
  Future<void> start();
  Future<String> stop();
  Future<void> close();
}

class PhoneRecorder implements Recorder {
  CameraController? _controller;
  @override
  Future<void> open() async {
    final cameras = await availableCameras();
    final camera = cameras.firstWhere(
      (c) => c.lensDirection == CameraLensDirection.back,
      orElse: () => cameras.first,
    );
    final controller = CameraController(
      camera,
      ResolutionPreset.high,
      enableAudio: false,
    );
    _controller = controller;
    await controller.initialize();
  }

  @override
  Widget preview() => CameraPreview(_controller!);
  @override
  Future<void> start() => _controller!.startVideoRecording();
  @override
  Future<String> stop() async => (await _controller!.stopVideoRecording()).path;
  @override
  Future<void> close() async {
    final controller = _controller;
    _controller = null;
    await controller?.dispose();
  }
}
