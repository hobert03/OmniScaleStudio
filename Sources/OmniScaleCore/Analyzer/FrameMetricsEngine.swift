import Foundation
import CoreGraphics
import ImageIO
import Accelerate
import Vision

public struct FrameSpatialMetrics: Sendable {
    public let flatRegionRatio: Double        // 0...1 (high in 2D anime)
    public let lineArtRatio: Double           // 0...1 (sharp dark outlines over flat regions)
    public let colorQuantizationScore: Double // 0...1 (high in cel-shaded anime, 6-bit precision)
    public let saturationVividness: Double    // 0...1
    public let noiseScore: Double             // 0...100
    public let blockinessScore: Double        // 0...100
    public let sharpnessScore: Double         // 0...100
    public let bandingScore: Double           // 0...100
    public let celLineCrispness: Double       // 0...100 (ink-edge acutance independent of flat cel area)
    public let photographicSkinRatio: Double  // 0...1 (natural YCbCr skin-tone pixels with micro-gradient)
    public let humanFaceDetected: Bool        // Apple Vision high-confidence real human face detection

    public init(
        flatRegionRatio: Double,
        lineArtRatio: Double,
        colorQuantizationScore: Double,
        saturationVividness: Double,
        noiseScore: Double,
        blockinessScore: Double,
        sharpnessScore: Double,
        bandingScore: Double,
        celLineCrispness: Double = 55.0,
        photographicSkinRatio: Double = 0.0,
        humanFaceDetected: Bool = false
    ) {
        self.flatRegionRatio = flatRegionRatio
        self.lineArtRatio = lineArtRatio
        self.colorQuantizationScore = colorQuantizationScore
        self.saturationVividness = saturationVividness
        self.noiseScore = noiseScore
        self.blockinessScore = blockinessScore
        self.sharpnessScore = sharpnessScore
        self.bandingScore = bandingScore
        self.celLineCrispness = celLineCrispness
        self.photographicSkinRatio = photographicSkinRatio
        self.humanFaceDetected = humanFaceDetected
    }
}

public struct FrameThumbnailBuffer: Sendable {
    public let width: Int
    public let height: Int
    public let luma: [UInt8]
    public let colorHist: [Float]           // 48-bin RGB normalized histogram (16 bins per channel)
}

public enum FrameMetricsEngine {

    public static func loadCGImage(from url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// Analyze spatial visual quality on native (unscaled) crops so 8x8 DCT blocks and detail noise remain intact.
    /// For HD/1080p/4K frames (>=960x540), evaluates 5 native 8-aligned regions (Center + 4 quadrants) with worst-region
    /// weighting for noise/blockiness/banding so localized detail noise or dark-corner artifacts cannot hide!
    public static func analyzeSpatialMetrics(image: CGImage) -> FrameSpatialMetrics {
        let origW = image.width
        let origH = image.height
        guard origW >= 16, origH >= 16 else {
            return FrameSpatialMetrics(
                flatRegionRatio: 0.3, lineArtRatio: 0.1, colorQuantizationScore: 0.3,
                saturationVividness: 0.3, noiseScore: 10, blockinessScore: 10, sharpnessScore: 50, bandingScore: 10
            )
        }

        // Fast native Apple Vision human face detector runs ONCE on the full frame
        let humanFaceDetected = detectHumanFace(in: image)

        if origW >= 960 && origH >= 540 {
            let cw = (min(origW, 480) / 8) * 8
            let ch = (min(origH, 360) / 8) * 8
            let qw = (min(origW / 3, 320) / 8) * 8
            let qh = (min(origH / 3, 240) / 8) * 8

            func alignedRect(centerX: Int, centerY: Int, w: Int, h: Int) -> CGRect {
                let x = max(0, min(origW - w, ((centerX - w / 2) / 8) * 8))
                let y = max(0, min(origH - h, ((centerY - h / 2) / 8) * 8))
                return CGRect(x: x, y: y, width: w, height: h)
            }

            let rects: [(CGRect, Double)] = [
                (alignedRect(centerX: origW / 2, centerY: origH / 2, w: cw, h: ch), 0.36),
                (alignedRect(centerX: origW / 4, centerY: origH / 4, w: qw, h: qh), 0.16),
                (alignedRect(centerX: (origW * 3) / 4, centerY: origH / 4, w: qw, h: qh), 0.16),
                (alignedRect(centerX: origW / 4, centerY: (origH * 3) / 4, w: qw, h: qh), 0.16),
                (alignedRect(centerX: (origW * 3) / 4, centerY: (origH * 3) / 4, w: qw, h: qh), 0.16)
            ]

            var cropResults: [(FrameSpatialMetrics, Double)] = []
            cropResults.reserveCapacity(5)
            for (rect, weight) in rects {
                if let sub = image.cropping(to: rect) {
                    cropResults.append((analyzeSingleCrop(sub, humanFaceDetected: humanFaceDetected), weight))
                }
            }
            if !cropResults.isEmpty {
                let totalW = cropResults.reduce(0.0) { $0 + $1.1 }
                func wAvg(_ kp: KeyPath<FrameSpatialMetrics, Double>) -> Double {
                    cropResults.reduce(0.0) { $0 + $1.0[keyPath: kp] * $1.1 } / max(0.001, totalW)
                }
                func worstWeighted(_ kp: KeyPath<FrameSpatialMetrics, Double>, maxWeight: Double) -> Double {
                    let vals = cropResults.map { $0.0[keyPath: kp] }
                    let peak = vals.max() ?? 0.0
                    let mean = vals.reduce(0.0, +) / Double(vals.count)
                    return peak * maxWeight + mean * (1.0 - maxWeight)
                }
                return FrameSpatialMetrics(
                    flatRegionRatio: wAvg(\.flatRegionRatio),
                    lineArtRatio: wAvg(\.lineArtRatio),
                    colorQuantizationScore: wAvg(\.colorQuantizationScore),
                    saturationVividness: wAvg(\.saturationVividness),
                    noiseScore: min(100.0, worstWeighted(\.noiseScore, maxWeight: 0.58)),
                    blockinessScore: min(100.0, worstWeighted(\.blockinessScore, maxWeight: 0.50)),
                    sharpnessScore: wAvg(\.sharpnessScore),
                    bandingScore: min(100.0, worstWeighted(\.bandingScore, maxWeight: 0.50)),
                    celLineCrispness: wAvg(\.celLineCrispness),
                    photographicSkinRatio: wAvg(\.photographicSkinRatio),
                    humanFaceDetected: humanFaceDetected
                )
            }
        }

        // Standard single center 8-aligned crop for SD / small frames (<960x540)
        let maxCropW = min(origW, 640)
        let maxCropH = min(origH, 480)
        let cropW = (maxCropW / 8) * 8
        let cropH = (maxCropH / 8) * 8
        let originX = ((origW - cropW) / 2 / 8) * 8
        let originY = ((origH - cropH) / 2 / 8) * 8
        let targetImage = image.cropping(to: CGRect(x: originX, y: originY, width: cropW, height: cropH)) ?? image
        return analyzeSingleCrop(targetImage, humanFaceDetected: humanFaceDetected)
    }

    private static func analyzeSingleCrop(_ targetImage: CGImage, humanFaceDetected: Bool) -> FrameSpatialMetrics {
        let w = targetImage.width
        let h = targetImage.height

        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rgba,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return FrameSpatialMetrics(
                flatRegionRatio: 0.3, lineArtRatio: 0.1, colorQuantizationScore: 0.3,
                saturationVividness: 0.3, noiseScore: 10, blockinessScore: 10, sharpnessScore: 50, bandingScore: 10
            )
        }
        ctx.draw(targetImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        let pixelCount = w * h
        var luma = [Float](repeating: 0, count: pixelCount)
        var satSum: Double = 0
        var highSatCount = 0
        var skinLikeCount = 0

        for i in 0..<pixelCount {
            let idx = i * 4
            let r = Float(rgba[idx])
            let g = Float(rgba[idx + 1])
            let b = Float(rgba[idx + 2])
            let yVal = 0.299 * r + 0.587 * g + 0.114 * b
            luma[i] = yVal

            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            if maxC > 15 {
                let sat = Double((maxC - minC) / maxC)
                satSum += sat
                if sat > 0.45 { highSatCount += 1 }
            }
            // Natural photographic skin tone cluster in YCbCr (avoids overly vivid anime peach)
            let cb = 128.0 - 0.168736 * r - 0.331264 * g + 0.5 * b
            let cr = 128.0 + 0.5 * r - 0.418688 * g - 0.081312 * b
            if yVal > 50 && yVal < 235 && cb >= 82 && cb <= 125 && cr >= 134 && cr <= 170 && (r - b) > 12 && (r - b) < 95 {
                skinLikeCount += 1
            }
        }
        let saturationVividness = min(1.0, (Double(highSatCount) / Double(pixelCount)) * 1.4 + (satSum / Double(pixelCount)) * 0.4)
        let rawSkinRatio = Double(skinLikeCount) / Double(max(1, pixelCount))

        // 1. Flat region ratio, line-art ratio, Immerkaer noise, Laplacian sharpness, and banding
        var flatCount = 0
        var lineArtCount = 0
        var edgeCount = 0
        var bandingStepCount = 0
        var smoothNeighborCount = 0

        var laplacianSum: Double = 0
        var laplacianSqSum: Double = 0
        var edgeSharpRatioSum: Double = 0
        var edgeSharpCount = 0
        var noiseSamples: [Float] = []
        noiseSamples.reserveCapacity(pixelCount / 4)
        var detailNoiseSamples: [Float] = []
        detailNoiseSamples.reserveCapacity(pixelCount / 4)
        var isolatedSpeckleCount = 0

        let interiorCount = max(1, (w - 2) * (h - 2))
        for y in 1..<(h - 1) {
            let row = y * w
            let rowUp = (y - 1) * w
            let rowDn = (y + 1) * w
            for x in 1..<(w - 1) {
                let c = luma[row + x]
                let l = luma[row + x - 1]
                let r = luma[row + x + 1]
                let u = luma[rowUp + x]
                let d = luma[rowDn + x]
                let ul = luma[rowUp + x - 1]
                let ur = luma[rowUp + x + 1]
                let dl = luma[rowDn + x - 1]
                let dr = luma[rowDn + x + 1]

                // Sobel magnitude approximation
                let gx = abs((ur + 2 * r + dr) - (ul + 2 * l + dl)) * 0.25
                let gy = abs((dl + 2 * d + dr) - (ul + 2 * u + ur)) * 0.25
                let grad = gx + gy

                // 3x3 Immerkaer high-pass response: vanishes on clean straight/diagonal edges,
                // spikes strongly on 2D uncorrelated noise, grain, mosquito ringing & oversharpened speckles!
                let immer = abs(ul - 2 * u + ur - 2 * l + 4 * c - 2 * r + dl - 2 * d + dr)

                // Isolated impulse/speckle noise detector: true edges/text continue along >=1 neighbor,
                // while grain/mosquito speckles strictly pop >10.5 luma above or below ALL 4 orthogonal neighbors!
                let maxN4 = max(max(l, r), max(u, d))
                let minN4 = min(min(l, r), min(u, d))
                if (c > maxN4 + 10.5) || (c < minN4 - 10.5) {
                    isolatedSpeckleCount += 1
                }

                if grad < 4.5 {
                    flatCount += 1
                    if (x + y) % 2 == 0 {
                        noiseSamples.append(immer)
                    }

                    // Banding check: sudden 1..3 LSB steps in otherwise flat neighborhoods
                    let dh = abs(c - r)
                    let dv = abs(c - d)
                    smoothNeighborCount += 1
                    if (dh >= 1.0 && dh <= 3.0 && abs(l - c) < 0.4) || (dv >= 1.0 && dv <= 3.0 && abs(u - c) < 0.4) {
                        bandingStepCount += 1
                    }
                } else {
                    // Capture noise & mosquito ringing INSIDE textured/detail regions (previously completely ignored!)
                    if grad <= 55.0 && (x + y) % 2 == 0 {
                        detailNoiseSamples.append(immer)
                    }
                    if grad > 28.0 {
                        edgeCount += 1
                        // Anime line art: dark pixel surrounded by much brighter flat neighbors
                        let maxNeighbor = max(max(l, r), max(u, d))
                        if maxNeighbor - c > 35.0 && c < 110.0 {
                            lineArtCount += 1
                        }
                    }
                }

                // Standard 4-neighbor Laplacian for sharpness
                let lap = Double(abs(4 * c - l - r - u - d))
                laplacianSum += lap
                laplacianSqSum += lap * lap

                // Cel-anime ink-line crispness: evaluate edge acutance ONLY on strong edges
                // so 75%+ flat painted cel backgrounds never dilute blurry ink-line detection!
                if grad > 20.0 {
                    // Tight 1-2px ink lines have high |Laplacian|/grad (~0.8..1.8); blurry 4-6px upscaled edges drop <0.45
                    let acutance = min(2.2, lap / Double(grad))
                    // Combine acutance with absolute edge contrast (capped)
                    let contrastBoost = min(1.0, Double(grad) / 90.0)
                    edgeSharpRatioSum += acutance * 0.72 + contrastBoost * 0.65
                    edgeSharpCount += 1
                }
            }
        }

        let flatRegionRatio = Double(flatCount) / Double(interiorCount)
        let lineArtRatio = edgeCount > 0 ? min(1.0, Double(lineArtCount) / Double(max(1, edgeCount))) : 0.0

        // 2. Patch color quantization using 6-bit RGB (64 levels/ch) so smooth TV drama walls/skin
        // gradients aren't falsely counted as cel-painted flat anime blocks!
        let blocksX = w / 8
        let blocksY = h / 8
        var lowColorBlockCount = 0
        var microGradientBlocks = 0
        var totalBlocks = 0
        for by in 0..<blocksY {
            for bx in 0..<blocksX {
                totalBlocks += 1
                var bins = Set<UInt32>()
                bins.reserveCapacity(16)
                for dy in stride(from: 0, to: 8, by: 2) {
                    let py = by * 8 + dy
                    for dx in stride(from: 0, to: 8, by: 2) {
                        let px = bx * 8 + dx
                        let idx = (py * w + px) * 4
                        let qR = UInt32(rgba[idx] >> 2)
                        let qG = UInt32(rgba[idx + 1] >> 2)
                        let qB = UInt32(rgba[idx + 2] >> 2)
                        bins.insert((qR << 12) | (qG << 6) | qB)
                    }
                }
                if bins.count <= 3 {
                    lowColorBlockCount += 1
                } else if bins.count >= 6 {
                    microGradientBlocks += 1
                }
            }
        }
        let colorQuantizationScore = totalBlocks > 0 ? Double(lowColorBlockCount) / Double(totalBlocks) : 0.3
        let microGradientRatio = totalBlocks > 0 ? Double(microGradientBlocks) / Double(totalBlocks) : 0.4
        // True photographic skin combines natural skin-tone presence with continuous micro-gradients (unlike flat anime skin!)
        let photographicSkinRatio = min(1.0, rawSkinRatio * (0.35 + microGradientRatio * 1.4))

        // 3. Combined Noise score (flat-region Immerkaer + detail-region Immerkaer + isolated speckle impulse ratio)
        var flatNoiseScore: Double = 0
        if !noiseSamples.isEmpty {
            noiseSamples.sort()
            let median = Double(noiseSamples[noiseSamples.count / 2])
            // Immerkaer normalization factor: sqrt(pi/2) / 6 ≈ 0.2088; MAD scaling ≈ 1.4826
            let sigma = median * 0.2088 * 1.4826
            flatNoiseScore = min(100.0, max(0.0, sigma * 11.5))
        }
        var detailNoiseScore: Double = 0
        if detailNoiseSamples.count >= 64 {
            detailNoiseSamples.sort()
            // Use 65th percentile in detail zones to catch localized mosquito/grain clusters without tripping on isolated corners
            let p65 = Double(detailNoiseSamples[min(detailNoiseSamples.count - 1, Int(Double(detailNoiseSamples.count) * 0.65))])
            let detailSigma = p65 * 0.2088 * 1.15
            // Subtract mild texture floor (~1.1) so clean high-detail scenes stay low, while noisy details spike sharply
            detailNoiseScore = min(100.0, max(0.0, (detailSigma - 1.1) * 10.5))
        }
        let speckleRatio = Double(isolatedSpeckleCount) / Double(interiorCount)
        let specklePenalty = min(55.0, max(0.0, (speckleRatio - 0.014) * 260.0))
        let noiseScore = min(100.0, max(flatNoiseScore, detailNoiseScore * 0.90) + specklePenalty)

        // 4. 8x8 DCT Blockiness score (Wang-Bovik boundary vs interior gradient ratio, excluding strong structural line-art)
        var boundaryDiffSum: Double = 0
        var boundaryCount = 0
        var interiorDiffSum: Double = 0
        var interiorDiffCount = 0
        let maxBlockEdge: Double = 24.0

        for y in 0..<h {
            let row = y * w
            for x in 1..<(w - 1) {
                let d = Double(abs(luma[row + x] - luma[row + x - 1]))
                if d > maxBlockEdge { continue }
                if x % 8 == 0 {
                    boundaryDiffSum += d
                    boundaryCount += 1
                } else {
                    interiorDiffSum += d
                    interiorDiffCount += 1
                }
            }
        }
        for y in 1..<(h - 1) {
            let row = y * w
            let prev = (y - 1) * w
            for x in 0..<w {
                let d = Double(abs(luma[row + x] - luma[prev + x]))
                if d > maxBlockEdge { continue }
                if y % 8 == 0 {
                    boundaryDiffSum += d
                    boundaryCount += 1
                } else {
                    interiorDiffSum += d
                    interiorDiffCount += 1
                }
            }
        }
        let avgBoundary = boundaryCount > 0 ? boundaryDiffSum / Double(boundaryCount) : 0
        let avgInterior = interiorDiffCount > 0 ? interiorDiffSum / Double(interiorDiffCount) : 0
        let blockinessScore: Double
        if avgBoundary < 0.45 {
            blockinessScore = 0
        } else {
            let blockRatio = avgBoundary / max(0.35, avgInterior)
            // Ratio ~1.0 means no blocking; >1.08 starts showing visible H.264/JPEG blocks; >=1.35 is severe
            blockinessScore = min(100.0, max(0.0, (blockRatio - 1.02) * 240.0))
        }

        // 5. Sharpness score from Laplacian standard deviation, de-biased against high-frequency noise inflation!
        let lapMean = laplacianSum / Double(interiorCount)
        let lapVar = max(0.0, (laplacianSqSum / Double(interiorCount)) - lapMean * lapMean)
        let lapStd = sqrt(lapVar)
        // Noise inflates Laplacian std artificially -> discount raw sharpness proportional to detected noise & speckles
        let rawSharpness = min(100.0, max(0.0, (lapStd / 36.0) * 100.0))
        let noiseInflationDiscount = max(0.0, (noiseScore - 14.0) * 0.65) + specklePenalty * 0.45
        let sharpnessScore = min(100.0, max(0.0, rawSharpness - noiseInflationDiscount))

        // 6. Banding score
        let bandingRatio = smoothNeighborCount > 0 ? Double(bandingStepCount) / Double(smoothNeighborCount) : 0
        let bandingScore = min(100.0, max(0.0, bandingRatio * 240.0))

        // 7. Cel-Anime Line Crispness (0..100): measures actual ink-line acutance on strong edges
        let celLineCrispness: Double
        if edgeSharpCount >= 20 {
            let meanEdgeMetric = edgeSharpRatioSum / Double(edgeSharpCount)
            // Empirically: blurry 480p->1920p cel lines ~0.48..0.68 -> 30..48; crisp BD/ESRGAN lines ~0.95..1.35 -> 68..96
            celLineCrispness = min(100.0, max(5.0, (meanEdgeMetric - 0.18) / 1.15 * 100.0))
        } else {
            celLineCrispness = sharpnessScore
        }

        return FrameSpatialMetrics(
            flatRegionRatio: flatRegionRatio,
            lineArtRatio: lineArtRatio,
            colorQuantizationScore: colorQuantizationScore,
            saturationVividness: saturationVividness,
            noiseScore: noiseScore,
            blockinessScore: blockinessScore,
            sharpnessScore: sharpnessScore,
            bandingScore: bandingScore,
            celLineCrispness: celLineCrispness,
            photographicSkinRatio: photographicSkinRatio,
            humanFaceDetected: humanFaceDetected
        )
    }

    /// Uses macOS Vision Neural Engine to detect REAL photographic human faces while explicitly
    /// rejecting 2D anime / cartoon faces (which Vision can also detect, but have flat cel fills or dark ink outlines!).
    private static func detectHumanFace(in image: CGImage) -> Bool {
        guard image.width >= 64, image.height >= 64 else { return false }
        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
            guard let results = request.results, !results.isEmpty else { return false }
            let imgW = CGFloat(image.width)
            let imgH = CGFloat(image.height)
            for face in results {
                let area = face.boundingBox.width * face.boundingBox.height
                guard face.confidence >= 0.80, area >= 0.004 else { continue }
                // Convert Vision normalized lower-left box to CGImage upper-left pixel rect
                let rx = max(0, face.boundingBox.origin.x * imgW)
                let ry = max(0, (1.0 - face.boundingBox.origin.y - face.boundingBox.height) * imgH)
                let rw = min(imgW - rx, face.boundingBox.width * imgW)
                let rh = min(imgH - ry, face.boundingBox.height * imgH)
                guard rw >= 16, rh >= 16,
                      let faceCrop = image.cropping(to: CGRect(x: rx, y: ry, width: rw, height: rh)) else {
                    continue
                }
                if isPhotographicFace(faceCrop) {
                    return true
                }
            }
            return false
        } catch {
            return false
        }
    }

    /// Distinguishes a real photographic human face (rich 3D shading entropy, natural tonal continuity)
    /// from a 2D anime/cartoon face (flat cel cheek/forehead fills + sharp dark ink outlines).
    private static func isPhotographicFace(_ faceImage: CGImage) -> Bool {
        let s = 48
        var rgba = [UInt8](repeating: 0, count: s * s * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rgba, width: s, height: s, bitsPerComponent: 8, bytesPerRow: s * 4,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return false }
        ctx.interpolationQuality = .medium
        ctx.draw(faceImage, in: CGRect(x: 0, y: 0, width: s, height: s))

        var luma = [Float](repeating: 0, count: s * s)
        var bins = Set<UInt32>()
        bins.reserveCapacity(128)
        for i in 0..<(s * s) {
            let idx = i * 4
            let r = rgba[idx], g = rgba[idx + 1], b = rgba[idx + 2]
            luma[i] = 0.299 * Float(r) + 0.587 * Float(g) + 0.114 * Float(b)
            // 5-bit per channel quantization
            let key = (UInt32(r >> 3) << 10) | (UInt32(g >> 3) << 5) | UInt32(b >> 3)
            bins.insert(key)
        }

        var flatPixels = 0
        var inkPixels = 0
        let interior = (s - 2) * (s - 2)
        for y in 1..<(s - 1) {
            let row = y * s
            for x in 1..<(s - 1) {
                let c = luma[row + x]
                let maxDiff = max(
                    max(abs(c - luma[row + x - 1]), abs(c - luma[row + x + 1])),
                    max(abs(c - luma[(y - 1) * s + x]), abs(c - luma[(y + 1) * s + x]))
                )
                if maxDiff < 3.5 {
                    flatPixels += 1
                }
                let maxN = max(max(luma[row + x - 1], luma[row + x + 1]), max(luma[(y - 1) * s + x], luma[(y + 1) * s + x]))
                if c < 65 && (maxN - c) > 75 {
                    inkPixels += 1
                }
            }
        }
        let flatRatio = Double(flatPixels) / Double(max(1, interior))
        let inkRatio = Double(inkPixels) / Double(max(1, interior))

        // Anime faces have large uniform cel-painted areas (flatRatio >= 0.68), few quantized colors (< 28),
        // or pitch-black cel ink outlines (inkRatio > 0.045) -> reject as non-photographic!
        if flatRatio >= 0.68 || bins.count < 28 || inkRatio > 0.045 {
            return false
        }
        return true
    }

    /// Build compact 160x90 grayscale + 48-bin RGB histogram signature for ultra-fast SVFI dedup & scene-cut detection.
    public static func buildFrameSignature(from url: URL, targetW: Int = 160, targetH: Int = 90) -> FrameThumbnailBuffer? {
        guard let img = loadCGImage(from: url) else { return nil }
        return buildFrameSignature(image: img, targetW: targetW, targetH: targetH)
    }

    public static func buildFrameSignature(image: CGImage, targetW: Int = 160, targetH: Int = 90) -> FrameThumbnailBuffer? {
        var rgba = [UInt8](repeating: 0, count: targetW * targetH * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rgba,
            width: targetW,
            height: targetH,
            bitsPerComponent: 8,
            bytesPerRow: targetW * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))

        let count = targetW * targetH
        var luma = [UInt8](repeating: 0, count: count)
        var hist = [Float](repeating: 0, count: 48)

        for i in 0..<count {
            let idx = i * 4
            let r = rgba[idx]
            let g = rgba[idx + 1]
            let b = rgba[idx + 2]
            luma[i] = UInt8((77 * Int(r) + 150 * Int(g) + 29 * Int(b)) >> 8)
            hist[Int(r >> 4)] += 1
            hist[16 + Int(g >> 4)] += 1
            hist[32 + Int(b >> 4)] += 1
        }

        let invCount = 1.0 / Float(max(1, count))
        for i in 0..<48 {
            hist[i] *= invCount
        }

        return FrameThumbnailBuffer(width: targetW, height: targetH, luma: luma, colorHist: hist)
    }

    /// Normalized mean absolute pixel difference (0.0 = identical, 1.0 = completely inverted).
    public static func normalizedPixelDiff(_ a: FrameThumbnailBuffer, _ b: FrameThumbnailBuffer) -> Double {
        let count = min(a.luma.count, b.luma.count)
        guard count > 0 else { return 0 }
        var sum: Int = 0
        for i in 0..<count {
            sum += abs(Int(a.luma[i]) - Int(b.luma[i]))
        }
        return Double(sum) / (Double(count) * 255.0)
    }

    /// Combined SVFI Scene-Cut score (0.0 = identical scene, 1.0 = total hard scene cut).
    /// Blends L1 RGB histogram distance (60%) + spatial pixel SAD (40%) so fast panning doesn't falsely trigger cuts.
    public static func sceneCutScore(_ a: FrameThumbnailBuffer, _ b: FrameThumbnailBuffer) -> Double {
        let pixelDiff = normalizedPixelDiff(a, b)
        var histL1: Float = 0
        for i in 0..<48 {
            histL1 += abs(a.colorHist[i] - b.colorHist[i])
        }
        // Each of the 3 channels sums to 1.0, so max L1 across 3 channels is 6.0
        let histNorm = Double(histL1) / 6.0
        return min(1.0, histNorm * 0.65 + pixelDiff * 0.55)
    }
}
