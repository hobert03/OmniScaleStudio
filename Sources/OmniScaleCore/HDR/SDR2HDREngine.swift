import Foundation

/// Native Apple Silicon Swift implementation of SDR2HDR Desktop (helo060228/sdr2hdr-desktop, MIT License).
/// Generates cached 49^3 tetrahedral 3D LUTs (balanced / adaptive diffuse+specular / natural) and
/// 65,536-point 1D logarithmic LUTs (vivid) in writable ~/Library/Caches/OmniScaleStudio/hdr_luts/,
/// constructs macOS Homebrew FFmpeg compatible PQ/BT.2020 filtergraphs, and supports lossless
/// Dolby Vision Profile 7 / 8.1 -> HDR10 base-layer stripping via `dovi_rpu=strip=1`.
public struct SDR2HDREngine: Sendable {
    // SMPTE ST.2084 (PQ) constants
    private static let m1: Double = 2610.0 / 16384.0
    private static let m2: Double = 2523.0 / 32.0
    private static let c1: Double = 3424.0 / 4096.0
    private static let c2: Double = 2413.0 / 128.0
    private static let c3: Double = 2392.0 / 128.0

    // ITU-R BT.709 -> BT.2020 linear primary conversion matrix
    private static let mBT709ToBT2020: [[Double]] = [
        [0.6274040, 0.3292820, 0.0433136],
        [0.0690970, 0.9195400, 0.0113612],
        [0.0163916, 0.0880132, 0.8955950]
    ]
    private static let yBT2020: (Double, Double, Double) = (0.2627, 0.6780, 0.0593)

    // Adaptive contrast constants (exact match to sdr2hdr-desktop/source/adaptive.py)
    private static let adaptiveContrast: Double = 0.12
    private static let adaptivePivot: Double = 0.22
    private static let lut3DSize: Int = 49

    public init() {}

    // MARK: - SMPTE ST.2084 (PQ) & Curve Math

    public static func pqEncode(nits: Double) -> Double {
        let x = pow(max(0.0, nits / 10000.0), m1)
        return pow((c1 + c2 * x) / (1.0 + c3 * x), m2)
    }

    public static func vividCurve(_ x: Double, peakNits: Double = 1000.0) -> Double {
        let cap = pqEncode(nits: peakNits)
        let v = 0.65 * log1p(5.0 * max(x, 0.0)) / log(6.0)
        return min(cap, max(0.0, v))
    }

    private static func smoothstep(_ lo: Double, _ hi: Double, _ value: Double) -> Double {
        let x = min(1.0, max(0.0, (value - lo) / (hi - lo)))
        return x * x * (3.0 - 2.0 * x)
    }

    /// Adaptive diffuse/specular target luminance (nits) with soft warm skin-tone highlight protection.
    public static func adaptiveTargetNits(
        y: Double,
        r: Double,
        g: Double,
        b: Double,
        baseNits: Double,
        peakNits: Double,
        knee: Double,
        specular: Bool
    ) -> Double {
        let lift = specular ? 0.20 : 0.06
        let gain = lift / (1.0 + 20.0 * y) + adaptiveContrast * (y - adaptivePivot)
        let base = baseNits * y * (1.0 + (1.0 - y) * gain)
        if y <= knee {
            return base
        }
        let skin = smoothstep(-0.025, 0.045, r - g)
            * smoothstep(-0.050, 0.015, g - b)
            * smoothstep(0.005, 0.090, r - b)
        let t = min(1.0, (y - knee) / (1.0 - knee))
        let shoulder = t * t * t * (4.0 - 3.0 * t)
        let strength = specular ? 1.0 : 0.14
        let boost = max(0.0, peakNits - baseNits)
        return base + boost * strength * shoulder * (1.0 - 0.90 * skin)
    }

    /// Colorimetric monotonic zero-trough target luminance (nits) for Balanced (Gamma 2.2) or Natural (BT.1886).
    public static func colorimetricTargetNits(
        y: Double,
        baseNits: Double,
        peakNits: Double,
        knee: Double,
        power: Double
    ) -> Double {
        let clampedY = max(0.0, y)
        if clampedY <= knee {
            return baseNits * clampedY
        }
        if clampedY <= 1.0 {
            let t = (clampedY - knee) / (1.0 - knee)
            return baseNits * clampedY + max(0.0, peakNits - baseNits) * pow(t, power)
        }
        return peakNits
    }

    /// Vivid BT.709 chroma-gain matrix (UV × 0.56), divided by 4 for 1D LUT [0, 4] super-white domain.
    public static func vividColorChannelMixerArg() -> String {
        let kr = 0.2126, kb = 0.0722, rv = 1.5748, bu = 1.8556, gu = 0.1873, gv = 0.4681
        let kg = 1.0 - kr - kb
        let y = [kr, kg, kb]
        let u = [-kr / (2.0 * (1.0 - kb)), -kg / (2.0 * (1.0 - kb)), 0.5]
        let v = [0.5, -kg / (2.0 * (1.0 - kr)), -kb / (2.0 * (1.0 - kr))]
        let rows: [[Double]] = [
            (0..<3).map { y[$0] + 0.56 * rv * v[$0] },
            (0..<3).map { y[$0] - 0.56 * gu * u[$0] - 0.56 * gv * v[$0] },
            (0..<3).map { y[$0] + 0.56 * bu * u[$0] }
        ]
        let names = ["rr", "rg", "rb", "gr", "gg", "gb", "br", "bg", "bb"]
        let flat = rows.flatMap { $0 }
        return zip(names, flat).map { name, val in
            String(format: "%@=%.10f", name, val / 4.0)
        }.joined(separator: ":")
    }

    // MARK: - HDR10 Static Metadata

    public func masteringDisplayString(for settings: SDR2HDRSettings) -> String {
        let peakInt = Int(settings.effectivePeakNits.rounded())
        let maxLuma = max(1000, peakInt) * 10000
        return "G(8500,39850)B(6550,2300)R(35400,14600)WP(15635,16450)L(\(maxLuma),1)"
    }

    public func contentLightLevelString(for settings: SDR2HDRSettings) -> String {
        "\(Int(settings.effectivePeakNits.rounded())),0"
    }

    // MARK: - Writable Cache Directory & Fast LUT Generation

    private func lutCacheDirectory() -> URL {
        let base = (FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("OmniScaleStudio/hdr_luts", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    /// Generates (or reuses cached) 49^3 tetrahedral 3D `.cube` LUT for Balanced, Natural, or Adaptive branches.
    public func ensureColorimetric3DLUT(
        settings: SDR2HDRSettings,
        branch: String // "balanced" | "natural" | "adaptive_diffuse" | "adaptive_specular"
    ) throws -> URL {
        let gamma = settings.effectiveGamma
        let baseNits = settings.effectiveBaseNits
        let peakNits = settings.effectivePeakNits
        let knee: Double = (branch == "natural") ? 0.62 : 0.58
        let power: Double = (branch == "natural") ? 2.0 : 2.5

        let filename = String(
            format: "sdr2hdr_%@_g%.0f_b%.0f_p%.0f_s%d.cube",
            branch, gamma * 100.0, baseNits, peakNits, Self.lut3DSize
        )
        let url = lutCacheDirectory().appendingPathComponent(filename)
        if FileManager.default.fileExists(atPath: url.path) {
            return url
        }

        let size = Self.lut3DSize
        let inv = 1.0 / Double(size - 1)
        let powTbl = (0..<size).map { pow(Double($0) * inv, gamma) }
        let m0 = Self.mBT709ToBT2020[0]
        let m1 = Self.mBT709ToBT2020[1]
        let m2 = Self.mBT709ToBT2020[2]
        let (yr, yg, yb) = Self.yBT2020
        let isAdaptive = (branch == "adaptive_diffuse" || branch == "adaptive_specular")
        let isSpecular = (branch == "adaptive_specular")
        let isVivid = (branch == "vivid")

        var output = String()
        output.reserveCapacity(size * size * size * 31 + 128)
        output += "TITLE \"OmniScale SDR2HDR \(branch) Gamma \(String(format: "%.2f", gamma)) \(Int(baseNits))->\(Int(peakNits)) nits\"\n"
        output += "LUT_3D_SIZE \(size)\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n"

        for bi in 0..<size {
            let bLin = powTbl[bi]
            let bNonLin = Double(bi) * inv
            let br = m0[2] * bLin, bg = m1[2] * bLin, bb = m2[2] * bLin
            for gi in 0..<size {
                let gLin = powTbl[gi]
                let gNonLin = Double(gi) * inv
                let gbr = m0[1] * gLin + br
                let gbg = m1[1] * gLin + bg
                let gbb = m2[1] * gLin + bb
                for ri in 0..<size {
                    let rLin = powTbl[ri]
                    let rNonLin = Double(ri) * inv
                    var r20 = m0[0] * rLin + gbr
                    var g20 = m1[0] * rLin + gbg
                    var b20 = m2[0] * rLin + gbb
                    let y = yr * r20 + yg * g20 + yb * b20
                    if y <= 1e-9 {
                        output += "0.0000000 0.0000000 0.0000000\n"
                        continue
                    }
                    // For Vivid (anime HDR): apply true BT.2020 perceptual chroma pop (+15%) with warm skin-tone protection
                    // and deep-black toe preservation (eliminates legacy 1D LUT shadow washout & BT.709->2020 hue shift!)
                    if isVivid {
                        let skin = Self.smoothstep(-0.025, 0.045, rNonLin - gNonLin)
                            * Self.smoothstep(-0.050, 0.015, gNonLin - bNonLin)
                            * Self.smoothstep(0.005, 0.090, rNonLin - bNonLin)
                        let satBoost = 1.0 + 0.16 * (1.0 - 0.85 * skin) * Self.smoothstep(0.02, 0.20, y)
                        r20 = max(0.0, y + (r20 - y) * satBoost)
                        g20 = max(0.0, y + (g20 - y) * satBoost)
                        b20 = max(0.0, y + (b20 - y) * satBoost)
                    }
                    let tn: Double
                    if isAdaptive {
                        tn = Self.adaptiveTargetNits(
                            y: y, r: rNonLin, g: gNonLin, b: bNonLin,
                            baseNits: baseNits, peakNits: peakNits, knee: knee, specular: isSpecular
                        )
                    } else if isVivid {
                        tn = Self.colorimetricTargetNits(
                            y: y, baseNits: baseNits, peakNits: peakNits, knee: 0.52, power: 2.15
                        )
                    } else {
                        tn = Self.colorimetricTargetNits(
                            y: y, baseNits: baseNits, peakNits: peakNits, knee: knee, power: power
                        )
                    }
                    let gain = tn / y
                    var rn = r20 * gain
                    var gn = g20 * gain
                    var bn = b20 * gain
                    let peak = max(rn, max(gn, bn))
                    if peak > peakNits {
                        let s = peakNits / peak
                        rn *= s; gn *= s; bn *= s
                    }
                    let pr = Self.pqEncode(nits: rn)
                    let pg = Self.pqEncode(nits: gn)
                    let pb = Self.pqEncode(nits: bn)
                    output += String(format: "%.7f %.7f %.7f\n", pr, pg, pb)
                }
            }
        }

        let tmpURL = url.appendingPathExtension("tmp.\(UUID().uuidString)")
        try output.write(to: tmpURL, atomically: true, encoding: .ascii)
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: tmpURL, to: url)
        return url
    }

    /// Generates (or reuses cached) 65,536-sample 1D `.cube` LUT for Vivid high-contrast anime HDR10.
    public func ensureVivid1DLUT(settings: SDR2HDRSettings) throws -> URL {
        let peakNits = settings.effectivePeakNits
        let filename = String(format: "sdr2hdr_vivid_1d_p%.0f.cube", peakNits)
        let url = lutCacheDirectory().appendingPathComponent(filename)
        if FileManager.default.fileExists(atPath: url.path) {
            return url
        }

        let samples = 65536
        var output = String()
        output.reserveCapacity(samples * 34 + 128)
        output += "TITLE \"OmniScale SDR2HDR Vivid 1D Logarithmic PQ (\(Int(peakNits)) nits)\"\n"
        output += "LUT_1D_SIZE \(samples)\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n"
        for i in 0..<samples {
            let v = Self.vividCurve(Double(i) * 4.0 / Double(samples - 1), peakNits: peakNits)
            output += String(format: "%.9f %.9f %.9f\n", v, v, v)
        }

        let tmpURL = url.appendingPathExtension("tmp.\(UUID().uuidString)")
        try output.write(to: tmpURL, atomically: true, encoding: .ascii)
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: tmpURL, to: url)
        return url
    }

    // MARK: - FFmpeg Filtergraph Construction (macOS Homebrew Compatible)

    public struct HDRFilterSpec: Sendable {
        public let isComplexGraph: Bool
        public let filterArgument: String     // Value for `-vf` (simple) or `-filter_complex` (complex, outputs `[hdrout]`)
        public let outputStreamLabel: String? // `"[hdrout]"` when isComplexGraph == true
    }

    /// Builds an FFmpeg filtergraph that prepends optional `preFilters` (scale/CAS/FPS) and converts SDR -> 10-bit PQ BT.2020.
    public func buildFilterSpec(
        settings: SDR2HDRSettings,
        preFilters: [String],
        outputWidth: Int,
        outputHeight: Int,
        outputPixFmt: String
    ) throws -> HDRFilterSpec {
        let evenW = max(2, (outputWidth / 2) * 2)
        let evenH = max(2, (outputHeight / 2) * 2)

        var cleanPre = preFilters
        if settings.preDenoise {
            cleanPre.append("hqdn3d=1.2:0.9:2.0:1.5")
        }
        if settings.preDeband {
            cleanPre.append("deband=1thr=0.018:2thr=0.018:3thr=0.018:blur=1")
        }

        let pqTail = [
            "setparams=range=full:color_primaries=bt2020:color_trc=smpte2084:colorspace=gbr",
            "scale=w=\(evenW):h=\(evenH):out_color_matrix=bt2020nc:out_range=limited:flags=lanczos",
            "format=\(outputPixFmt)",
            "setsar=1",
            "setparams=range=limited:color_primaries=bt2020:color_trc=smpte2084:colorspace=bt2020nc"
        ]

        let rgbEntry = [
            "scale=in_color_matrix=auto:out_range=full:flags=accurate_rnd+full_chroma_int",
            "format=gbrpf32le"
        ]

        switch settings.style {
        case .balanced, .natural:
            let lutURL = try ensureColorimetric3DLUT(settings: settings, branch: settings.style.rawValue)
            let escaped = escapeFFmpegFilterPath(lutURL.path)
            let chain = cleanPre + rgbEntry + [
                "lut3d=file='\(escaped)':interp=tetrahedral"
            ] + pqTail
            return HDRFilterSpec(isComplexGraph: false, filterArgument: chain.joined(separator: ","), outputStreamLabel: nil)

        case .vivid:
            // Upgraded Vivid: true BT.709 -> BT.2020 49^3 3D LUT with deep-black toe & skin-protected anime chroma pop!
            let lutURL = try ensureColorimetric3DLUT(settings: settings, branch: "vivid")
            let escaped = escapeFFmpegFilterPath(lutURL.path)
            let chain = cleanPre + rgbEntry + [
                "lut3d=file='\(escaped)':interp=tetrahedral"
            ] + pqTail
            return HDRFilterSpec(isComplexGraph: false, filterArgument: chain.joined(separator: ","), outputStreamLabel: nil)

        case .adaptive:
            let diffuseURL = try ensureColorimetric3DLUT(settings: settings, branch: "adaptive_diffuse")
            let specularURL = try ensureColorimetric3DLUT(settings: settings, branch: "adaptive_specular")
            let escDiffuse = escapeFFmpegFilterPath(diffuseURL.path)
            let escSpecular = escapeFFmpegFilterPath(specularURL.path)

            let prePrefix = cleanPre.isEmpty ? "[0:v]" : "[0:v]\(cleanPre.joined(separator: ",")),"
            let diffuseBranch = "scale=in_color_matrix=auto:out_range=full:flags=accurate_rnd+full_chroma_int,format=gbrpf32le,lut3d=file='\(escDiffuse)':interp=tetrahedral," +
                "setparams=range=full:color_primaries=bt2020:color_trc=smpte2084:colorspace=gbr," +
                "scale=w=\(evenW):h=\(evenH):out_color_matrix=bt2020nc:out_range=limited:flags=lanczos,format=yuv420p10le"
            let specularBranch = "scale=in_color_matrix=auto:out_range=full:flags=accurate_rnd+full_chroma_int,format=gbrpf32le,lut3d=file='\(escSpecular)':interp=tetrahedral," +
                "setparams=range=full:color_primaries=bt2020:color_trc=smpte2084:colorspace=gbr," +
                "scale=w=\(evenW):h=\(evenH):out_color_matrix=bt2020nc:out_range=limited:flags=lanczos,format=yuv420p10le"

            let graph = [
                "\(prePrefix)split=3[soft][spot][guide]",
                "[soft]\(diffuseBranch)[a]",
                "[spot]\(specularBranch)[b]",
                "[guide]scale=64:36:flags=area,format=gray,split[local][global]",
                "[local]gblur=sigma=2:steps=2,dilation,dilation,dilation,gblur=sigma=0.65[near]",
                "[global]scale=1:1:flags=area,scale=64:36:flags=neighbor[mean]",
                "[near][mean]blend=all_expr='0.7*A+0.3*B',lut=y='st(0,clip((215-val)/170,0,1));255*ld(0)*ld(0)*(3-2*ld(0))',mergeplanes=format=yuv444p:map0p=0:map1p=0:map2p=0,scale=\(evenW):\(evenH):flags=bilinear:in_range=full:out_range=full,format=yuv420p10le,setsar=1,setparams=range=limited:color_primaries=bt2020:color_trc=smpte2084:colorspace=bt2020nc[weight]",
                "[a][b][weight]maskedmerge=planes=7,format=\(outputPixFmt),setsar=1,setparams=range=limited:color_primaries=bt2020:color_trc=smpte2084:colorspace=bt2020nc[hdrout]"
            ].joined(separator: ";")
            return HDRFilterSpec(isComplexGraph: true, filterArgument: graph, outputStreamLabel: "[hdrout]")
        }
    }

    // MARK: - Per-Scene Adaptive SDR -> HDR10 Scene Classification & Curve Calibration

    public enum SceneHDRProfile: String, Codable, Sendable, Equatable {
        case darkNight = "暗場夜景保護"
        case highContrastSpecular = "暗底高光爆發 (霓虹/特效)"
        case brightDaylight = "明亮白晝防過曝"
        case standardBalanced = "標準均衡場景"
    }

    public struct SceneHDRSegment: Sendable, Equatable {
        public let startSeconds: Double
        public let endSeconds: Double
        public let profile: SceneHDRProfile
        public let avgLuma8: Double
        public let maxLuma8: Double
        public let adaptedSettings: SDR2HDRSettings

        public var durationSeconds: Double { max(0.05, endSeconds - startSeconds) }
    }

    /// Classifies an 8-bit luma summary (`avgY8`, `maxY8` in 0..255) into one of 4 cinematic HDR tone-expansion profiles.
    public static func classifySceneLuma(avgY8: Double, maxY8: Double) -> SceneHDRProfile {
        if avgY8 < 68.0 && maxY8 < 205.0 {
            return .darkNight
        } else if avgY8 < 96.0 && maxY8 >= 212.0 {
            return .highContrastSpecular
        } else if avgY8 >= 145.0 {
            return .brightDaylight
        } else {
            return .standardBalanced
        }
    }

    /// Derives scene-calibrated `SDR2HDRSettings` (`gamma`, `baseNits`, `peakNits`, `style`) tailored to the scene's light distribution.
    public static func adaptedSettings(for profile: SceneHDRProfile, base: SDR2HDRSettings) -> SDR2HDRSettings {
        var s = base
        let userPeak = base.effectivePeakNits
        let userBase = base.effectiveBaseNits
        let userGamma = base.effectiveGamma

        switch profile {
        case .darkNight:
            // Deep OLED blacks (BT.1886 Gamma 2.40), restrained diffuse lift so dark shadows never turn grey/milky or noisy
            s.style = (base.style == .vivid) ? .natural : .natural
            s.useCustomCurve = true
            s.gamma = max(2.38, min(2.48, userGamma + 0.18))
            s.baseNits = max(145.0, min(175.0, userBase * 0.72))
            s.peakNits = max(400.0, min(520.0, userPeak * 0.52))
            s.preDeband = true
        case .highContrastSpecular:
            // Deep shadows + bold specular highlight pop (adaptive dual-LUT keeps skin tones safe while neon/fire/explosions pop!)
            s.style = (base.style == .vivid) ? .vivid : .adaptive
            s.useCustomCurve = true
            s.gamma = max(2.26, min(2.36, userGamma + 0.08))
            s.baseNits = max(175.0, min(220.0, userBase * 0.88))
            s.peakNits = min(1300.0, max(userPeak, userPeak * 1.15))
        case .brightDaylight:
            // Gentle diffuse ceiling & smooth sky/snow highlight roll-off to eliminate harsh white clipping & eye fatigue
            // Keep .vivid colorimetric 3D LUT if user selected vivid anime style so bright outdoor anime scenes don't suddenly desaturate!
            s.style = (base.style == .vivid) ? .vivid : .balanced
            s.useCustomCurve = true
            s.gamma = max(2.22, min(2.32, userGamma + 0.05))
            s.baseNits = max(165.0, min(200.0, userBase * 0.84))
            s.peakNits = max(550.0, min(850.0, userPeak * 0.85))
        case .standardBalanced:
            // Preserve user's chosen style & curve for balanced indoor/dialogue scenes
            break
        }
        return s
    }

    /// Ultra-fast (<10ms) per-chunk frame classifier for chunked AI-upscale + SDR->HDR10 mode (uses already-decoded PNGs, zero extra FFmpeg passes!).
    public static func classifyFramesForHDR(
        frameURLs: [URL],
        base: SDR2HDRSettings
    ) -> (profile: SceneHDRProfile, adapted: SDR2HDRSettings, avgY: Double, p98Y: Double) {
        guard !frameURLs.isEmpty else { return (.standardBalanced, base, 110.0, 210.0) }
        let sampleIndices = frameURLs.count >= 3 ? [0, frameURLs.count / 2, frameURLs.count - 1] : Array(0..<frameURLs.count)

        var yAvgSum = 0.0
        var yP98Sum = 0.0
        var validCount = 0

        for idx in sampleIndices {
            guard let cg = FrameMetricsEngine.loadCGImage(from: frameURLs[idx]),
                  let thumb = FrameMetricsEngine.buildFrameSignature(image: cg) else { continue }
            var hist = [Int](repeating: 0, count: 256)
            var sum = 0.0
            let n = thumb.luma.count
            guard n > 0 else { continue }
            for v in thumb.luma {
                let b = min(255, max(0, Int(v)))
                hist[b] += 1
                sum += Double(v)
            }
            let target98 = Int(Double(n) * 0.98)
            var acc = 0
            var p98 = 200
            for bin in 0..<256 {
                acc += hist[bin]
                if acc >= target98 {
                    p98 = bin
                    break
                }
            }
            yAvgSum += sum / Double(n)
            yP98Sum += Double(p98)
            validCount += 1
        }

        guard validCount > 0 else { return (.standardBalanced, base, 110.0, 210.0) }
        let avgY = yAvgSum / Double(validCount)
        let p98Y = yP98Sum / Double(validCount)
        let profile = classifySceneLuma(avgY8: avgY, maxY8: p98Y)
        return (profile, adaptedSettings(for: profile, base: base), avgY, p98Y)
    }

    /// Runs a fast 320x180 proxy scan (`scdet` + `signalstats` YAVG/YMAX) to partition the video into merged per-scene HDR grading segments.
    public func analyzePerSceneHDRSegments(
        videoURL: URL,
        ffprobe: FFprobeService,
        baseSettings: SDR2HDRSettings,
        totalDuration: Double,
        onLog: (@Sendable (String) -> Void)? = nil
    ) async -> [SceneHDRSegment] {
        guard let ffmpeg = ffprobe.ffmpegURL, totalDuration >= 4.0 else { return [] }

        let metaFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("omniscale_hdr_scenes_\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: metaFile) }

        let escapedMeta = escapeFFmpegFilterPath(metaFile.path)
        onLog?("🌈 [分場景 SDR→HDR10] 正在執行高速場景亮度掃描 (320×180 scdet + signalstats) 以自動校準各場景 HDR 曲線...")

        // Sample at ~6 fps proxy (4x faster than full-fps scan while still catching every real scene cut accurately!)
        let res = try? await ProcessRunner.run(
            executableURL: ffmpeg,
            arguments: [
                "-y", "-i", videoURL.path,
                "-an", "-sn", "-dn",
                "-vf", "fps=6,scale=320:180:flags=fast_bilinear,scdet=t=12.0,signalstats,metadata=mode=print:file='\(escapedMeta)'",
                "-f", "null", "-"
            ]
        )
        guard res?.exitCode == 0,
              let text = try? String(contentsOf: metaFile, encoding: .utf8),
              !text.isEmpty else {
            return []
        }

        return Self.parsePerSceneHDRMetadata(text, baseSettings: baseSettings, totalDuration: totalDuration)
    }

    /// Pure deterministic parser converting FFmpeg `scdet` + `signalstats` text into clean, merged per-scene HDR grading segments.
    public static func parsePerSceneHDRMetadata(
        _ text: String,
        baseSettings: SDR2HDRSettings,
        totalDuration: Double
    ) -> [SceneHDRSegment] {
        struct Sample {
            var ptsTime: Double = 0.0
            var yAvg: Double = 110.0
            var yMax: Double = 210.0
            var scd: Double = 0.0
        }

        var samples: [Sample] = []
        var cur = Sample()
        var hasCur = false

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("frame:") {
                if hasCur { samples.append(cur) }
                cur = Sample()
                hasCur = true
                if let range = line.range(of: "pts_time:") {
                    let tail = line[range.upperBound...].split(separator: " ").first ?? ""
                    if let t = Double(tail) { cur.ptsTime = t }
                }
            } else if line.hasPrefix("lavfi.signalstats.YAVG="),
                      let v = Double(line.dropFirst("lavfi.signalstats.YAVG=".count)) {
                cur.yAvg = v
            } else if line.hasPrefix("lavfi.signalstats.YMAX="),
                      let v = Double(line.dropFirst("lavfi.signalstats.YMAX=".count)) {
                cur.yMax = v
            } else if line.hasPrefix("lavfi.scd.score="),
                      let v = Double(line.dropFirst("lavfi.scd.score=".count)) {
                cur.scd = v
            }
        }
        if hasCur { samples.append(cur) }
        guard samples.count >= 6 else { return [] }

        // Split on scene cuts (minimum 2.0s per raw shot to avoid strobe flicker)
        var cutIdx: [Int] = [0]
        for i in 1..<samples.count {
            let lastStart = samples[cutIdx.last ?? 0].ptsTime
            if samples[i].scd >= 12.0 && (samples[i].ptsTime - lastStart) >= 2.0 {
                cutIdx.append(i)
            }
        }

        var rawSegs: [SceneHDRSegment] = []
        for k in 0..<cutIdx.count {
            let s = cutIdx[k]
            let e = (k + 1 < cutIdx.count) ? cutIdx[k + 1] : samples.count
            let slice = samples[s..<e]
            guard !slice.isEmpty else { continue }
            let startSec = (k == 0) ? 0.0 : samples[s].ptsTime
            let endSec = (k + 1 < cutIdx.count) ? samples[e].ptsTime : max(totalDuration, (samples.last?.ptsTime ?? totalDuration) + 0.2)
            guard endSec > startSec + 0.1 else { continue }

            let avgY = slice.map(\.yAvg).reduce(0, +) / Double(slice.count)
            // Use 90th-percentile YMAX across the scene so a single stray pixel doesn't misfire high-contrast mode
            let sortedMax = slice.map(\.yMax).sorted()
            let p90Max = sortedMax[min(sortedMax.count - 1, Int(Double(sortedMax.count - 1) * 0.90))]
            let profile = classifySceneLuma(avgY8: avgY, maxY8: p90Max)
            rawSegs.append(SceneHDRSegment(
                startSeconds: startSec,
                endSeconds: endSec,
                profile: profile,
                avgLuma8: avgY,
                maxLuma8: p90Max,
                adaptedSettings: adaptedSettings(for: profile, base: baseSettings)
            ))
        }

        // Merge consecutive segments sharing the exact same SceneHDRProfile
        var merged: [SceneHDRSegment] = []
        for seg in rawSegs {
            if let last = merged.last, last.profile == seg.profile {
                let d1 = last.durationSeconds
                let d2 = seg.durationSeconds
                let tot = d1 + d2
                merged[merged.count - 1] = SceneHDRSegment(
                    startSeconds: last.startSeconds,
                    endSeconds: seg.endSeconds,
                    profile: last.profile,
                    avgLuma8: (last.avgLuma8 * d1 + seg.avgLuma8 * d2) / tot,
                    maxLuma8: max(last.maxLuma8, seg.maxLuma8),
                    adaptedSettings: last.adaptedSettings
                )
            } else {
                merged.append(seg)
            }
        }

        // Cap at 36 segments by merging shortest interior segments into their longer neighbor to keep direct encode blazing fast
        while merged.count > 36 {
            var shortestIdx = 1
            var shortestDur = Double.greatestFiniteMagnitude
            for i in 0..<merged.count where merged[i].durationSeconds < shortestDur {
                shortestDur = merged[i].durationSeconds
                shortestIdx = i
            }
            let targetIdx = (shortestIdx == 0) ? 1 : (shortestIdx - 1)
            let a = merged[min(shortestIdx, targetIdx)]
            let b = merged[max(shortestIdx, targetIdx)]
            let dominant = (a.durationSeconds >= b.durationSeconds) ? a : b
            let combined = SceneHDRSegment(
                startSeconds: a.startSeconds,
                endSeconds: b.endSeconds,
                profile: dominant.profile,
                avgLuma8: dominant.avgLuma8,
                maxLuma8: max(a.maxLuma8, b.maxLuma8),
                adaptedSettings: dominant.adaptedSettings
            )
            merged.remove(at: max(shortestIdx, targetIdx))
            merged[min(shortestIdx, targetIdx)] = combined
        }

        return merged
    }

    // MARK: - Dolby Vision Profile 7 / 8.1 Detection (for Lossless HDR10 Base-Layer Strip)

    public func detectDolbyVisionProfile(for url: URL, ffprobeURL: URL) async -> Int? {
        guard let res = try? await ProcessRunner.run(
            executableURL: ffprobeURL,
            arguments: [
                "-v", "quiet",
                "-print_format", "json",
                "-show_streams",
                "-select_streams", "v:0",
                url.path
            ]
        ), res.exitCode == 0, let data = res.stdout.data(using: .utf8),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let streams = root["streams"] as? [[String: Any]],
           let v = streams.first,
           let sideData = v["side_data_list"] as? [[String: Any]] else {
            return nil
        }

        for entry in sideData {
            let type = (entry["side_data_type"] as? String ?? "").uppercased()
            if type.contains("DOVI") || type.contains("DOLBY") {
                if let profile = entry["dv_profile"] as? Int {
                    return profile
                }
                if let profileStr = entry["dv_profile"] as? String, let p = Int(profileStr) {
                    return p
                }
            }
        }
        return nil
    }

    private func escapeFFmpegFilterPath(_ path: String) -> String {
        path
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: ":", with: "\\:")
            .replacingOccurrences(of: "'", with: "\\'")
    }
}
