import Flutter
import Testing
import UIKit
@testable import Runner

struct RunnerTests {

  @Test func opaqueRedUsesRGBAOrder() throws {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let image = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1), format: format)
      .image { context in
        UIColor.red.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
      }
    let cg = try #require(image.cgImage)
    let frame = try #require(FrameReader.rgba(cg))
    let bytes = try #require(frame[2] as? FlutterStandardTypedData)
    #expect(Array(bytes.data) == [255, 0, 0, 255])
  }

}
