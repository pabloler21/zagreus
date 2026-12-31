import AVFoundation
import Flutter
import UIKit

private func videoError() -> FlutterError {
  FlutterError(code: "video", message: "Video unavailable", details: nil)
}

// Keep native decoding serial and off the Flutter UI thread.
final class FrameReader {
  private let queue = DispatchQueue(label: "dev.pablolerner.zagreus.frames")
  private var generator: AVAssetImageGenerator?

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    queue.async {
      let reply: Any? = autoreleasepool { self.perform(call) }
      DispatchQueue.main.async { result(reply) }
    }
  }

  private func perform(_ call: FlutterMethodCall) -> Any? {
    switch call.method {
    case "open":
      generator = nil
      guard let path = call.arguments as? String else { return videoError() }
      let asset = AVURLAsset(url: URL(fileURLWithPath: path))
      let seconds = asset.duration.seconds
      guard seconds.isFinite, seconds > 0 else { return videoError() }
      let reader = AVAssetImageGenerator(asset: asset)
      reader.appliesPreferredTrackTransform = true
      reader.maximumSize = CGSize(width: 640, height: 640)
      reader.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 30)
      reader.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 30)
      generator = reader
      return Int((seconds * 1000).rounded())
    case "frame":
      guard let reader = generator, let ms = call.arguments as? NSNumber else {
        return videoError()
      }
      let time = CMTime(value: ms.int64Value, timescale: 1000)
      guard let image = try? reader.copyCGImage(at: time, actualTime: nil) else {
        return nil
      }
      return Self.rgba(image)
    case "close":
      generator?.cancelAllCGImageGeneration()
      generator = nil
      return nil
    default:
      return FlutterMethodNotImplemented
    }
  }

  static func rgba(_ image: CGImage) -> [Any]? {
    let width = image.width
    let height = image.height
    let info = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
    guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
      bytesPerRow: 4 * width, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info)
    else { return nil }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
    guard let pixels = ctx.data else { return nil }
    let bytes = Data(bytes: pixels, count: width * height * 4)
    return [width, height, FlutterStandardTypedData(bytes: bytes)]
  }
}

// AVPlayerLayer applies the video track's display transform.
private final class PlayerView: UIView, FlutterPlatformView {
  override class var layerClass: AnyClass { AVPlayerLayer.self }
  func view() -> UIView { self }
}

final class LocalReplay: NSObject, FlutterPlatformViewFactory {
  private let player = AVPlayer()
  private var duration = 0

  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64,
              arguments args: Any?) -> FlutterPlatformView {
    let view = PlayerView(frame: frame)
    let layer = view.layer as! AVPlayerLayer
    layer.player = player
    layer.videoGravity = .resizeAspect
    return view
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "open":
      guard let args = call.arguments as? [String: Any], let path = args["path"] as? String
      else { result(videoError()); return }
      let asset = AVURLAsset(url: URL(fileURLWithPath: path))
      let seconds = asset.duration.seconds
      guard seconds.isFinite, seconds > 0 else { result(videoError()); return }
      player.pause()
      player.isMuted = true
      player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
      duration = Int((seconds * 1000).rounded())
      result(["id": 0, "duration": duration])
    case "play":
      player.play()
      result(nil)
    case "pause":
      player.pause()
      result(nil)
    case "seek":
      guard let ms = call.arguments as? NSNumber else { result(videoError()); return }
      let target = CMTime(value: ms.int64Value, timescale: 1000)
      player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
      result(nil)
    case "position":
      guard let item = player.currentItem, item.status != .failed else {
        result(videoError()); return
      }
      let seconds = player.currentTime().seconds
      let ms = seconds.isFinite ? Int((seconds * 1000).rounded()) : 0
      result([ms, player.timeControlStatus != .paused && ms < duration] as [Any])
    case "close":
      player.pause()
      player.replaceCurrentItem(with: nil)
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
