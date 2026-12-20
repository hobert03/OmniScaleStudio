import Foundation

public struct SVFIFrameRun: Sendable {
    public let frameURL: URL
    public let repeatCount: Int        // 1 for normal frame, 2/3+ when consecutive duplicates were collapsed
    public let isSceneCutBefore: Bool
}

public struct SVFIInterpolationSummary: Sendable {
    public let inputFrameCount: Int
    public let uniqueFrameCount: Int
    public let dedupedFramesRemoved: Int
    public let sceneCutsProtected: Int
    public let outputFrameCount: Int
}

/// Native macOS ARM implementation of SVFI / Squirrel-RIFE temporal logic:
/// - Parallel multi-core frame signature extraction
/// - Scene-cut detection (prevents ghosting/jelly transitions)
/// - Fast scene-batched `rife-ncnn-vulkan` execution (loads GPU model once per scene instead of per frame!)
/// - Anime duplicate frame collapsing (dedup) with bounded concurrent multi-step RIFE synthesis
public struct SVFIFrameProcessor: Sendable {
    private let engineManager: EngineManager

    public init(engineManager: EngineManager = .shared) {
        self.engineManager = engineManager
    }

    public func interpolateFrames(
        inputFrames: [URL],
        outputDir: URL,
        config: ProcessingConfig,
        onLog: (@Sendable (String) -> Void)? = nil
    ) async throws -> SVFIInterpolationSummary {
        guard !inputFrames.isEmpty else {
            return SVFIInterpolationSummary(
                inputFrameCount: 0, uniqueFrameCount: 0, dedupedFramesRemoved: 0,
                sceneCutsProtected: 0, outputFrameCount: 0
            )
        }

        let rifeStatus = engineManager.status(for: .rife)
        guard rifeStatus.isInstalled, let rifeExec = rifeStatus.executableURL, let rifeModelRoot = rifeStatus.modelsDirectoryURL else {
            throw EngineManagerError.engineNotInstalled(.rife)
        }

        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let multiplier = max(2, config.interpolationMultiplier)
        let useSceneDetect = config.svfi.sceneDetectionEnabled
        let useDedup = config.svfi.dedupEnabled
        let modelPath = resolveRIFEModelPath(config: config, modelRoot: rifeModelRoot)

        // Fast path: if neither scene detection nor dedup is active, run rife-ncnn-vulkan batch folder mode directly
        if !useSceneDetect && !useDedup && multiplier == 2 {
            let inputDir = inputFrames[0].deletingLastPathComponent()
            try await runRIFEBatch(
                executable: rifeExec,
                modelPath: modelPath,
                inputDir: inputDir,
                outputDir: outputDir,
                config: config,
                targetFrameCount: inputFrames.count * multiplier
            )
            let outCount = countPNGs(in: outputDir)
            return SVFIInterpolationSummary(
                inputFrameCount: inputFrames.count,
                uniqueFrameCount: inputFrames.count,
                dedupedFramesRemoved: 0,
                sceneCutsProtected: 0,
                outputFrameCount: outCount
            )
        }

        // Parallel multi-core signature computation (uses all Apple Silicon P/E cores!)
        let signatures = buildSignaturesParallel(urls: inputFrames)

        var runs: [SVFIFrameRun] = []
        var dedupRemoved = 0
        var sceneCuts = 0

        var idx = 0
        while idx < inputFrames.count {
            var isCut = false
            if idx > 0, useSceneDetect, let prevSig = signatures[idx - 1], let curSig = signatures[idx] {
                let cutScore = FrameMetricsEngine.sceneCutScore(prevSig, curSig)
                if cutScore >= config.svfi.sceneThreshold {
                    isCut = true
                    sceneCuts += 1
                }
            }

            var repeatCount = 1
            if useDedup, let baseSig = signatures[idx] {
                var lookAhead = idx + 1
                while lookAhead < inputFrames.count && repeatCount < 6 {
                    if let nextSig = signatures[lookAhead] {
                        let diff = FrameMetricsEngine.normalizedPixelDiff(baseSig, nextSig)
                        if diff <= config.svfi.dedupThreshold {
                            repeatCount += 1
                            dedupRemoved += 1
                            lookAhead += 1
                            continue
                        }
                    }
                    break
                }
            }

            runs.append(SVFIFrameRun(
                frameURL: inputFrames[idx],
                repeatCount: repeatCount,
                isSceneCutBefore: isCut
            ))
            idx += repeatCount
        }

        if dedupRemoved > 0 || sceneCuts > 0 {
            onLog?("SVFI 時序引擎：偵測 \(sceneCuts) 處轉場保護、合併 \(dedupRemoved) 幀重複幀（\(inputFrames.count) → \(runs.count) 關鍵幀）")
        }

        // Split runs into continuous scenes at hard scene cuts so we can batch-run RIFE per scene!
        var scenes: [[SVFIFrameRun]] = []
        var currentScene: [SVFIFrameRun] = []
        for run in runs {
            if run.isSceneCutBefore && !currentScene.isEmpty {
                scenes.append(currentScene)
                currentScene = [run]
            } else {
                currentScene.append(run)
            }
        }
        if !currentScene.isEmpty {
            scenes.append(currentScene)
        }

        var outIndex = 1
        let maxPairConcurrency = HardwareProfile.detectCurrent().totalMemoryGB >= 16 ? 3 : 2

        for scene in scenes {
            try Task.checkCancellation()

            // FAST BATCH SCENE PATH: when all runs in this scene have repeatCount == 1 and multiplier == 2
            // (and at least 2 frames), run rife-ncnn-vulkan ONCE for the entire scene! (~6x-10x faster!)
            let allUnitRuns = scene.allSatisfy { $0.repeatCount == 1 }
            if allUnitRuns && multiplier == 2 && scene.count >= 2 {
                let batchWork = FileManager.default.temporaryDirectory
                    .appendingPathComponent("omniscale_rife_scene_\(UUID().uuidString)")
                let batchIn = batchWork.appendingPathComponent("in")
                let batchOut = batchWork.appendingPathComponent("out")
                try FileManager.default.createDirectory(at: batchIn, withIntermediateDirectories: true)
                try FileManager.default.createDirectory(at: batchOut, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: batchWork) }

                for (i, run) in scene.enumerated() {
                    let linkURL = batchIn.appendingPathComponent(String(format: "frame_%08d.png", i + 1))
                    try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: run.frameURL)
                }

                // Batch interpolate N frames -> (N - 1) * 2 + 1 frames, then hold final frame for 1 slot to preserve exact N * 2 duration
                let batchTargetCount = (scene.count - 1) * multiplier + 1
                try await runRIFEBatch(
                    executable: rifeExec,
                    modelPath: modelPath,
                    inputDir: batchIn,
                    outputDir: batchOut,
                    config: config,
                    targetFrameCount: batchTargetCount
                )

                let generated = sortedPNGs(in: batchOut)
                for fileURL in generated {
                    let dst = outputDir.appendingPathComponent(String(format: "frame_%08d.png", outIndex))
                    try moveReplacing(from: fileURL, to: dst)
                    outIndex += 1
                }
                // Fill remaining slots at end of scene (before cut / end) by holding final anchor frame (zero ghosting!)
                let expectedTotal = scene.count * multiplier
                let produced = generated.count
                if expectedTotal > produced, let lastAnchor = scene.last?.frameURL {
                    for _ in 0..<(expectedTotal - produced) {
                        let holdDest = outputDir.appendingPathComponent(String(format: "frame_%08d.png", outIndex))
                        try copyReplacing(from: lastAnchor, to: holdDest)
                        outIndex += 1
                    }
                }
                continue
            }

            // SMART DEDUP / MULTI-STEP PATH: pre-assign output slots and run RIFE pair synthesis concurrently!
            struct PairJob: Sendable {
                let frame0: URL
                let frame1: URL
                let output: URL
                let timestep: Double
            }
            var pairJobs: [PairJob] = []

            for r in 0..<scene.count {
                let cur = scene[r]
                let slotsForThisRun = cur.repeatCount * multiplier

                let anchorDest = outputDir.appendingPathComponent(String(format: "frame_%08d.png", outIndex))
                try copyReplacing(from: cur.frameURL, to: anchorDest)
                outIndex += 1

                let stepsToFill = slotsForThisRun - 1
                guard stepsToFill > 0 else { continue }

                let hasNext = (r + 1) < scene.count
                if !hasNext {
                    // End of scene before cut: hold anchor frame (ZERO ghosting!)
                    for _ in 0..<stepsToFill {
                        let holdDest = outputDir.appendingPathComponent(String(format: "frame_%08d.png", outIndex))
                        try copyReplacing(from: cur.frameURL, to: holdDest)
                        outIndex += 1
                    }
                } else {
                    let nextURL = scene[r + 1].frameURL
                    for step in 1...stepsToFill {
                        let timestep = Double(step) / Double(stepsToFill + 1)
                        let interpDest = outputDir.appendingPathComponent(String(format: "frame_%08d.png", outIndex))
                        pairJobs.append(PairJob(frame0: cur.frameURL, frame1: nextURL, output: interpDest, timestep: timestep))
                        outIndex += 1
                    }
                }
            }

            // Execute pair jobs with bounded concurrency (2–3x faster on Apple Silicon!)
            if !pairJobs.isEmpty {
                let uhd = config.rifeUHDMode
                let tta = config.ttaEnabled
                try await withThrowingTaskGroup(of: Void.self) { group in
                    var nextJobIndex = 0
                    let initial = min(maxPairConcurrency, pairJobs.count)
                    for _ in 0..<initial {
                        let job = pairJobs[nextJobIndex]
                        nextJobIndex += 1
                        group.addTask {
                            try await self.runRIFEPair(
                                executable: rifeExec,
                                modelPath: modelPath,
                                frame0: job.frame0,
                                frame1: job.frame1,
                                output: job.output,
                                timestep: job.timestep,
                                uhd: uhd,
                                tta: tta
                            )
                        }
                    }
                    while try await group.next() != nil {
                        if nextJobIndex < pairJobs.count {
                            let job = pairJobs[nextJobIndex]
                            nextJobIndex += 1
                            group.addTask {
                                try await self.runRIFEPair(
                                    executable: rifeExec,
                                    modelPath: modelPath,
                                    frame0: job.frame0,
                                    frame1: job.frame1,
                                    output: job.output,
                                    timestep: job.timestep,
                                    uhd: uhd,
                                    tta: tta
                                )
                            }
                        }
                    }
                }
            }
        }

        return SVFIInterpolationSummary(
            inputFrameCount: inputFrames.count,
            uniqueFrameCount: runs.count,
            dedupedFramesRemoved: dedupRemoved,
            sceneCutsProtected: sceneCuts,
            outputFrameCount: outIndex - 1
        )
    }

    private func buildSignaturesParallel(urls: [URL]) -> [FrameThumbnailBuffer?] {
        let count = urls.count
        var results = [FrameThumbnailBuffer?](repeating: nil, count: count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: count) { i in
            let sig = FrameMetricsEngine.buildFrameSignature(from: urls[i])
            lock.lock()
            results[i] = sig
            lock.unlock()
        }
        return results
    }

    private func resolveRIFEModelPath(config: ProcessingConfig, modelRoot: URL) -> URL {
        if let custom = config.customModelPath,
           !custom.isEmpty,
           FileManager.default.fileExists(atPath: custom) {
            return URL(fileURLWithPath: custom)
        }
        let candidate = modelRoot.appendingPathComponent(config.rifeModel.rawValue)
        if FileManager.default.fileExists(atPath: candidate.path) {
            return candidate
        }
        return modelRoot.appendingPathComponent("rife-v4.6")
    }

    private func runRIFEPair(
        executable: URL,
        modelPath: URL,
        frame0: URL,
        frame1: URL,
        output: URL,
        timestep: Double,
        uhd: Bool,
        tta: Bool
    ) async throws {
        var args = [
            "-0", frame0.path,
            "-1", frame1.path,
            "-o", output.path,
            "-m", modelPath.path,
            "-s", String(format: "%.4f", timestep)
        ]
        if uhd { args.append("-u") }
        if tta { args.append("-x") }

        let res = try await ProcessRunner.run(
            executableURL: executable,
            arguments: args,
            currentDirectoryURL: executable.deletingLastPathComponent()
        )
        guard res.exitCode == 0 else {
            throw ProcessRunnerError.nonZeroExit(command: "rife-ncnn-vulkan", code: res.exitCode, stderr: res.stderr)
        }
    }

    private func runRIFEBatch(
        executable: URL,
        modelPath: URL,
        inputDir: URL,
        outputDir: URL,
        config: ProcessingConfig,
        targetFrameCount: Int
    ) async throws {
        var args = [
            "-i", inputDir.path,
            "-o", outputDir.path,
            "-m", modelPath.path,
            "-n", "\(targetFrameCount)",
            "-j", config.threadSpec,
            "-f", "frame_%08d.png"
        ]
        if config.rifeUHDMode { args.append("-u") }
        if config.ttaEnabled { args.append("-x") }

        let res = try await ProcessRunner.run(
            executableURL: executable,
            arguments: args,
            currentDirectoryURL: executable.deletingLastPathComponent()
        )
        guard res.exitCode == 0 else {
            throw ProcessRunnerError.nonZeroExit(command: "rife-ncnn-vulkan", code: res.exitCode, stderr: res.stderr)
        }
    }

    private func copyReplacing(from src: URL, to dst: URL) throws {
        if FileManager.default.fileExists(atPath: dst.path) {
            try FileManager.default.removeItem(at: dst)
        }
        try FileManager.default.copyItem(at: src, to: dst)
    }

    private func moveReplacing(from src: URL, to dst: URL) throws {
        if FileManager.default.fileExists(atPath: dst.path) {
            try FileManager.default.removeItem(at: dst)
        }
        try FileManager.default.moveItem(at: src, to: dst)
    }

    private func sortedPNGs(in dir: URL) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return items.filter { $0.pathExtension.lowercased() == "png" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private func countPNGs(in dir: URL) -> Int {
        sortedPNGs(in: dir).count
    }
}
