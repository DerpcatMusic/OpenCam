import Cocoa
import CoreVideo
import Darwin
import FlutterMacOS

private typealias FrameNotifyFn = @convention(c) (UnsafeMutableRawPointer?) -> Void
private typealias SetNotifierFn = @convention(c) (
  UnsafeMutableRawPointer?,
  FrameNotifyFn?,
  UnsafeMutableRawPointer?
) -> Void
private typealias CopyFrameFn = @convention(c) (
  UnsafeMutableRawPointer?,
  UnsafeMutablePointer<UInt8>?,
  Int,
  UnsafeMutablePointer<UInt32>?,
  UnsafeMutablePointer<UInt32>?,
  UnsafeMutablePointer<UInt64>?
) -> Int

private func opencamFrameReadyCallback(_ ctx: UnsafeMutableRawPointer?) {
  guard let ctx = ctx else { return }
  let texture = Unmanaged<OpencamMacTexture>.fromOpaque(ctx).takeUnretainedValue()
  texture.markFrameAvailable()
}

/// Zero-copy-style FlutterMacOS external texture backed by `libopencam_core.dylib`.
/// Converts RGBA frames from Rust's graded GPU buffer into Metal-compatible BGRA CVPixelBuffers.
final class OpencamMacTexture: NSObject, FlutterTexture {
  private let lock = NSLock()
  private weak var registry: FlutterTextureRegistry?
  private var textureId: Int64 = -1
  private var engineHandle: UnsafeMutableRawPointer?
  private var coreLib: UnsafeMutableRawPointer?
  private var setNotifier: SetNotifierFn?
  private var copyFrame: CopyFrameFn?
  private var rgbaScratch: [UInt8] = []

  init(
    registry: FlutterTextureRegistry,
    engineHandle: UnsafeMutableRawPointer,
    coreLib: UnsafeMutableRawPointer,
    setNotifier: SetNotifierFn,
    copyFrame: CopyFrameFn
  ) {
    self.registry = registry
    self.engineHandle = engineHandle
    self.coreLib = coreLib
    self.setNotifier = setNotifier
    self.copyFrame = copyFrame
    super.init()
  }

  func attach() -> Int64 {
    guard let reg = registry else { return -1 }
    let id = reg.register(self)
    textureId = id
    let ctx = Unmanaged.passUnretained(self).toOpaque()
    setNotifier?(engineHandle, opencamFrameReadyCallback, ctx)
    return id
  }

  func detach() {
    lock.lock()
    let handle = engineHandle
    let setter = setNotifier
    let reg = registry
    let id = textureId
    engineHandle = nil
    copyFrame = nil
    setNotifier = nil
    textureId = -1
    lock.unlock()

    // Unregister outside `lock` to match Rust's notify mutex ordering.
    if let handle = handle, let setter = setter {
      setter(handle, nil, nil)
    }
    if id >= 0 {
      reg?.unregisterTexture(id)
    }
    if let lib = coreLib {
      dlclose(lib)
      coreLib = nil
    }
  }

  func markFrameAvailable() {
    let id = textureId
    if id >= 0 {
      registry?.textureFrameAvailable(id)
    }
  }

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    lock.lock()
    defer { lock.unlock() }
    guard let handle = engineHandle, let copyFn = copyFrame else { return nil }

    for _ in 0..<3 {
      var w: UInt32 = 0
      var h: UInt32 = 0
      var seq: UInt64 = 0
      let needed = copyFn(handle, nil, 0, &w, &h, &seq)
      if needed == 0 || w == 0 || h == 0 {
        return nil
      }
      if rgbaScratch.count < needed {
        rgbaScratch = [UInt8](repeating: 0, count: needed)
      }
      let copied = rgbaScratch.withUnsafeMutableBufferPointer { buf -> Int in
        copyFn(handle, buf.baseAddress, buf.count, &w, &h, &seq)
      }
      let expected = Int(w) * Int(h) * 4
      if copied > 0 && copied == expected {
        return makeBgraPixelBuffer(width: Int(w), height: Int(h))
      }
    }
    return nil
  }

  private func makeBgraPixelBuffer(width: Int, height: Int) -> Unmanaged<CVPixelBuffer>? {
    var pixelBuffer: CVPixelBuffer?
    let attrs: [String: Any] = [
      kCVPixelBufferCGImageCompatibilityKey as String: true,
      kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
      kCVPixelBufferMetalCompatibilityKey as String: true,
    ]
    let status = CVPixelBufferCreate(
      kCFAllocatorDefault,
      width,
      height,
      kCVPixelFormatType_32BGRA,
      attrs as CFDictionary,
      &pixelBuffer
    )
    guard status == kCVReturnSuccess, let pb = pixelBuffer else { return nil }

    CVPixelBufferLockBaseAddress(pb, [])
    defer { CVPixelBufferUnlockBaseAddress(pb, []) }
    guard let dstBase = CVPixelBufferGetBaseAddress(pb)?.assumingMemoryBound(to: UInt8.self) else {
      return nil
    }
    let dstStride = CVPixelBufferGetBytesPerRow(pb)
    let srcStride = width * 4

    rgbaScratch.withUnsafeBufferPointer { srcBuf in
      guard let src = srcBuf.baseAddress else { return }
      for y in 0..<height {
        let sRow = src + y * srcStride
        let dRow = dstBase + y * dstStride
        var x = 0
        while x < srcStride {
          dRow[x + 0] = sRow[x + 2] // B
          dRow[x + 1] = sRow[x + 1] // G
          dRow[x + 2] = sRow[x + 0] // R
          dRow[x + 3] = sRow[x + 3] // A
          x += 4
        }
      }
    }

    return Unmanaged.passRetained(pb)
  }

  deinit {
    detach()
  }
}

final class OpencamTexturePlugin: NSObject, FlutterPlugin {
  private let textures: FlutterTextureRegistry
  private var activeTexture: OpencamMacTexture?

  private init(textures: FlutterTextureRegistry) {
    self.textures = textures
    super.init()
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "opencam/texture",
      binaryMessenger: registrar.messenger
    )
    let instance = OpencamTexturePlugin(textures: registrar.textures)
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  private static func openCoreLibrary() -> UnsafeMutableRawPointer? {
    var candidates: [String] = []
    if let frameworks = Bundle.main.privateFrameworksPath {
      candidates.append((frameworks as NSString).appendingPathComponent("libopencam_core.dylib"))
    }
    if let exeDir = Bundle.main.executableURL?.deletingLastPathComponent().path {
      candidates.append((exeDir as NSString).appendingPathComponent("libopencam_core.dylib"))
    }
    candidates.append("@rpath/libopencam_core.dylib")
    candidates.append("libopencam_core.dylib")
    for path in candidates {
      if let lib = dlopen(path, RTLD_LAZY) {
        return lib
      }
    }
    return nil
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "attach":
      guard let rawAddr = (call.arguments as? NSNumber)?.uint64Value, rawAddr != 0,
            let handle = UnsafeMutableRawPointer(bitPattern: UInt(rawAddr)) else {
        result(FlutterError(
          code: "INVALID_HANDLE",
          message: "Expected non-zero engine handle",
          details: nil
        ))
        return
      }
      guard let lib = Self.openCoreLibrary(),
            let symNotify = dlsym(lib, "opencam_set_frame_notifier"),
            let symCopy = dlsym(lib, "opencam_copy_latest_frame") else {
        result(FlutterError(
          code: "CORE_MISSING",
          message: "Could not resolve libopencam_core.dylib frame symbols",
          details: nil
        ))
        return
      }
      let setNotifier = unsafeBitCast(symNotify, to: SetNotifierFn.self)
      let copyFrame = unsafeBitCast(symCopy, to: CopyFrameFn.self)

      activeTexture?.detach()
      let tex = OpencamMacTexture(
        registry: textures,
        engineHandle: handle,
        coreLib: lib,
        setNotifier: setNotifier,
        copyFrame: copyFrame
      )
      let id = tex.attach()
      activeTexture = tex
      result(id)

    case "detach":
      activeTexture?.detach()
      activeTexture = nil
      result(nil)

    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
