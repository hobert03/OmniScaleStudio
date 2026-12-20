import Foundation

/// Native Apple Silicon HDR10 / HDR10+ -> Dolby Vision Profile 8.1 (BL+RPU, 100% HDR10 backwards-compatible)
/// encoder & dynamic per-scene L1 analyzer powered by FFmpeg + quietvoid/dovi_tool (MIT).
public struct DolbyVisionEncoder: Sendable {
    private let ffprobe: FFprobeService
    private let engineManager: EngineManager

    public struct SceneL1Shot: Sendable, Equatable {
        public let startFrame: Int
        public let durationFrames: Int
        public let minPQ12: Int     // 0 ... 4095 (12-bit ST.2084 PQ code)
        public let avgPQ12: Int     // 0 ... 4095
        public let maxPQ12: Int     // 0 ... 4095
    }

    public struct DynamicAnalysisResult: Sendable {
        public let totalFrames: Int
        public let shots: [SceneL1Shot]
        public let measuredMaxCLLNits: Int
        public let measuredMaxFALLNits: Int
    }

    public init(
        ffprobe: FFprobeService = FFprobeService(),
        engineManager: EngineManager = .shared
    ) {
        self.ffprobe = ffprobe
        self.engineManager = engineManager
    }

    // MARK: - SMPTE ST.2084 PQ Decode (12-bit PQ -> nits)

    public static func pq12ToNits(_ pq12: Int) -> Double {
        let m1 = 2610.0 / 16384.0
        let m2 = 2523.0 / 32.0
        let c1 = 3424.0 / 4096.0
        let c2 = 2413.0 / 128.0
        let c3 = 2392.0 / 128.0
        let code = min(1.0, max(0.0, Double(pq12) / 4095.0))
        let e = pow(code, 1.0 / m2)
        let num = max(0.0, e - c1)
        let den = c2 - c3 * e
        guard den > 1e-9 else { return 10000.0 }
        return min(10000.0, 10000.0 * pow(num / den, 1.0 / m1))
    }

    public static func nitsToPQ12(_ nits: Double) -> Int {
        let code = SDR2HDREngine.pqEncode(nits: nits)
        return min(4095, max(0, Int((code * 4095.0).rounded())))
    }

    /// Maps limited-range 10-bit PQ luma (64...940) to 12-bit Dolby Vision PQ code (0...4095).
    public static func limited10BitToPQ12(_ val10: Double) -> Int {
        let norm = min(1.0, max(0.0, (val10 - 64.0) / 876.0))
        return min(4095, max(0, Int((norm * 4095.0).rounded())))
    }

    // MARK: - Dynamic Per-Scene L1 Analysis (Fast 320x180 Proxy Scan via FFmpeg signalstats + scdet)

    public func analyzeDynamicSceneL1(
        videoURL: URL,
        settings: HDRToDolbyVisionSettings,
        fallbackFrameCount: Int,
        onLog: (@Sendable (String) -> Void)? = nil
    ) async -> DynamicAnalysisResult {
        guard let ffmpeg = ffprobe.ffmpegURL else {
            return fallbackStaticResult(frameCount: max(1, fallbackFrameCount), peakNits: settings.targetPeakNits)
        }

        let metaFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("omniscale_dv_l1_\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: metaFile) }

        let scThresh = String(format: "%.1f", settings.sceneCutThreshold * 100.0)
        let escapedMeta = metaFile.path
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: ":", with: "\\:")
            .replacingOccurrences(of: "'", with: "\\'")

        onLog?("🌈 [HDR→Dolby Vision] 正在執行高速動態逐場景 L1 亮度掃描 (320×180 10-bit PQ)...")
        let res = try? await ProcessRunner.run(
            executableURL: ffmpeg,
            arguments: [
                "-y",
                "-i", videoURL.path,
                "-an", "-sn", "-dn",
                "-vf", "scale=320:180:flags=fast_bilinear,format=yuv420p10le,scdet=t=\(scThresh),signalstats,metadata=mode=print:file='\(escapedMeta)'",
                "-f", "null", "-"
            ]
        )

        guard res?.exitCode == 0,
              let text = try? String(contentsOf: metaFile, encoding: .utf8),
              !text.isEmpty else {
            return fallbackStaticResult(frameCount: max(1, fallbackFrameCount), peakNits: settings.targetPeakNits)
        }

        return parseSignalstatsMetadata(
            text: text,
            sceneCutThresholdPct: settings.sceneCutThreshold * 100.0,
            fallbackPeakNits: settings.targetPeakNits
        )
    }

    /// Parses FFmpeg `signalstats` + `scdet` metadata text into Dolby Vision Profile 8.1 dynamic per-scene L1 shots.
    public func parseSignalstatsMetadata(
        text: String,
        sceneCutThresholdPct: Double = 14.0,
        fallbackPeakNits: Int = 1000
    ) -> DynamicAnalysisResult {
        struct FrameStat {
            var yMin: Double = 64.0
            var yAvg: Double = 220.0
            var yMax: Double = 650.0
            var scdScore: Double = 0.0
        }

        var frames: [FrameStat] = []
        var current = FrameStat()
        var hasCurrent = false

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("frame:") {
                if hasCurrent { frames.append(current) }
                current = FrameStat()
                hasCurrent = true
            } else if line.hasPrefix("lavfi.signalstats.YMIN="),
                      let v = Double(line.dropFirst("lavfi.signalstats.YMIN=".count)) {
                current.yMin = v
            } else if line.hasPrefix("lavfi.signalstats.YAVG="),
                      let v = Double(line.dropFirst("lavfi.signalstats.YAVG=".count)) {
                current.yAvg = v
            } else if line.hasPrefix("lavfi.signalstats.YMAX="),
                      let v = Double(line.dropFirst("lavfi.signalstats.YMAX=".count)) {
                current.yMax = v
            } else if line.hasPrefix("lavfi.scd.score="),
                      let v = Double(line.dropFirst("lavfi.scd.score=".count)) {
                current.scdScore = v
            }
        }
        if hasCurrent { frames.append(current) }
        guard !frames.isEmpty else {
            return fallbackStaticResult(frameCount: 1, peakNits: fallbackPeakNits)
        }

        // Partition frames into scenes on scdet cuts (min 12 frames per shot to avoid strobe flicker)
        var cutIndices: [Int] = [0]
        for i in 1..<frames.count {
            if frames[i].scdScore >= sceneCutThresholdPct && (i - (cutIndices.last ?? 0)) >= 12 {
                cutIndices.append(i)
            }
        }

        var shots: [SceneL1Shot] = []
        var maxPeakPQ = 0
        var maxAvgPQ = 0

        for sIdx in 0..<cutIndices.count {
            let start = cutIndices[sIdx]
            let end = (sIdx + 1 < cutIndices.count) ? cutIndices[sIdx + 1] : frames.count
            let slice = frames[start..<end]
            guard !slice.isEmpty else { continue }

            let minVal10 = slice.map(\.yMin).min() ?? 64.0
            let maxVal10 = slice.map(\.yMax).max() ?? 700.0
            let avgVal10 = slice.map(\.yAvg).reduce(0, +) / Double(slice.count)

            let minPQ = Self.limited10BitToPQ12(minVal10)
            let avgPQ = max(minPQ, Self.limited10BitToPQ12(avgVal10))
            let maxPQ = max(avgPQ, Self.limited10BitToPQ12(maxVal10))

            maxPeakPQ = max(maxPeakPQ, maxPQ)
            maxAvgPQ = max(maxAvgPQ, avgPQ)

            shots.append(SceneL1Shot(
                startFrame: start,
                durationFrames: end - start,
                minPQ12: minPQ,
                avgPQ12: avgPQ,
                maxPQ12: maxPQ
            ))
        }

        let cllNits = max(100, min(4000, Int(Self.pq12ToNits(maxPeakPQ).rounded())))
        let fallNits = max(50, min(cllNits, Int(Self.pq12ToNits(maxAvgPQ).rounded())))
        return DynamicAnalysisResult(
            totalFrames: frames.count,
            shots: shots,
            measuredMaxCLLNits: cllNits,
            measuredMaxFALLNits: fallNits
        )
    }

    private func fallbackStaticResult(frameCount: Int, peakNits: Int) -> DynamicAnalysisResult {
        let maxPQ = Self.nitsToPQ12(Double(peakNits))
        let avgPQ = Self.nitsToPQ12(min(Double(peakNits) * 0.25, 220.0))
        return DynamicAnalysisResult(
            totalFrames: max(1, frameCount),
            shots: [SceneL1Shot(startFrame: 0, durationFrames: max(1, frameCount), minPQ12: 0, avgPQ12: avgPQ, maxPQ12: maxPQ)],
            measuredMaxCLLNits: peakNits,
            measuredMaxFALLNits: min(peakNits, 250)
        )
    }

    /// Computes standard Dolby Vision Profile 8.1 level (Table 4 of Dolby Vision ISO BMFF spec).
    public static func computeDolbyVisionLevel(width: Int, height: Int, fps: Double) -> Int {
        let pixels = max(1, width * height)
        let rate = Double(pixels) * max(1.0, fps)
        if pixels <= 1280 * 720 && fps <= 24.5 { return 1 }
        if pixels <= 1280 * 720 && fps <= 30.5 { return 2 }
        if pixels <= 1920 * 1080 && fps <= 30.5 { return 3 }
        if pixels <= 1920 * 1080 && fps <= 60.5 { return 4 }
        if pixels <= 3840 * 2160 && fps <= 24.5 { return 6 }
        if pixels <= 3840 * 2160 && fps <= 30.5 { return 6 }
        if pixels <= 3840 * 2160 && fps <= 48.5 { return 7 }
        if pixels <= 3840 * 2160 && fps <= 60.5 { return 9 }
        return rate > 3840.0 * 2160.0 * 60.5 ? 10 : 9
    }

    /// Streaming, OOM-safe ISO/IEC 14496-15 Dolby Vision Profile 8.1 `dvcC` box injector.
    /// Reads ONLY the `moov` atom into RAM (constant ~4 MB streaming copy for `mdat`, safe on 50 GB+ 4K movies on 8 GB Macs!),
    /// handles 64-bit `largesize` boxes (`size == 1`) + both `stco` (32-bit) and `co64` (64-bit) chunk offsets,
    /// and injects the exact 32-byte `dvcC` box inside `moov/trak/mdia/minf/stbl/stsd/(dvh1|hvc1|hev1)`.
    @discardableResult
    public static func injectMP4DolbyVisionBox(
        mp4URL: URL,
        width: Int,
        height: Int,
        fps: Double,
        upgradeTagToDVH1: Bool
    ) throws -> Bool {
        let fh = try FileHandle(forReadingFrom: mp4URL)
        defer { try? fh.close() }
        let fileSize = try fh.seekToEnd()
        guard fileSize >= 64 else { return false }

        func readBE32(_ buf: Data, at off: Int) -> UInt32 {
            var v: UInt32 = 0
            _ = withUnsafeMutableBytes(of: &v) { dst in
                buf.copyBytes(to: dst, from: off..<(off + 4))
            }
            return UInt32(bigEndian: v)
        }
        func readBE64(_ buf: Data, at off: Int) -> UInt64 {
            var v: UInt64 = 0
            _ = withUnsafeMutableBytes(of: &v) { dst in
                buf.copyBytes(to: dst, from: off..<(off + 8))
            }
            return UInt64(bigEndian: v)
        }

        // 1. Scan ONLY top-level box headers via seek (supports >4 GB 64-bit largesize boxes!)
        var topPos: UInt64 = 0
        var moovOffset: UInt64? = nil
        var moovSize: UInt64 = 0
        while topPos + 8 <= fileSize {
            try fh.seek(toOffset: topPos)
            guard let hdr = try fh.read(upToCount: 16), hdr.count >= 8 else { break }
            let rawSz = UInt64(readBE32(hdr, at: 0))
            let typeStr = String(decoding: hdr[4..<8], as: UTF8.self)
            let boxSz: UInt64
            if rawSz == 0 {
                boxSz = fileSize - topPos
            } else if rawSz == 1 {
                guard hdr.count >= 16 else { break }
                boxSz = readBE64(hdr, at: 8)
            } else {
                boxSz = rawSz
            }
            guard boxSz >= 8, topPos + boxSz <= fileSize else { break }
            if typeStr == "moov" {
                moovOffset = topPos
                moovSize = boxSz
                break
            }
            topPos += boxSz
        }

        guard let moovOff = moovOffset, moovSize >= 32, moovSize <= 512 * 1024 * 1024 else {
            return false
        }

        // 2. Load ONLY `moov` into memory (typically 0.5–10 MB even for a 50 GB movie)
        try fh.seek(toOffset: moovOff)
        guard var moovData = try fh.read(upToCount: Int(moovSize)), moovData.count == Int(moovSize) else {
            return false
        }

        func writeBE32(_ val: UInt32, into buf: inout Data, at off: Int) {
            var be = val.bigEndian
            withUnsafeBytes(of: &be) { src in buf.replaceSubrange(off..<(off + 4), with: src) }
        }
        func writeBE64(_ val: UInt64, into buf: inout Data, at off: Int) {
            var be = val.bigEndian
            withUnsafeBytes(of: &be) { src in buf.replaceSubrange(off..<(off + 8), with: src) }
        }
        func childBoxes(in buf: Data, start: Int, end: Int) -> [(pos: Int, size: Int, type: String)] {
            var out: [(Int, Int, String)] = []
            var pos = start
            while pos + 8 <= end {
                let rawSz = Int(readBE32(buf, at: pos))
                let sz = (rawSz == 0) ? (end - pos) : rawSz
                if sz < 8 || pos + sz > end { break }
                let typ = String(decoding: buf[(pos + 4)..<(pos + 8)], as: UTF8.self)
                out.append((pos, sz, typ))
                pos += sz
            }
            return out
        }

        var ancestorPositions: [Int] = []
        var sampleEntryPos: Int? = nil
        var sampleEntryEnd: Int? = nil
        var alreadyHasDVBox = false

        func locateHEVCEntry(start: Int, end: Int, path: [Int]) {
            for b in childBoxes(in: moovData, start: start, end: end) {
                if ["moov", "trak", "mdia", "minf", "stbl"].contains(b.type) {
                    locateHEVCEntry(start: b.pos + 8, end: b.pos + b.size, path: path + [b.pos])
                } else if b.type == "stsd" {
                    locateHEVCEntry(start: b.pos + 16, end: b.pos + b.size, path: path + [b.pos])
                } else if ["dvh1", "hvc1", "hev1"].contains(b.type) {
                    let subStart = b.pos + 86
                    if subStart < b.pos + b.size {
                        for sub in childBoxes(in: moovData, start: subStart, end: b.pos + b.size) {
                            if sub.type == "dvcC" || sub.type == "dvvC" {
                                alreadyHasDVBox = true
                            }
                        }
                    }
                    sampleEntryPos = b.pos
                    sampleEntryEnd = b.pos + b.size
                    ancestorPositions = path + [b.pos]
                    return
                }
                if sampleEntryPos != nil { return }
            }
        }

        locateHEVCEntry(start: 0, end: moovData.count, path: [])
        guard let entryPos = sampleEntryPos, let insertPos = sampleEntryEnd else {
            return false
        }
        if upgradeTagToDVH1 {
            moovData.replaceSubrange((entryPos + 4)..<(entryPos + 8), with: Data("dvh1".utf8))
        }

        let delta: UInt64
        if !alreadyHasDVBox {
            // 32-byte ISO BMFF Dolby Vision Profile 8.1 `dvcC` box
            let dvLevel = computeDolbyVisionLevel(width: width, height: height, fps: fps)
            let dvBits: UInt16 = ((8 & 0x7F) << 9) | ((UInt16(dvLevel) & 0x3F) << 3) | (1 << 2) | (0 << 1) | 1
            var dvcc = Data(capacity: 32)
            var szBE = UInt32(32).bigEndian
            dvcc.append(Data(bytes: &szBE, count: 4))
            dvcc.append(Data("dvcC".utf8))
            dvcc.append(1) // dv_version_major
            dvcc.append(0) // dv_version_minor
            var bitsBE = dvBits.bigEndian
            dvcc.append(Data(bytes: &bitsBE, count: 2))
            dvcc.append(0x10) // dv_bl_signal_compatibility_id = 1 (HDR10 backwards compatible)
            dvcc.append(Data(repeating: 0, count: 19))

            delta = UInt64(dvcc.count)
            let moovEndOffset = moovOff + moovSize

            // Shift all stco (32-bit) and co64 (64-bit) chunk offsets pointing after moov
            func patchChunkOffsets(start: Int, end: Int) {
                for b in childBoxes(in: moovData, start: start, end: end) {
                    if ["moov", "trak", "mdia", "minf", "stbl"].contains(b.type) {
                        patchChunkOffsets(start: b.pos + 8, end: b.pos + b.size)
                    } else if b.type == "stco", b.pos + 16 <= b.pos + b.size {
                        let count = Int(readBE32(moovData, at: b.pos + 12))
                        for i in 0..<count {
                            let off = b.pos + 16 + i * 4
                            guard off + 4 <= b.pos + b.size else { break }
                            let val = UInt64(readBE32(moovData, at: off))
                            if val >= moovEndOffset && val + delta <= UInt64(UInt32.max) {
                                writeBE32(UInt32(val + delta), into: &moovData, at: off)
                            }
                        }
                    } else if b.type == "co64", b.pos + 16 <= b.pos + b.size {
                        let count = Int(readBE32(moovData, at: b.pos + 12))
                        for i in 0..<count {
                            let off = b.pos + 16 + i * 8
                            guard off + 8 <= b.pos + b.size else { break }
                            let val = readBE64(moovData, at: off)
                            if val >= moovEndOffset {
                                writeBE64(val + delta, into: &moovData, at: off)
                            }
                        }
                    }
                }
            }

            patchChunkOffsets(start: 0, end: moovData.count)
            for p in ancestorPositions {
                writeBE32(readBE32(moovData, at: p) + UInt32(delta), into: &moovData, at: p)
            }
            moovData.insert(contentsOf: dvcc, at: insertPos)
        } else if !upgradeTagToDVH1 {
            return true
        } else {
            delta = 0
        }

        // 3. Stream-write patched MP4 in 4 MB chunks (constant RAM regardless of video file size!)
        let tmpOut = mp4URL.deletingLastPathComponent().appendingPathComponent(".\(mp4URL.lastPathComponent).dvtmp")
        try? FileManager.default.removeItem(at: tmpOut)
        FileManager.default.createFile(atPath: tmpOut.path, contents: nil)
        let outFH = try FileHandle(forWritingTo: tmpOut)
        defer {
            try? outFH.close()
            try? FileManager.default.removeItem(at: tmpOut)
        }

        func streamCopy(from startOffset: UInt64, byteCount: UInt64) throws {
            let chunkSize = 4 * 1024 * 1024
            try fh.seek(toOffset: startOffset)
            var remaining = byteCount
            while remaining > 0 {
                let toRead = Int(min(UInt64(chunkSize), remaining))
                guard let chunk = try fh.read(upToCount: toRead), !chunk.isEmpty else { break }
                try outFH.write(contentsOf: chunk)
                remaining -= UInt64(chunk.count)
            }
        }

        if moovOff > 0 {
            try streamCopy(from: 0, byteCount: moovOff)
        }
        try outFH.write(contentsOf: moovData)
        let afterMoov = moovOff + moovSize
        if afterMoov < fileSize {
            try streamCopy(from: afterMoov, byteCount: fileSize - afterMoov)
        }
        try outFH.close()
        try fh.close()

        _ = delta
        _ = try FileManager.default.replaceItemAt(mp4URL, withItemAt: tmpOut)
        return true
    }

    // MARK: - dovi_tool Generate JSON Builder (Profile 8.1 · CMv2.9 / CMv4.0)

    public func buildDoviGenerateJSON(
        settings: HDRToDolbyVisionSettings,
        analysis: DynamicAnalysisResult,
        useDynamicShots: Bool
    ) throws -> Data {
        let masterPeak = max(settings.targetPeakNits, analysis.measuredMaxCLLNits)
        let maxCLL = max(100, analysis.measuredMaxCLLNits)
        let maxFALL = max(50, min(maxCLL, analysis.measuredMaxFALLNits))

        // Spec-compliant `dovi_tool generate` Level2 metadata blocks use `target_max_pq` (12-bit ST.2084 PQ code)
        let neutralTrim: (Int) -> [String: Any] = { nits in
            [
                "Level2": [
                    "target_max_pq": Self.nitsToPQ12(Double(nits)),
                    "trim_slope": 2048,
                    "trim_offset": 2048,
                    "trim_power": 2048,
                    "trim_chroma_weight": 2048,
                    "trim_saturation_gain": 2048,
                    "ms_weight": 2048
                ]
            ]
        }
        var defaultBlocks: [[String: Any]] = [
            neutralTrim(100),
            neutralTrim(600),
            neutralTrim(max(1000, settings.targetPeakNits))
        ]

        var root: [String: Any] = [
            "cm_version": settings.cmVersion.rawValue,
            "length": analysis.totalFrames,
            "level5": [
                "active_area_left_offset": 0,
                "active_area_right_offset": 0,
                "active_area_top_offset": settings.cropTopBottomPx,
                "active_area_bottom_offset": settings.cropTopBottomPx
            ],
            "level6": [
                "max_display_mastering_luminance": masterPeak,
                "min_display_mastering_luminance": 1,
                "max_content_light_level": maxCLL,
                "max_frame_average_light_level": maxFALL
            ]
        ]

        if useDynamicShots && !analysis.shots.isEmpty {
            root["default_metadata_blocks"] = defaultBlocks
            let shotEntries: [[String: Any]] = analysis.shots.map { shot in
                [
                    "start": shot.startFrame,
                    "duration": shot.durationFrames,
                    "metadata_blocks": [
                        [
                            "Level1": [
                                "min_pq": shot.minPQ12,
                                "max_pq": shot.maxPQ12,
                                "avg_pq": shot.avgPQ12
                            ]
                        ]
                    ]
                ]
            }
            root["shots"] = shotEntries
        } else {
            let first = analysis.shots.first
            defaultBlocks.insert([
                "Level1": [
                    "min_pq": first?.minPQ12 ?? 0,
                    "max_pq": first?.maxPQ12 ?? Self.nitsToPQ12(Double(settings.targetPeakNits)),
                    "avg_pq": first?.avgPQ12 ?? Self.nitsToPQ12(200.0)
                ]
            ], at: 0)
            root["default_metadata_blocks"] = defaultBlocks
        }

        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    }

    // MARK: - Full HDR10 / HDR10+ -> Dolby Vision Profile 8.1 Conversion (Lossless RPU Injection)

    public func convertHDR10ToDolbyVision81(
        inputHDR10URL: URL,
        outputURL: URL,
        originalMetadataSource: URL,
        metadata: MediaMetadata,
        settings: HDRToDolbyVisionSettings,
        preserveAudioAndSubtitles: Bool,
        surroundAudioTrack: URL? = nil,
        keepOriginalAudioWithSurround: Bool = true,
        surroundLabel: String = "5.1",
        onProgress: (@Sendable (Double, String) -> Void)? = nil,
        onLog: @escaping @Sendable (String) -> Void
    ) async throws -> URL {
        guard let ffmpeg = ffprobe.ffmpegURL else { throw PipelineError.ffmpegMissing }
        let doviStatus = engineManager.status(for: .doviTool)
        guard doviStatus.isInstalled, let doviExec = doviStatus.executableURL else {
            throw EngineManagerError.downloadFailed(
                "HDR → Dolby Vision Profile 8.1 需要 dovi_tool。請到「引擎與模型庫」一鍵安裝「Dolby Vision 8.1 RPU 引擎 (dovi_tool)」，或在終端機執行：brew install dovi_tool"
            )
        }

        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("omniscale_dv81_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }

        let rawHEVC = workDir.appendingPathComponent("bl_hdr10.hevc")
        let rpuConfigJSON = workDir.appendingPathComponent("rpu_config.json")
        let rpuBin = workDir.appendingPathComponent("RPU.bin")
        let dvHEVC = workDir.appendingPathComponent("dv_profile81.hevc")

        // Step 1: Extract raw Annex-B 10-bit HEVC base layer (lossless copy when already HEVC!)
        onProgress?(0.12, "🌈 [Dolby Vision 8.1] 正在無損擷取 HDR10 HEVC 基礎層...")
        let probed = (try? await ffprobe.probeMetadata(for: inputHDR10URL)) ?? metadata
        let isHEVC = probed.codecName.lowercased().contains("hevc") || probed.codecName.lowercased().contains("h265")

        if isHEVC {
            onLog("🌈 [HDR→Dolby Vision 8.1] 來源已為 HEVC HDR10，執行無損位元流擷取並補齊 BT.2020/PQ VUI 旗標（零視訊重編碼）...")
            let demuxRes = try await ProcessRunner.run(
                executableURL: ffmpeg,
                arguments: [
                    "-y", "-i", inputHDR10URL.path,
                    "-map", "0:v:0",
                    "-c:v", "copy",
                    "-bsf:v", "hevc_mp4toannexb,hevc_metadata=colour_primaries=9:transfer_characteristics=16:matrix_coefficients=9:video_full_range_flag=0",
                    "-f", "hevc",
                    rawHEVC.path
                ]
            )
            guard demuxRes.exitCode == 0 else {
                throw ProcessRunnerError.nonZeroExit(command: "ffmpeg-hevc-demux", code: demuxRes.exitCode, stderr: demuxRes.stderr)
            }
        } else {
            onLog("🌈 [HDR→Dolby Vision 8.1] 來源編碼為 \(probed.codecName)，自動轉為 10-bit HEVC Main10 BT.2020 PQ 基礎層...")
            let encRes = try await ProcessRunner.run(
                executableURL: ffmpeg,
                arguments: [
                    "-y", "-i", inputHDR10URL.path,
                    "-map", "0:v:0", "-an", "-sn",
                    "-c:v", "hevc_videotoolbox", "-allow_sw", "1",
                    "-pix_fmt", "p010le", "-profile:v", "main10",
                    "-b:v", "22000k", "-maxrate", "38000k", "-bufsize", "76000k",
                    "-color_primaries", "bt2020", "-color_trc", "smpte2084", "-colorspace", "bt2020nc", "-color_range", "tv",
                    "-bsf:v", "hevc_metadata=colour_primaries=9:transfer_characteristics=16:matrix_coefficients=9:video_full_range_flag=0",
                    "-f", "hevc",
                    rawHEVC.path
                ]
            )
            guard encRes.exitCode == 0 else {
                throw ProcessRunnerError.nonZeroExit(command: "ffmpeg-hevc-bl", code: encRes.exitCode, stderr: encRes.stderr)
            }
        }

        // Step 2: Generate Dolby Vision Profile 8.1 RPU (HDR10+ direct / Dynamic Scene L1 / Static Fast)
        var hdr10PlusJSON: URL? = nil
        if settings.mode == .hdr10PlusDirect, let h10pTool = FFprobeService.locateBinary("hdr10plus_tool") {
            let extracted = workDir.appendingPathComponent("hdr10plus.json")
            let hRes = try? await ProcessRunner.run(
                executableURL: h10pTool,
                arguments: ["extract", rawHEVC.path, "-o", extracted.path]
            )
            if hRes?.exitCode == 0, FileManager.default.fileExists(atPath: extracted.path),
               let attrs = try? FileManager.default.attributesOfItem(atPath: extracted.path),
               (attrs[.size] as? Int ?? 0) > 128 {
                hdr10PlusJSON = extracted
                onLog("✨ 偵測到 HDR10+ 動態元資料，將 1:1 轉換為 Dolby Vision Profile 8.1 逐幀 RPU！")
            } else {
                onLog("ℹ️ 未偵測到 HDR10+ 元資料，自動改用動態逐場景 L1 亮度分析生成 Dolby Vision 8.1 RPU。")
            }
        }

        let analysis: DynamicAnalysisResult
        let useDynamicShots: Bool
        if hdr10PlusJSON != nil || settings.mode == .staticFast {
            analysis = fallbackStaticResult(frameCount: max(1, probed.frameCount), peakNits: settings.targetPeakNits)
            useDynamicShots = false
        } else {
            onProgress?(0.38, "🌈 [Dolby Vision 8.1] 動態分析每場景 10-bit PQ L1 亮度與 MaxCLL/MaxFALL...")
            analysis = await analyzeDynamicSceneL1(
                videoURL: inputHDR10URL,
                settings: settings,
                fallbackFrameCount: max(1, probed.frameCount),
                onLog: onLog
            )
            useDynamicShots = true
            onLog("🌈 [Dolby Vision 8.1] 動態掃描完成：共 \(analysis.totalFrames) 幀、\(analysis.shots.count) 個場景 · 實測 MaxCLL=\(analysis.measuredMaxCLLNits) nit · MaxFALL=\(analysis.measuredMaxFALLNits) nit")
        }

        let configData = try buildDoviGenerateJSON(settings: settings, analysis: analysis, useDynamicShots: useDynamicShots)
        try configData.write(to: rpuConfigJSON, options: .atomic)

        onProgress?(0.62, "🌈 [Dolby Vision 8.1] 正在生成 \(settings.cmVersion.rawValue) Profile 8.1 RPU...")
        var genArgs = ["generate", "-j", rpuConfigJSON.path, "-o", rpuBin.path]
        if let h10p = hdr10PlusJSON {
            genArgs += ["--hdr10plus-json", h10p.path]
        }
        let genRes = try await ProcessRunner.run(executableURL: doviExec, arguments: genArgs)
        guard genRes.exitCode == 0, FileManager.default.fileExists(atPath: rpuBin.path) else {
            throw ProcessRunnerError.nonZeroExit(command: "dovi_tool-generate", code: genRes.exitCode, stderr: genRes.stderr)
        }

        // Step 3: Inject RPU into raw HEVC stream (100% lossless BL+RPU!)
        onProgress?(0.78, "🌈 [Dolby Vision 8.1] 正在無損注入 RPU 至 HEVC 視訊軌...")
        let injectRes = try await ProcessRunner.run(
            executableURL: doviExec,
            arguments: ["inject-rpu", "-i", rawHEVC.path, "--rpu-in", rpuBin.path, "-o", dvHEVC.path]
        )
        guard injectRes.exitCode == 0, FileManager.default.fileExists(atPath: dvHEVC.path) else {
            throw ProcessRunnerError.nonZeroExit(command: "dovi_tool-inject-rpu", code: injectRes.exitCode, stderr: injectRes.stderr)
        }

        // Step 4: Remux Profile 8.1 BL+RPU HEVC with Spec-Compliant `dvcC` / Matroska `BlockAdditionMapping` DOVI Header!
        // Raw FFmpeg `-i dv.hevc` does NOT write `dvcC` / Matroska `DOVI configuration record` on its own, causing
        // Apple TV / Infuse / QuickTime / OLED TVs to fall back to plain HDR10.
        // Fix:
        // - For MP4/MOV: mux with `dvh1` + `+faststart+write_colr`, then inject the exact 32-byte `dvcC` Profile 8.1 atom.
        // - For MKV: wrap `dvHEVC` into a 0-reencode video-only temp MP4 (`hvc1`), inject `dvcC`, then remux into MKV
        //   with `-strict unofficial -cues_to_front 1` so FFmpeg writes a genuine Matroska `BlockAdditionMapping` (`dv_profile=8`)!
        onProgress?(0.90, "🌈 [Dolby Vision 8.1] 正在寫入杜比視界 dvcC / BlockAdditionMapping 封裝標頭...")
        let isMKV = outputURL.pathExtension.lowercased() == "mkv"
        let fpsVal = probed.fps > 0 ? probed.fps : 24.0
        let fpsStr = String(format: "%.6f", fpsVal)
        let vidW = probed.width > 0 ? probed.width : max(1920, metadata.width)
        let vidH = probed.height > 0 ? probed.height : max(1080, metadata.height)

        var videoInputPathForFinalMux = dvHEVC.path
        var videoInputPrefixArgs = ["-fflags", "+genpts", "-r", fpsStr]

        if isMKV {
            // Fast 0-reencode intermediate MP4 carrying `hvc1` + `dvcC` so FFmpeg's Matroska muxer writes `DOVI configuration record`!
            let dvCarrierMP4 = workDir.appendingPathComponent("dv_carrier.mp4")
            let carrierRes = try await ProcessRunner.run(
                executableURL: ffmpeg,
                arguments: [
                    "-y", "-fflags", "+genpts", "-r", fpsStr, "-i", dvHEVC.path,
                    "-map", "0:v:0", "-c:v", "copy",
                    "-color_primaries", "bt2020", "-color_trc", "smpte2084", "-colorspace", "bt2020nc", "-color_range", "tv",
                    "-strict", "unofficial", "-tag:v", "hvc1", "-movflags", "+faststart+write_colr",
                    dvCarrierMP4.path
                ]
            )
            if carrierRes.exitCode == 0,
               (try? Self.injectMP4DolbyVisionBox(mp4URL: dvCarrierMP4, width: vidW, height: vidH, fps: fpsVal, upgradeTagToDVH1: false)) == true {
                videoInputPathForFinalMux = dvCarrierMP4.path
                videoInputPrefixArgs = ["-fflags", "+genpts"]
                onLog("🌈 [Dolby Vision 8.1] 已生成標準 dvcC 杜比視界結構，即將寫入 Matroska BlockAdditionMapping (Profile 8.1)...")
            }
        }

        var muxArgs = ["-y"] + videoInputPrefixArgs + ["-i", videoInputPathForFinalMux]

        // Avoid copying raw FLAC into MP4/MOV (causes `codec frame size is not set` & mid-playback silence on 7.1/5.1!)
        let isSurroundFLACInMP4 = !isMKV && (surroundAudioTrack?.pathExtension.lowercased() == "flac")
        let is71Surround = surroundLabel.contains("7.1")

        if let surr = surroundAudioTrack {
            muxArgs += ["-i", surr.path, "-i", originalMetadataSource.path, "-map", "0:v:0", "-map", "1:a:0"]
            if keepOriginalAudioWithSurround && preserveAudioAndSubtitles {
                muxArgs += ["-map", "2:a?"]
            }
            if preserveAudioAndSubtitles {
                muxArgs += ["-map", "2:s?", "-map", "2:t?", "-map_metadata", "2", "-map_chapters", "2"]
            }
            muxArgs += ["-c:v", "copy", "-c:a", "copy"]
            if isSurroundFLACInMP4 {
                muxArgs += ["-c:a:0", "aac", "-b:a:0", is71Surround ? "640k" : "512k", "-ar:a:0", "48000"]
            }
            muxArgs += ["-metadata:s:a:0", "title=OmniScale AI \(surroundLabel) Surround", "-disposition:a:0", "default"]
            if keepOriginalAudioWithSurround && preserveAudioAndSubtitles {
                muxArgs += ["-disposition:a:1", "0"]
            }
            if preserveAudioAndSubtitles {
                muxArgs += (!isMKV && metadata.subtitleStreamCount > 0) ? ["-c:s", "mov_text"] : ["-c:s", "copy"]
            }
        } else if preserveAudioAndSubtitles {
            muxArgs += [
                "-i", originalMetadataSource.path,
                "-map", "0:v:0", "-map", "1:a?", "-map", "1:s?", "-map", "1:t?",
                "-map_metadata", "1", "-map_chapters", "1",
                "-c:v", "copy", "-c:a", "copy"
            ]
            // Guard: when outputting MP4/MOV from a source that has FLAC audio (e.g. MKV 7.1 FLAC), transcode FLAC tracks to 48kHz AAC so players never drop audio midway!
            if !isMKV {
                for tr in probed.audioTracks where tr.codecName.lowercased() == "flac" {
                    let br = tr.channels >= 8 ? "640k" : (tr.channels >= 6 ? "512k" : "256k")
                    muxArgs += ["-c:a:\(tr.audioIndex)", "aac", "-b:a:\(tr.audioIndex)", br, "-ar:a:\(tr.audioIndex)", "48000"]
                }
            }
            muxArgs += (!isMKV && metadata.subtitleStreamCount > 0) ? ["-c:s", "mov_text"] : ["-c:s", "copy"]
        } else {
            muxArgs += ["-map", "0:v:0", "-c:v", "copy"]
        }

        muxArgs += [
            "-color_primaries", "bt2020",
            "-color_trc", "smpte2084",
            "-colorspace", "bt2020nc",
            "-color_range", "tv",
            "-strict", "unofficial",
            "-max_interleave_delta", "0"
        ]
        if isMKV {
            muxArgs += ["-cues_to_front", "1"]
        } else {
            // Standard Apple/MP4 Dolby Vision Profile 8.1 (`dvh1`) + `colr` box
            muxArgs += ["-tag:v", "dvh1", "-movflags", "+faststart+write_colr"]
        }
        muxArgs.append(outputURL.path)

        let muxRes = try await ProcessRunner.run(executableURL: ffmpeg, arguments: muxArgs)
        guard muxRes.exitCode == 0 else {
            throw ProcessRunnerError.nonZeroExit(command: "ffmpeg-dv81-mux", code: muxRes.exitCode, stderr: muxRes.stderr)
        }

        if !isMKV {
            let injected = (try? Self.injectMP4DolbyVisionBox(
                mp4URL: outputURL,
                width: vidW,
                height: vidH,
                fps: fpsVal,
                upgradeTagToDVH1: true
            )) ?? false
            if injected {
                onLog("🌈 [Dolby Vision 8.1] 已成功寫入 MP4 標準 `dvh1` + `dvcC` (Profile 8.1 · HDR10 相容) 原子標頭！")
            }
        }

        if let ffprobeURL = ffprobe.ffprobeURL {
            if let verifiedProfile = await SDR2HDREngine().detectDolbyVisionProfile(for: outputURL, ffprobeURL: ffprobeURL) {
                onLog("✅ 已由 FFprobe 實測驗證容器標頭：Dolby Vision Profile \(verifiedProfile).1 (`DOVI configuration record` 就緒，可正常觸發播放器杜比視界點燈！)")
            } else {
                onLog("⚠️ 警告：容器未能驗證 DOVI configuration record，建議改選 MP4 或安裝 mkvtoolnix。")
            }
        }

        onLog("✅ Dolby Vision Profile 8.1 (\(settings.cmVersion.rawValue)) 封裝完成：\(outputURL.lastPathComponent)")
        onProgress?(1.0, "Dolby Vision 8.1 完成")
        return outputURL
    }
}
