import CoreGraphics
import Metal
import SpriteKit
import Testing
@testable import Aero

@Test func reduceMotionShowsTheStillPhotoInEveryState() {
    for active in [true, false] {
        for visible in [true, false] {
            for lowPower in [true, false] {
                #expect(OceanMotion.choose(reduceMotion: true, active: active, visible: visible, lowPower: lowPower) == .still)
            }
        }
    }
}

@Test func oceanPausesWhenTheSceneIsInactiveOrTheViewIsGone() {
    #expect(OceanMotion.choose(reduceMotion: false, active: false, visible: true, lowPower: false) == .paused)
    #expect(OceanMotion.choose(reduceMotion: false, active: true, visible: false, lowPower: false) == .paused)
    #expect(OceanMotion.choose(reduceMotion: false, active: false, visible: false, lowPower: true) == .paused)
}

@Test func pausedAndStillOceansAskForOneFrame() {
    #expect(OceanMotion.paused.framesPerSecond == 1)
    #expect(OceanMotion.still.framesPerSecond == 1)
    #expect(OceanMotion.live(framesPerSecond: 15).framesPerSecond == 15)
}

@Test func oceanRunsAtThirtyFramesAndFifteenInLowPowerMode() {
    #expect(OceanMotion.choose(reduceMotion: false, active: true, visible: true, lowPower: false) == .live(framesPerSecond: 30))
    #expect(OceanMotion.choose(reduceMotion: false, active: true, visible: true, lowPower: true) == .live(framesPerSecond: 15))
}

@Test func coverSizeFillsTheFrameWithoutDistortingThePhoto() {
    let photo = CGSize(width: 1333, height: 1333)
    let portrait = coverSize(of: photo, in: CGSize(width: 393, height: 852), overscan: 1)
    #expect(portrait == CGSize(width: 852, height: 852))
    let landscape = coverSize(of: photo, in: CGSize(width: 852, height: 393), overscan: 1.04)
    #expect(abs(landscape.width - 852 * 1.04) < 0.001)
    #expect(landscape.width == landscape.height)
    #expect(coverSize(of: .zero, in: CGSize(width: 393, height: 852), overscan: 1) == .zero)
}

@MainActor
@Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil, "needs a Metal device"))
func oceanSceneMovesTheWaterOverTime() throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    let queue = try #require(device.makeCommandQueue())
    let scene = OceanScene()
    scene.size = CGSize(width: 120, height: 240)
    let renderer = SKRenderer(device: device)
    renderer.scene = scene
    _ = try oceanFrame(renderer, at: 0.5, device: device, queue: queue)
    let first = try oceanFrame(renderer, at: 1, device: device, queue: queue)
    let later = try oceanFrame(renderer, at: 3, device: device, queue: queue)
    let repeated = try oceanFrame(renderer, at: 3, device: device, queue: queue)
    #expect(later == repeated)
    #expect(first.enumerated().contains { $0.offset % 4 != 3 && $0.element > 40 })
    let moved = zip(first, later).filter { abs(Int($0) - Int($1)) > 6 }.count
    #expect(moved > first.count / 20)
}

@MainActor
@Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil, "needs a Metal device"))
func stillOceanHoldsOneFrame() throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    let queue = try #require(device.makeCommandQueue())
    let scene = OceanScene(still: true)
    scene.size = CGSize(width: 120, height: 240)
    let renderer = SKRenderer(device: device)
    renderer.scene = scene
    _ = try oceanFrame(renderer, at: 0.5, device: device, queue: queue)
    let first = try oceanFrame(renderer, at: 1, device: device, queue: queue)
    let later = try oceanFrame(renderer, at: 4, device: device, queue: queue)
    #expect(first.enumerated().contains { $0.offset % 4 != 3 && $0.element > 40 })
    #expect(first == later)
}

@MainActor
private func oceanFrame(_ renderer: SKRenderer, at time: TimeInterval, device: any MTLDevice, queue: any MTLCommandQueue) throws -> [UInt8] {
    let width = 120
    let height = 240
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
    descriptor.usage = [.renderTarget, .shaderRead]
    descriptor.storageMode = .private
    let texture = try #require(device.makeTexture(descriptor: descriptor))
    let readback = try #require(device.makeBuffer(length: width * height * 4, options: .storageModeShared))
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = texture
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].storeAction = .store
    let buffer = try #require(queue.makeCommandBuffer())
    renderer.update(atTime: time)
    renderer.render(withViewport: CGRect(x: 0, y: 0, width: width, height: height), commandBuffer: buffer, renderPassDescriptor: pass)
    let blit = try #require(buffer.makeBlitCommandEncoder())
    blit.copy(
        from: texture,
        sourceSlice: 0,
        sourceLevel: 0,
        sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
        sourceSize: MTLSize(width: width, height: height, depth: 1),
        to: readback,
        destinationOffset: 0,
        destinationBytesPerRow: width * 4,
        destinationBytesPerImage: width * height * 4
    )
    blit.endEncoding()
    buffer.commit()
    buffer.waitUntilCompleted()
    try #require(buffer.status == .completed)
    return Array(UnsafeBufferPointer(start: readback.contents().assumingMemoryBound(to: UInt8.self), count: width * height * 4))
}

@Test func revealStartsHiddenEndsShownAndLeadsWithTheFirstLetter() {
    for count in [1, 4, 28] {
        for index in 0..<count {
            #expect(OceanSpring.revealAmount(progress: 0, index: index, count: count) == 0)
            #expect(OceanSpring.revealAmount(progress: 1, index: index, count: count) == 1)
        }
    }
    let first = OceanSpring.revealAmount(progress: 0.4, index: 0, count: 10)
    let last = OceanSpring.revealAmount(progress: 0.4, index: 9, count: 10)
    #expect(first > last)
    #expect(OceanSpring.revealAmount(progress: 0.5, index: 0, count: 0) == 1)
}

@Test func revealDurationGrowsWithLengthButStaysUnderASecond() {
    #expect(OceanSpring.revealDuration(characters: 4) < OceanSpring.revealDuration(characters: 12))
    #expect(OceanSpring.revealDuration(characters: 200) == 0.9)
}
