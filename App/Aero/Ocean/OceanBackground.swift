import SpriteKit
import SwiftUI

enum OceanMotion: Equatable {
    case still
    case paused
    case live(framesPerSecond: Int)

    static func choose(reduceMotion: Bool, active: Bool, visible: Bool, lowPower: Bool) -> OceanMotion {
        if reduceMotion { return .still }
        guard active, visible else { return .paused }
        return .live(framesPerSecond: lowPower ? 15 : 30)
    }

    var framesPerSecond: Int {
        if case let .live(framesPerSecond) = self { return framesPerSecond }
        return 1
    }
}

func coverSize(of image: CGSize, in frame: CGSize, overscan: CGFloat) -> CGSize {
    guard image.width > 0, image.height > 0 else { return .zero }
    let scale = max(frame.width / image.width, frame.height / image.height) * overscan
    return CGSize(width: image.width * scale, height: image.height * scale)
}

private struct OceanCoveredKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var oceanCovered: Bool {
        get { self[OceanCoveredKey.self] }
        set { self[OceanCoveredKey.self] = newValue }
    }
}

struct OceanBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.oceanCovered) private var covered
    @State private var visible = false
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var stage = OceanStage()

    var body: some View {
        water
            .overlay(Color.black.opacity(colorScheme == .dark ? OceanScrim.darkVeil : OceanScrim.lightVeil))
            .ignoresSafeArea()
            .accessibilityHidden(true)
            .onAppear { visible = true }
            .onDisappear { visible = false }
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: DispatchQueue.main)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
    }

    private var motion: OceanMotion {
        OceanMotion.choose(
            reduceMotion: reduceMotion,
            active: scenePhase == .active,
            visible: visible,
            lowPower: lowPower
        )
    }

    @ViewBuilder
    private var water: some View {
        ZStack {
            still
            if !covered {
                Group {
                    switch motion {
                    case .still:
                        SpriteView(scene: stage.stillScene, preferredFramesPerSecond: motion.framesPerSecond, options: [.allowsTransparency, .shouldCullNonVisibleNodes])
                    case .paused:
                        SpriteView(scene: stage.scene, isPaused: true, preferredFramesPerSecond: motion.framesPerSecond, options: [.allowsTransparency, .shouldCullNonVisibleNodes])
                    case .live:
                        SpriteView(scene: stage.scene, preferredFramesPerSecond: motion.framesPerSecond, options: [.allowsTransparency, .shouldCullNonVisibleNodes])
                    }
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: covered)
    }

    private var still: some View {
        Color.clear.overlay {
            Image("Ocean").resizable().scaledToFill()
        }
        .clipped()
    }
}

@MainActor
final class OceanStage {
    private(set) lazy var scene = OceanScene()
    private(set) lazy var stillScene = OceanScene(still: true)
}

final class OceanScene: SKScene {
    private let water = SKSpriteNode(texture: SKTexture(imageNamed: "Ocean"))
    private let shaderSize = SKUniform(name: "u_frame", vectorFloat2: .zero)
    private let clock = SKUniform(name: "u_clock", float: 0)
    private let swells: SKUniform
    private let still: Bool
    private var start: TimeInterval?

    init(still: Bool = false) {
        self.still = still
        swells = SKUniform(name: "u_motion", float: still ? 0 : 1)
        super.init(size: CGSize(width: 1, height: 1))
        scaleMode = .resizeFill
        anchorPoint = CGPoint(x: 0.5, y: 0.5)
        backgroundColor = .clear
        let shader = SKShader(source: Self.source, uniforms: [shaderSize, clock, swells])
        water.shader = shader
        addChild(water)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func update(_ currentTime: TimeInterval) {
        guard !still else { return }
        let origin = start ?? currentTime
        start = origin
        clock.floatValue = Float(currentTime - origin)
    }

    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        let texture = water.texture?.size() ?? .zero
        water.size = coverSize(of: texture, in: size, overscan: 1.1)
        shaderSize.vectorFloat2Value = SIMD2(Float(water.size.width), Float(water.size.height))
    }

    static let source = """
    float bayer2(vec2 a) {
        a = floor(a);
        return fract(dot(a, vec2(0.5, a.y * 0.75)));
    }

    float bayer8(vec2 a) {
        return bayer2(0.25 * a) * 0.0625 + bayer2(0.5 * a) * 0.25 + bayer2(a);
    }

    vec3 swell(vec2 p, float t, vec2 direction, float span, float speed, float height, float seed) {
        vec2 d = normalize(direction);
        float phase = dot(p, d) * 6.2831853 / span - t * speed + seed;
        return vec3(d * cos(phase), sin(phase)) * height;
    }

    float hash(vec2 p) {
        return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
    }

    void main() {
        vec2 p = vec2(v_tex_coord.x, 1.0 - v_tex_coord.y) * u_frame;
        float t = u_clock;
        float near = mix(0.45, 1.0, clamp(p.y / u_frame.y, 0.0, 1.0));
        vec3 sea = swell(p, t, vec2(0.05, 1.0), 520.0 * near, 0.35, 6.4, 0.0)
            + swell(p, t, vec2(-0.3, 1.0), 300.0 * near, 0.5, 4.0, 1.7)
            + swell(p, t, vec2(0.45, 1.0), 180.0 * near, 0.7, 2.6, 3.4)
            + swell(p, t, vec2(-0.7, 1.0), 110.0 * near, 0.9, 1.5, 5.1)
            + swell(p, t, vec2(0.25, 1.0), 64.0 * near, 1.2, 0.9, 6.8)
            + swell(p, t, vec2(-0.15, 1.0), 38.0 * near, 1.6, 0.5, 2.3);
        sea *= u_motion;
        vec2 drift = vec2(sin(t * 0.05) * 9.0, sin(t * 0.037 + 1.3) * 7.0) * u_motion;
        vec2 q = p + sea.xy * near + drift;
        vec4 color = texture2D(u_texture, vec2(q.x, u_frame.y - q.y) / u_frame);
        float crest = sea.z / 15.9;
        color.rgb *= 1.0 + 0.22 * crest * near;
        float light = dot(normalize(vec3(-sea.xy * 0.06, 1.0)), normalize(vec3(0.25, -0.6, 1.0)));
        float glint = pow(clamp(light, 0.0, 1.0), 48.0);
        float luminance = dot(color.rgb, vec3(0.2126, 0.7152, 0.0722));
        vec2 cell = floor(q / 5.0);
        float twinkle = 0.5 + 0.5 * sin(t * (0.8 + 1.6 * hash(cell)) + 6.2831853 * hash(cell + 17.0));
        float foam = smoothstep(0.42, 0.75, luminance) * twinkle * max(crest, 0.0);
        color.rgb = min(color.rgb + vec3(glint * 0.2 + foam * 0.3), vec3(1.0));
        float tone = clamp((dot(color.rgb, vec3(0.2126, 0.7152, 0.0722)) - 0.5) * 1.15 + 0.5, 0.0, 1.0);
        vec3 ink = tone > bayer8(floor(p / 1.5)) ? vec3(0.953, 0.937, 0.902) : vec3(0.047, 0.043, 0.063);
        vec3 screened = vec3(1.0) - (vec3(1.0) - color.rgb) * (vec3(1.0) - ink);
        color.rgb = mix(color.rgb, screened, 0.2);
        gl_FragColor = color;
    }
    """
}
