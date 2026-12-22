//
//  DisplayFilter.swift
//  TiMac
//
//  The display filters and scanlines (View > Display Filter, Settings > Video), drawn with Metal.
//  See docs/ui.md. Compiled standalone by tools/filter-check, so it uses no other app code.
//

import CoreVideo
import Metal

enum DisplayFilter: String, CaseIterable {
    case sharp, tvComposite, tvSoft, scale4x, hq4x, twoxSaI

    var title: String {
        switch self {
        case .sharp: return "Sharp"
        case .tvComposite: return "TV (Composite)"
        case .tvSoft: return "TV (Soft)"
        case .scale4x: return "Scale4x"
        case .hq4x: return "hq4x"
        case .twoxSaI: return "2xSaI"
        }
    }

    /// The shaders to run, one after the other
    fileprivate var kernels: [String] {
        switch self {
        case .sharp: return []
        case .scale4x: return ["scale2x", "scale2x"]
        default: return [rawValue]
        }
    }

    var isTV: Bool { self == .tvComposite || self == .tvSoft }
}


/// What the user chose, saved in UserDefaults (which any thread can read).
struct DisplayFilterSettings: Equatable {
    static let filterKey = "DisplayFilter"
    static let scanlinesKey = "DisplayFilterScanlines"
    static let darknessKey = "DisplayFilterScanlineDarkness"
    static let screenshotsKey = "DisplayFilterInScreenshots"
    static let moviesKey = "DisplayFilterInMovies"
    static let defaultDarkness = 0.25
    static let darknessRange = 0.1...0.9

    var filter = DisplayFilter.sharp
    var scanlines = false
    var darkness = defaultDarkness

    /// Whether the picture differs from the plain sharp one, which SwiftUI draws without Metal
    var isActive: Bool { filter != .sharp || scanlines }

    static var saved: DisplayFilterSettings {
        let defaults = UserDefaults.standard
        return DisplayFilterSettings(filter: defaults.string(forKey: filterKey).flatMap(DisplayFilter.init) ?? .sharp,
                                     scanlines: defaults.bool(forKey: scanlinesKey),
                                     darkness: defaults.object(forKey: darknessKey) as? Double ?? defaultDarkness)
    }
}


/// Draws frames with a filter and scanlines. Each user (the window, a movie, a screenshot) has its
/// own, used on one thread at a time.
final class DisplayFilterRenderer {
    /// The TI screen and its border, in TI pixels
    static let pictureWidth = 276
    static let pictureHeight = 240
    /// Screenshots and movies with the filter: four pixels per TI pixel
    static let captureWidth = pictureWidth * 4
    static let captureHeight = pictureHeight * 4

    private struct Shared {
        let device: MTLDevice
        let queue: MTLCommandQueue
        let kernels: [String: MTLComputePipelineState]
        let draw: MTLRenderPipelineState
    }

    private struct DrawUniforms {
        var origin: SIMD2<Float>
        var size: SIMD2<Float>
        var pixelsPerLine: Int32
        var darkness: Float
        var nearestX: Int32
        var nearestY: Int32
    }

    // Compiled on first use, and nil without Metal
    private static let shared: Shared? = {
        do {
            return try makeShared()
        } catch {
            print("Display filters are unavailable: \(error)")
            return nil
        }
    }()

    static var isAvailable: Bool { shared != nil }
    static var device: MTLDevice? { shared?.device }

    private static func makeShared() throws -> Shared? {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            print("Display filters are unavailable: no Metal device")
            return nil
        }
        let library = try device.makeLibrary(source: DisplayFilterShaders.source, options: nil)
        var kernels: [String: MTLComputePipelineState] = [:]
        for name in Set(DisplayFilter.allCases.flatMap(\.kernels)) {
            guard let function = library.makeFunction(name: name) else { throw CocoaError(.featureUnsupported) }
            kernels[name] = try device.makeComputePipelineState(function: function)
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "fullTarget")
        descriptor.fragmentFunction = library.makeFunction(name: "draw")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        return Shared(device: device, queue: queue, kernels: kernels,
                      draw: try device.makeRenderPipelineState(descriptor: descriptor))
    }

    private let gpu: Shared
    // The GPU can still be reading the last frame's source, so they take turns
    private var sources: [MTLTexture] = []
    private var sourceIndex = 0
    private var pixels: [UInt32] = []
    private var width = 0
    private var height = 0
    private var stages: [MTLTexture] = []
    private var textureCache: CVMetalTextureCache?

    init?() {
        guard let shared = Self.shared else { return nil }
        gpu = shared
    }

    /// Takes the next frame: the TI screen with its border, any width. False if it's the same as the last.
    func setSource(_ image: CGImage) -> Bool {
        var next = [UInt32](repeating: 0, count: image.width * image.height)
        next.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                    bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue)
            context?.interpolationQuality = .none
            context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        if (next == pixels) && (image.width == width) { return false }
        pixels = next
        if (image.width != width) || (image.height != height) {
            width = image.width
            height = image.height
            sources = (0..<3).compactMap { _ in makeTexture(width: width, height: height, usage: .shaderRead) }
        }
        guard !sources.isEmpty else { return false }
        sourceIndex = (sourceIndex + 1) % sources.count
        sources[sourceIndex].replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                                     withBytes: pixels, bytesPerRow: width * 4)
        return true
    }

    private func makeTexture(width: Int, height: Int, usage: MTLTextureUsage) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = usage
        if (usage.contains(.shaderWrite)) {
            descriptor.pixelFormat = .rgba8Unorm
            descriptor.storageMode = .private
        }
        return gpu.device.makeTexture(descriptor: descriptor)
    }

    /// The filter's output texture for pass `index`, kept between frames
    private func stage(_ index: Int, width: Int, height: Int) -> MTLTexture? {
        if (index < stages.count), stages[index].width == width, stages[index].height == height { return stages[index] }
        guard let texture = makeTexture(width: width, height: height, usage: [.shaderRead, .shaderWrite]) else { return nil }
        stages.removeSubrange(min(index, stages.count)...)
        stages.append(texture)
        return texture
    }

    /// Encodes the last source, with `scale` target pixels per TI pixel and the picture centered.
    /// The caller presents and commits the command buffer.
    func draw(_ settings: DisplayFilterSettings, scale: Int, to target: MTLTexture) -> MTLCommandBuffer? {
        guard !sources.isEmpty, let commands = gpu.queue.makeCommandBuffer() else { return nil }
        var picture = sources[sourceIndex]
        for (index, name) in settings.filter.kernels.enumerated() {
            let factor = (name == "hq4x") ? 4 : 2
            guard let next = settings.filter.isTV ? stage(index, width: Self.captureWidth, height: height)
                    : stage(index, width: picture.width * factor, height: picture.height * factor),
                  let encoder = commands.makeComputeCommandEncoder(), let kernel = gpu.kernels[name] else { return nil }
            encoder.setComputePipelineState(kernel)
            encoder.setTexture(picture, index: 0)
            encoder.setTexture(next, index: 1)
            let grid = settings.filter.isTV ? next : picture
            encoder.dispatchThreads(MTLSize(width: grid.width, height: grid.height, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: kernel.threadExecutionWidth, height: 4, depth: 1))
            encoder.endEncoding()
            picture = next
        }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        let size = SIMD2<Int>(Self.pictureWidth * scale, Self.pictureHeight * scale)
        let isSharp = settings.filter == .sharp
        var uniforms = DrawUniforms(origin: SIMD2(Float((target.width - size.x) / 2), Float((target.height - size.y) / 2)),
                                    size: SIMD2(Float(size.x), Float(size.y)),
                                    // One pixel per line leaves no room for a gap
                                    pixelsPerLine: (settings.scanlines && scale >= 2) ? Int32(scale) : 0,
                                    darkness: Float(settings.darkness),
                                    nearestX: isSharp ? 1 : 0, nearestY: (isSharp || settings.filter.isTV) ? 1 : 0)
        encoder.setRenderPipelineState(gpu.draw)
        encoder.setFragmentTexture(picture, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<DrawUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return commands
    }

    /// Draws the last source into a BGRA pixel buffer (made with `kCVPixelBufferMetalCompatibilityKey`)
    /// of the capture size, and waits for it.
    func draw(_ settings: DisplayFilterSettings, to buffer: CVPixelBuffer) -> Bool {
        if (textureCache == nil) {
            CVMetalTextureCacheCreate(nil, nil, gpu.device, nil, &textureCache)
        }
        guard let textureCache else { return false }
        var texture: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, textureCache, buffer, nil, .bgra8Unorm,
                                                  CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer), 0, &texture)
        guard let texture, let target = CVMetalTextureGetTexture(texture),
              let commands = draw(settings, scale: target.width / Self.pictureWidth, to: target) else { return false }
        commands.commit()
        commands.waitUntilCompleted()
        lastGPUTime = commands.gpuEndTime - commands.gpuStartTime
        return commands.status == .completed
    }

    /// Seconds the GPU took for the last pixel buffer
    private(set) var lastGPUTime = 0.0

    /// The frame with the filter, as an image of the capture size
    static func image(of source: CGImage, _ settings: DisplayFilterSettings) -> CGImage? {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, captureWidth, captureHeight, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        guard let buffer, let renderer = DisplayFilterRenderer() else { return nil }
        _ = renderer.setSource(source)
        guard renderer.draw(settings, to: buffer) else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        // makeImage copies the pixels
        return CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: captureWidth, height: captureHeight, bitsPerComponent: 8,
                         bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                         bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue)?.makeImage()
    }
}
