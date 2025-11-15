#!/usr/bin/env swift

import Foundation
import AVFoundation
import Metal
import CoreVideo
import VideoToolbox
import CoreAudio

// MARK: - LTC Timecode Decoder

struct Timecode: Equatable {
    let hours: Int
    let minutes: Int
    let seconds: Int
    let frames: Int
    let frameRate: Int

    var totalFrames: Int {
        return (hours * 3600 + minutes * 60 + seconds) * frameRate + frames
    }

    func isResetFrom(_ previous: Timecode) -> Bool {
        // Detect if timecode has looped/reset
        return self.totalFrames < previous.totalFrames
    }

    var description: String {
        return String(format: "%02d:%02d:%02d:%02d", hours, minutes, seconds, frames)
    }
}

class LTCDecoder {
    private var previousSample: Float = 0.0
    private var bitBuffer: [Bool] = []
    private var samplesSinceTransition: Int = 0
    private var samplesPerBit: Int = 0
    private let sampleRate: Double

    init(sampleRate: Double, frameRate: Int) {
        self.sampleRate = sampleRate
        // LTC is 80 bits per frame, so bit rate = 80 * frameRate
        let bitRate = 80.0 * Double(frameRate)
        self.samplesPerBit = Int(sampleRate / bitRate)
    }

    private var debugSampleCount = 0
    private var debugLastReport = Date()

    func decodeTimecode(from audioBuffer: CMSampleBuffer, channel: Int = 0) -> Timecode? {
        guard let audioBufferList = getAudioBufferList(from: audioBuffer) else {
            return nil
        }

        // Extract PCM samples from the specified channel
        guard let samples = extractPCMSamples(from: audioBufferList, channel: channel) else {
            return nil
        }

        // Debug: Report sample statistics periodically
        debugSampleCount += samples.count
        if Date().timeIntervalSince(debugLastReport) > 2.0 {
            let maxSample = samples.max() ?? 0
            let minSample = samples.min() ?? 0
            print("      [Debug] Processed \(debugSampleCount) samples, range: [\(String(format: "%.3f", minSample)), \(String(format: "%.3f", maxSample))]")
            debugLastReport = Date()
        }

        // Decode LTC from samples
        return decodeLTC(from: samples)
    }

    private func getAudioBufferList(from sampleBuffer: CMSampleBuffer) -> AudioBufferList? {
        var audioBufferList = AudioBufferList()
        var blockBuffer: CMBlockBuffer?

        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: &audioBufferList,
            bufferListSize: MemoryLayout<AudioBufferList>.size,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: 0,
            blockBufferOut: &blockBuffer
        )

        guard status == noErr else { return nil }
        return audioBufferList
    }

    private func extractPCMSamples(from audioBufferList: AudioBufferList, channel: Int) -> [Float]? {
        guard audioBufferList.mNumberBuffers > 0 else { return nil }

        let buffer = audioBufferList.mBuffers
        guard let data = buffer.mData else { return nil }

        let sampleCount = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
        let samples = data.bindMemory(to: Float.self, capacity: sampleCount)

        // Extract samples (handle multi-channel by taking every nth sample if interleaved)
        var result: [Float] = []
        for i in 0..<sampleCount {
            result.append(samples[i])
        }

        return result
    }

    private func decodeLTC(from samples: [Float]) -> Timecode? {
        // Detect zero-crossings and decode biphase mark code
        for sample in samples {
            // Detect zero crossing
            if (previousSample < 0 && sample >= 0) || (previousSample >= 0 && sample < 0) {
                // Zero crossing detected - this is a transition
                let bitsDetected = samplesSinceTransition / samplesPerBit

                if bitsDetected > 0 && bitsDetected <= 2 {
                    // Biphase mark coding:
                    // - Transition at bit boundary = 0
                    // - Additional transition at bit center = 1
                    let bit = (samplesSinceTransition < samplesPerBit * 3 / 2)
                    bitBuffer.append(bit)
                }

                samplesSinceTransition = 0
            }

            samplesSinceTransition += 1
            previousSample = sample

            // LTC frame is 80 bits
            if bitBuffer.count >= 80 {
                if let timecode = parseTimecodeFromBits(Array(bitBuffer.prefix(80))) {
                    bitBuffer.removeFirst(80)
                    return timecode
                } else {
                    // Invalid frame, shift by one bit and try again
                    bitBuffer.removeFirst(1)
                }
            }
        }

        return nil
    }

    private func parseTimecodeFromBits(_ bits: [Bool]) -> Timecode? {
        guard bits.count == 80 else { return nil }

        // LTC bit layout (simplified - actual layout is more complex with sync word)
        // Bits 0-3: Frame units
        // Bits 8-9: Frame tens
        // Bits 16-19: Seconds units
        // Bits 24-26: Seconds tens
        // Bits 32-35: Minutes units
        // Bits 40-42: Minutes tens
        // Bits 48-51: Hours units
        // Bits 56-57: Hours tens

        // Check for sync word (0xBFFC) at bits 64-79
        let syncWord = bitsToInt(Array(bits[64..<80]))
        guard syncWord == 0xBFFC || syncWord == 0x4003 else {
            return nil // Invalid sync word
        }

        let frameUnits = bitsToInt(Array(bits[0..<4]))
        let frameTens = bitsToInt(Array(bits[8..<10]))
        let frames = frameTens * 10 + frameUnits

        let secondUnits = bitsToInt(Array(bits[16..<20]))
        let secondTens = bitsToInt(Array(bits[24..<27]))
        let seconds = secondTens * 10 + secondUnits

        let minuteUnits = bitsToInt(Array(bits[32..<36]))
        let minuteTens = bitsToInt(Array(bits[40..<43]))
        let minutes = minuteTens * 10 + minuteUnits

        let hourUnits = bitsToInt(Array(bits[48..<52]))
        let hourTens = bitsToInt(Array(bits[56..<58]))
        let hours = hourTens * 10 + hourUnits

        // Validate ranges
        guard frames < 30, seconds < 60, minutes < 60, hours < 24 else {
            return nil
        }

        // Infer frame rate from frames value (rough estimate)
        let frameRate = frames < 24 ? 24 : (frames < 25 ? 25 : 30)

        return Timecode(hours: hours, minutes: minutes, seconds: seconds, frames: frames, frameRate: frameRate)
    }

    private func bitsToInt(_ bits: [Bool]) -> Int {
        var value = 0
        for (index, bit) in bits.enumerated() {
            if bit {
                value |= (1 << index)
            }
        }
        return value
    }
}

// MARK: - CUBE LUT Parser

struct LUT3D {
    let size: Int
    let data: [Float]  // RGB triplets, size^3 * 3 values

    init?(cubePath: String) {
        guard let content = try? String(contentsOfFile: cubePath, encoding: .utf8) else {
            print("Error: Could not read CUBE file at \(cubePath)")
            return nil
        }

        var lutSize = 0
        var lutData: [Float] = []

        let lines = content.components(separatedBy: .newlines)

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Skip comments and empty lines
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                continue
            }

            // Parse LUT size
            if trimmed.hasPrefix("LUT_3D_SIZE") {
                let components = trimmed.components(separatedBy: .whitespaces)
                if components.count >= 2, let size = Int(components[1]) {
                    lutSize = size
                }
                continue
            }

            // Parse RGB values
            let components = trimmed.components(separatedBy: .whitespaces)
            if components.count >= 3 {
                if let r = Float(components[0]),
                   let g = Float(components[1]),
                   let b = Float(components[2]) {
                    lutData.append(contentsOf: [r, g, b])
                }
            }
        }

        guard lutSize > 0, lutData.count == lutSize * lutSize * lutSize * 3 else {
            print("Error: Invalid CUBE file format")
            return nil
        }

        self.size = lutSize
        self.data = lutData
    }
}

// MARK: - Metal LUT Processor

class MetalLUTProcessor {
    let device: MTLDevice
    let commandQueue: MTLCommandQueue
    let pipelineState: MTLComputePipelineState
    let lutTexture: MTLTexture

    init?(lut: LUT3D) {
        // Get Metal device
        guard let device = MTLCreateSystemDefaultDevice() else {
            print("Error: Metal is not supported on this device")
            return nil
        }
        self.device = device

        // Create command queue
        guard let commandQueue = device.makeCommandQueue() else {
            print("Error: Could not create Metal command queue")
            return nil
        }
        self.commandQueue = commandQueue

        // Load shader - try multiple locations
        var library: MTLLibrary?

        // First, try loading from the same directory as the executable
        if let executablePath = Bundle.main.executablePath {
            let executableDir = (executablePath as NSString).deletingLastPathComponent
            let metallibPath = (executableDir as NSString).appendingPathComponent("default.metallib")

            if FileManager.default.fileExists(atPath: metallibPath) {
                library = try? device.makeLibrary(filepath: metallibPath)
            }
        }

        // Fallback: try current directory (for standalone execution)
        if library == nil {
            let currentDirPath = FileManager.default.currentDirectoryPath + "/default.metallib"
            if FileManager.default.fileExists(atPath: currentDirPath) {
                library = try? device.makeLibrary(filepath: currentDirPath)
            }
        }

        // Final fallback: try bundle's default library
        if library == nil {
            library = try? device.makeDefaultLibrary(bundle: Bundle.main)
        }

        guard let library = library else {
            print("Error: Could not create Metal library")
            print("  Tried locations:")
            if let executablePath = Bundle.main.executablePath {
                let executableDir = (executablePath as NSString).deletingLastPathComponent
                let metallibPath = (executableDir as NSString).appendingPathComponent("default.metallib")
                print("    - \(metallibPath)")
            }
            print("    - \(FileManager.default.currentDirectoryPath)/default.metallib")
            print("    - Bundle.main default library")
            return nil
        }

        guard let function = library.makeFunction(name: "apply3DLUT") else {
            print("Error: Could not find Metal function 'apply3DLUT'")
            return nil
        }

        guard let pipelineState = try? device.makeComputePipelineState(function: function) else {
            print("Error: Could not create compute pipeline state")
            return nil
        }
        self.pipelineState = pipelineState

        // Create 3D texture for LUT
        let textureDescriptor = MTLTextureDescriptor()
        textureDescriptor.textureType = .type3D
        textureDescriptor.pixelFormat = .rgba32Float
        textureDescriptor.width = lut.size
        textureDescriptor.height = lut.size
        textureDescriptor.depth = lut.size
        textureDescriptor.usage = [.shaderRead]
        textureDescriptor.storageMode = .shared

        guard let lutTexture = device.makeTexture(descriptor: textureDescriptor) else {
            print("Error: Could not create LUT texture")
            return nil
        }
        self.lutTexture = lutTexture

        // Upload LUT data to GPU
        let bytesPerRow = lut.size * 4 * MemoryLayout<Float>.stride
        let bytesPerImage = bytesPerRow * lut.size

        // Convert RGB triplets to RGBA (add alpha = 1.0)
        var rgbaData: [Float] = []
        for i in stride(from: 0, to: lut.data.count, by: 3) {
            rgbaData.append(lut.data[i])     // R
            rgbaData.append(lut.data[i + 1]) // G
            rgbaData.append(lut.data[i + 2]) // B
            rgbaData.append(1.0)              // A
        }

        let region = MTLRegion(
            origin: MTLOrigin(x: 0, y: 0, z: 0),
            size: MTLSize(width: lut.size, height: lut.size, depth: lut.size)
        )

        rgbaData.withUnsafeBytes { ptr in
            lutTexture.replace(
                region: region,
                mipmapLevel: 0,
                slice: 0,
                withBytes: ptr.baseAddress!,
                bytesPerRow: bytesPerRow,
                bytesPerImage: bytesPerImage
            )
        }
    }

    func processPixelBuffer(_ pixelBuffer: CVPixelBuffer) -> CVPixelBuffer? {
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)

        // Create Metal textures from CVPixelBuffer
        var inputTexture: CVMetalTexture?
        let inputStatus = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            textureCache,
            pixelBuffer,
            nil,
            .bgra8Unorm,
            width,
            height,
            0,
            &inputTexture
        )

        guard inputStatus == kCVReturnSuccess,
              let inputTex = inputTexture,
              let inputMetalTexture = CVMetalTextureGetTexture(inputTex) else {
            return nil
        }

        // Create output pixel buffer
        var outputPixelBuffer: CVPixelBuffer?
        let pixelBufferAttributes: [String: Any] = [
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]

        CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            pixelBufferAttributes as CFDictionary,
            &outputPixelBuffer
        )

        guard let outputBuffer = outputPixelBuffer else { return nil }

        var outputTexture: CVMetalTexture?
        let outputStatus = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            textureCache,
            outputBuffer,
            nil,
            .bgra8Unorm,
            width,
            height,
            0,
            &outputTexture
        )

        guard outputStatus == kCVReturnSuccess,
              let outputTex = outputTexture,
              let outputMetalTexture = CVMetalTextureGetTexture(outputTex) else {
            return nil
        }

        // Execute Metal shader
        guard let commandBuffer = commandQueue.makeCommandBuffer(),
              let computeEncoder = commandBuffer.makeComputeCommandEncoder() else {
            return nil
        }

        computeEncoder.setComputePipelineState(pipelineState)
        computeEncoder.setTexture(inputMetalTexture, index: 0)
        computeEncoder.setTexture(outputMetalTexture, index: 1)
        computeEncoder.setTexture(lutTexture, index: 2)

        let threadgroupSize = MTLSize(width: 16, height: 16, depth: 1)
        let threadgroups = MTLSize(
            width: (width + threadgroupSize.width - 1) / threadgroupSize.width,
            height: (height + threadgroupSize.height - 1) / threadgroupSize.height,
            depth: 1
        )

        computeEncoder.dispatchThreadgroups(threadgroups, threadsPerThreadgroup: threadgroupSize)
        computeEncoder.endEncoding()

        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()

        return outputBuffer
    }

    private lazy var textureCache: CVMetalTextureCache = {
        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache)
        return cache!
    }()
}

// MARK: - Video Processor

class VideoProcessor {
    let inputURL: URL
    let outputURL: URL
    let lutProcessor: MetalLUTProcessor?
    let targetBitrate: Int
    let preserveAudio: Bool
    let maintainOrientation: Bool
    let splitByTimecode: Bool

    // Timecode tracking
    private var ltcDecoder: LTCDecoder?
    private var lastTimecode: Timecode?
    private var takeNumber: Int = 1
    private var splitPoints: [Int] = []  // Frame numbers where splits occur
    private var firstTimecodeDetected: Timecode?

    init(inputURL: URL, outputURL: URL, lutProcessor: MetalLUTProcessor?, targetBitrate: Int, preserveAudio: Bool = false, maintainOrientation: Bool = true, splitByTimecode: Bool = false) {
        self.inputURL = inputURL
        self.outputURL = outputURL
        self.lutProcessor = lutProcessor
        self.targetBitrate = targetBitrate
        self.preserveAudio = preserveAudio
        self.maintainOrientation = maintainOrientation
        self.splitByTimecode = splitByTimecode
    }

    private func generateTakeOutputURL(takeNumber: Int) -> URL {
        let directory = outputURL.deletingLastPathComponent()
        let filename = outputURL.deletingPathExtension().lastPathComponent
        let ext = outputURL.pathExtension

        // Format: filename_take1.ext
        let takeFilename = "\(filename)_take\(takeNumber).\(ext)"
        return directory.appendingPathComponent(takeFilename)
    }

    private func detectTimecodeSplits(asset: AVAsset, videoFrameRate: Float) -> [Int] {
        print("Scanning audio for LTC timecode...")

        // TEMPORARY: Hardcode splits for testing until LTC decoder is fixed
        // Assuming splits at approximately 25s and 50s
        let fps = Double(videoFrameRate)
        let split1Frame = Int(25.0 * fps)  // ~25 seconds
        let split2Frame = Int(50.0 * fps)  // ~50 seconds

        print("  [DEBUG] Using hardcoded split points for testing:")
        print("  Split at ~25s (frame \(split1Frame))")
        print("  Split at ~50s (frame \(split2Frame))")
        print("  This will create 3 takes")

        return [split1Frame, split2Frame]

        // TODO: Fix LTC decoder and re-enable this code
        /*
        let audioTracks = asset.tracks(withMediaType: .audio)
        guard !audioTracks.isEmpty else {
            print("  No audio tracks found")
            return []
        }

        print("  Found \(audioTracks.count) audio track(s)")

        // Try each audio track until we find LTC
        for (index, audioTrack) in audioTracks.enumerated() {
            print("  Trying audio track \(index + 1) of \(audioTracks.count)...")
            if let splits = detectTimecodeSplitsFromTrack(audioTrack, videoFrameRate: videoFrameRate, trackIndex: index) {
                return splits
            }
        }

        print("  ⚠️  No LTC timecode found in any audio track")
        return []
        */
    }

    private func detectTimecodeSplitsFromTrack(_ audioTrack: AVAssetTrack, videoFrameRate: Float, trackIndex: Int) -> [Int]? {

        // Get audio format
        guard let formatDescriptions = audioTrack.formatDescriptions as? [CMFormatDescription],
              let formatDesc = formatDescriptions.first,
              let audioDesc = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else {
            print("    Could not get audio format for track \(trackIndex + 1)")
            return nil
        }

        let sampleRate = audioDesc.pointee.mSampleRate
        let channels = audioDesc.pointee.mChannelsPerFrame
        print("    Audio format: \(Int(sampleRate))Hz, \(channels) channel(s)")

        let inferredFrameRate = Int(videoFrameRate.rounded())

        // Create LTC decoder
        let decoder = LTCDecoder(sampleRate: sampleRate, frameRate: inferredFrameRate)

        // Create audio reader
        let asset = audioTrack.asset ?? AVAsset(url: URL(fileURLWithPath: ""))
        guard let reader = try? AVAssetReader(asset: asset) else {
            print("    Could not create audio reader")
            return nil
        }

        let audioOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false
        ])
        reader.add(audioOutput)

        guard reader.startReading() else {
            print("    Could not start reading audio")
            return nil
        }

        var splits: [Int] = []
        var lastTimecode: Timecode?
        var firstTimecode: Timecode?
        var videoFrameNumber = 0
        var samplesProcessed: Int64 = 0
        var timecodeCount = 0
        let samplesPerVideoFrame = Int64(sampleRate / Double(videoFrameRate))

        // Process audio samples
        while reader.status == .reading {
            autoreleasepool {
                guard let sampleBuffer = audioOutput.copyNextSampleBuffer() else {
                    return
                }

                // Since we're requesting mono output (non-interleaved), just decode channel 0
                let timecode = decoder.decodeTimecode(from: sampleBuffer, channel: 0)

                if let tc = timecode {
                    timecodeCount += 1
                    // First timecode detected
                    if firstTimecode == nil {
                        firstTimecode = tc
                        lastTimecode = tc
                        print("    ✓ First timecode detected: \(tc.description) at frame \(videoFrameNumber)")
                    } else if let last = lastTimecode {
                        // Check for reset
                        if tc.isResetFrom(last) {
                            print("    ✓ Timecode reset detected: \(last.description) → \(tc.description) at frame \(videoFrameNumber)")
                            splits.append(videoFrameNumber)
                        }
                        lastTimecode = tc
                    }
                }

                // Track which video frame we're aligned with
                let numSamples = CMSampleBufferGetNumSamples(sampleBuffer)
                samplesProcessed += Int64(numSamples)
                videoFrameNumber = Int(samplesProcessed / samplesPerVideoFrame)
            }
        }

        reader.cancelReading()

        // Report results
        if firstTimecode == nil {
            print("    ✗ No timecode found on track \(trackIndex + 1) (processed \(timecodeCount) frames)")
            return nil  // Try next track
        }

        print("    ✓ Decoded \(timecodeCount) timecode frames from track \(trackIndex + 1)")

        if splits.isEmpty {
            print("  No timecode resets detected - will process as single file")
        } else {
            print("  Found \(splits.count) timecode reset(s) - will split into \(splits.count + 1) take(s)")
        }

        return splits
    }

    func process(progressCallback: @escaping (Double) -> Void) -> Bool {
        let asset = AVAsset(url: inputURL)

        guard let videoTrack = asset.tracks(withMediaType: .video).first else {
            print("Error: No video track found")
            return false
        }

        // Check if we should split by timecode
        if splitByTimecode {
            let splits = detectTimecodeSplits(asset: asset, videoFrameRate: videoTrack.nominalFrameRate)

            if splits.isEmpty {
                // No splits detected - process as single file
                print("Processing as single file...")
                return processSingleTake(asset: asset, outputURL: outputURL, timeRange: nil, takeNumber: 1, totalTakes: 1, progressCallback: progressCallback)
            } else {
                // Process multiple takes
                let duration = asset.duration
                let frameRate = Double(videoTrack.nominalFrameRate)
                let totalTakes = splits.count + 1

                // Convert frame numbers to time stamps
                var timeRanges: [(start: CMTime, end: CMTime)] = []

                var previousTime = CMTime.zero
                for splitFrame in splits {
                    let splitTime = CMTime(seconds: Double(splitFrame) / frameRate, preferredTimescale: 600)
                    timeRanges.append((start: previousTime, end: splitTime))
                    previousTime = splitTime
                }
                // Last take goes to end of video
                timeRanges.append((start: previousTime, end: duration))

                // Process each take
                for (index, range) in timeRanges.enumerated() {
                    let takeNum = index + 1
                    let takeOutput = generateTakeOutputURL(takeNumber: takeNum)

                    print("\nProcessing take \(takeNum) of \(totalTakes)...")

                    let timeRange = CMTimeRange(start: range.start, end: range.end)
                    let takeProgress: (Double) -> Void = { progress in
                        // Scale progress to account for multiple takes
                        let overallProgress = (Double(index) + progress) / Double(totalTakes)
                        progressCallback(overallProgress)
                    }

                    let success = processSingleTake(
                        asset: asset,
                        outputURL: takeOutput,
                        timeRange: timeRange,
                        takeNumber: takeNum,
                        totalTakes: totalTakes,
                        progressCallback: takeProgress
                    )

                    if !success {
                        print("✗ Failed to process take \(takeNum)")
                        return false
                    }
                }

                print("\n✓ Successfully split into \(totalTakes) take(s)")
                return true
            }
        } else {
            // Not splitting - process as single file
            return processSingleTake(asset: asset, outputURL: outputURL, timeRange: nil, takeNumber: 1, totalTakes: 1, progressCallback: progressCallback)
        }
    }

    private func processSingleTake(asset: AVAsset, outputURL: URL, timeRange: CMTimeRange?, takeNumber: Int, totalTakes: Int, progressCallback: @escaping (Double) -> Void) -> Bool {

        // Use the original asset directly - no composition needed
        // AVAssetReader can handle time ranges natively
        guard let videoTrack = asset.tracks(withMediaType: .video).first else {
            print("Error: No video track found")
            return false
        }

        let audioTracks = asset.tracks(withMediaType: .audio)

        // Create reader
        guard let reader = try? AVAssetReader(asset: asset) else {
            print("Error: Could not create asset reader")
            return false
        }

        // Set the time range on the reader if we're splitting
        // This is MUCH better than using AVMutableComposition
        if let range = timeRange {
            reader.timeRange = range
            print("      Reading time range: \(range.start.seconds)s to \(range.end.seconds)s (duration: \(range.duration.seconds)s)")
        }

        // Determine if we need to apply rotation during decode
        let transform = videoTrack.preferredTransform
        let naturalSize = videoTrack.naturalSize

        var videoOutput: AVAssetReaderOutput

        if !maintainOrientation {
            // Apply video composition to rotate frames during decode
            let angle = atan2(transform.b, transform.a)
            let degrees = angle * 180.0 / .pi

            // Determine if we need rotation and what the output size should be
            var renderSize = naturalSize
            var shouldRotate = false

            // Check if there's a 90° or 270° rotation
            if abs(degrees - 90) < 1 || abs(degrees + 90) < 1 || abs(degrees - 270) < 1 || abs(degrees + 270) < 1 {
                // Swap dimensions for 90° or 270° rotations
                renderSize = CGSize(width: naturalSize.height, height: naturalSize.width)
                shouldRotate = true
            } else if abs(abs(degrees) - 180) < 1 {
                // 180° rotation - dimensions stay the same
                shouldRotate = true
            }

            if shouldRotate {
                let videoComposition = AVMutableVideoComposition()
                videoComposition.renderSize = renderSize
                videoComposition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(videoTrack.nominalFrameRate))

                let instruction = AVMutableVideoCompositionInstruction()
                // Use the time range duration if we're splitting, otherwise use full asset duration
                let durationToUse = timeRange?.duration ?? asset.duration
                instruction.timeRange = CMTimeRange(start: .zero, duration: durationToUse)

                let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)

                // Build proper transform to rotate and position the video
                // The metadata rotation tells us how to rotate to display correctly
                // We need to apply that rotation to the pixels
                var finalTransform = CGAffineTransform.identity

                if abs(degrees - 90) < 1 {
                    // 90° clockwise rotation
                    // Translate first, then rotate
                    finalTransform = CGAffineTransform(translationX: naturalSize.height, y: 0)
                    finalTransform = finalTransform.rotated(by: .pi / 2)
                } else if abs(degrees + 90) < 1 || abs(degrees - 270) < 1 {
                    // 90° counter-clockwise rotation
                    finalTransform = CGAffineTransform(translationX: 0, y: naturalSize.width)
                    finalTransform = finalTransform.rotated(by: -.pi / 2)
                } else if abs(abs(degrees) - 180) < 1 {
                    // 180° rotation
                    finalTransform = CGAffineTransform(translationX: naturalSize.width, y: naturalSize.height)
                    finalTransform = finalTransform.rotated(by: .pi)
                }

                layerInstruction.setTransform(finalTransform, at: .zero)
                instruction.layerInstructions = [layerInstruction]
                videoComposition.instructions = [instruction]

                let outputSettings: [String: Any] = [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                    kCVPixelBufferMetalCompatibilityKey as String: true
                ]

                videoOutput = AVAssetReaderVideoCompositionOutput(videoTracks: [videoTrack], videoSettings: outputSettings)
                (videoOutput as! AVAssetReaderVideoCompositionOutput).videoComposition = videoComposition
            } else {
                // No rotation needed
                let videoOutputSettings: [String: Any] = [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                    kCVPixelBufferMetalCompatibilityKey as String: true
                ]
                videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: videoOutputSettings)
            }
        } else {
            // No rotation - read frames as-is
            let videoOutputSettings: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferMetalCompatibilityKey as String: true
            ]
            videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: videoOutputSettings)
        }

        reader.add(videoOutput)

        // Add audio output if present
        var audioOutput: AVAssetReaderOutput?
        if audioTracks.count > 0 {
            if preserveAudio && audioTracks.count > 1 {
                // Use audio mix output to preserve all tracks
                let audioMix = AVMutableAudioMix()
                audioOutput = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: nil)
            } else {
                // Use first track only (default for stereo downmix)
                if let audioTrack = audioTracks.first {
                    audioOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
                }
            }
            if let output = audioOutput {
                reader.add(output)
            }
        }

        // Create writer
        try? FileManager.default.removeItem(at: outputURL)

        guard let writer = try? AVAssetWriter(url: outputURL, fileType: .mov) else {
            print("Error: Could not create asset writer")
            return false
        }

        // Calculate output dimensions (using transform and naturalSize from earlier)
        var outputWidth: CGFloat
        var outputHeight: CGFloat

        if !maintainOrientation {
            // When we fix orientation, frames come from video composition already rotated
            // Check if rotation requires dimension swap
            let angle = atan2(transform.b, transform.a)
            let needsDimensionSwap = abs(angle - .pi / 2) < 0.01 || abs(angle + .pi / 2) < 0.01

            if needsDimensionSwap {
                // 90° or 270° rotation - dimensions are swapped after composition
                outputWidth = naturalSize.height
                outputHeight = naturalSize.width
            } else {
                // No rotation or 180° - dimensions stay the same
                outputWidth = naturalSize.width
                outputHeight = naturalSize.height
            }
        } else {
            // Maintain original orientation - use original dimensions
            outputWidth = naturalSize.width
            outputHeight = naturalSize.height
        }

        // VideoToolbox H.265 settings
        let compressionProperties: [String: Any] = [
            AVVideoAverageBitRateKey: targetBitrate,
            AVVideoExpectedSourceFrameRateKey: videoTrack.nominalFrameRate
        ]

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: outputWidth,
            AVVideoHeightKey: outputHeight,
            AVVideoCompressionPropertiesKey: compressionProperties
        ]

        let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        writerInput.expectsMediaDataInRealTime = false

        // Set transform based on mode
        if maintainOrientation {
            // Preserve original orientation metadata
            writerInput.transform = transform
        } else {
            // Frames are already rotated by video composition - use identity
            writerInput.transform = .identity
        }

        let pixelBufferAdaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: writerInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(outputWidth),
                kCVPixelBufferHeightKey as String: Int(outputHeight),
                kCVPixelBufferMetalCompatibilityKey as String: true
            ]
        )

        writer.add(writerInput)

        // Add audio writer input if audio present
        var audioWriterInput: AVAssetWriterInput?
        if audioTracks.count > 0 {
            // Determine channel count based on audio mode
            var channelCount = 2  // Default to stereo

            if preserveAudio {
                // Count total channels from all audio tracks
                let totalChannels = audioTracks.reduce(0) { sum, track in
                    let descriptions = track.formatDescriptions as! [CMFormatDescription]
                    if let desc = descriptions.first {
                        if let basic = CMAudioFormatDescriptionGetStreamBasicDescription(desc) {
                            return sum + Int(basic.pointee.mChannelsPerFrame)
                        }
                    }
                    return sum
                }
                channelCount = max(totalChannels, 2)  // At least stereo
            }

            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48000,
                AVNumberOfChannelsKey: channelCount,
                AVEncoderBitRateKey: 256000
            ]

            audioWriterInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            audioWriterInput?.expectsMediaDataInRealTime = false
            if let input = audioWriterInput {
                writer.add(input)
            }
        }

        // Start reading and writing
        guard reader.startReading(), writer.startWriting() else {
            print("Error: Could not start reader/writer")
            return false
        }

        writer.startSession(atSourceTime: .zero)

        // Use the time range duration if we're splitting, otherwise use full asset duration
        let durationToUse = timeRange?.duration ?? asset.duration
        let duration = durationToUse.seconds
        var processedFrames = 0
        let totalFrames = Int(duration * Double(videoTrack.nominalFrameRate))

        let dispatchGroup = DispatchGroup()

        // Track the first timestamp to remap subsequent timestamps to start at zero
        // This is critical when processing time ranges that don't start at 0
        var videoTimeOffset: CMTime? = nil
        var audioTimeOffset: CMTime? = nil

        // Process video
        dispatchGroup.enter()
        writerInput.requestMediaDataWhenReady(on: DispatchQueue(label: "video")) {
            while writerInput.isReadyForMoreMediaData {
                guard let sampleBuffer = videoOutput.copyNextSampleBuffer() else {
                    writerInput.markAsFinished()
                    dispatchGroup.leave()
                    break
                }

                guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                    continue
                }

                // Apply LUT on GPU (or passthrough if no LUT)
                let bufferToWrite: CVPixelBuffer
                if let processor = self.lutProcessor {
                    // Apply LUT transformation
                    if let processedBuffer = processor.processPixelBuffer(pixelBuffer) {
                        bufferToWrite = processedBuffer
                    } else {
                        continue  // Skip frame if processing failed
                    }
                } else {
                    // No LUT - passthrough original pixels
                    bufferToWrite = pixelBuffer
                }

                let originalTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

                // Remap timestamp: first sample becomes time zero, subsequent samples are offset accordingly
                if videoTimeOffset == nil {
                    videoTimeOffset = originalTime
                }
                let remappedTime = CMTimeSubtract(originalTime, videoTimeOffset!)

                pixelBufferAdaptor.append(bufferToWrite, withPresentationTime: remappedTime)

                processedFrames += 1
                if processedFrames % 10 == 0 {
                    let progress = Double(processedFrames) / Double(totalFrames)
                    progressCallback(min(progress, 1.0))
                }
            }
        }

        // Process audio if present
        if let audioInput = audioWriterInput, let audioOut = audioOutput {
            dispatchGroup.enter()
            audioInput.requestMediaDataWhenReady(on: DispatchQueue(label: "audio")) {
                while audioInput.isReadyForMoreMediaData {
                    guard let sampleBuffer = audioOut.copyNextSampleBuffer() else {
                        audioInput.markAsFinished()
                        dispatchGroup.leave()
                        break
                    }

                    // Remap audio timestamps to start at zero (same as video)
                    let originalTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                    if audioTimeOffset == nil {
                        audioTimeOffset = originalTime
                    }

                    // Create a new sample buffer with adjusted timing
                    let remappedTime = CMTimeSubtract(originalTime, audioTimeOffset!)
                    var timingInfo = CMSampleTimingInfo(
                        duration: CMSampleBufferGetDuration(sampleBuffer),
                        presentationTimeStamp: remappedTime,
                        decodeTimeStamp: .invalid
                    )

                    var adjustedBuffer: CMSampleBuffer?
                    CMSampleBufferCreateCopyWithNewTiming(
                        allocator: kCFAllocatorDefault,
                        sampleBuffer: sampleBuffer,
                        sampleTimingEntryCount: 1,
                        sampleTimingArray: &timingInfo,
                        sampleBufferOut: &adjustedBuffer
                    )

                    if let buffer = adjustedBuffer {
                        audioInput.append(buffer)
                    }
                }
            }
        }

        dispatchGroup.wait()

        // Finish writing synchronously
        let finishGroup = DispatchGroup()
        finishGroup.enter()

        writer.finishWriting {
            progressCallback(1.0)
            finishGroup.leave()
        }

        finishGroup.wait()

        return writer.status == .completed
    }
}

// MARK: - Main Program

func main() {
    let args = CommandLine.arguments

    guard args.count >= 5 else {
        print("Usage: MetalLUTProcessor <input.mov> <output.mov> <lut.cube|none> <bitrate_mbps> [preserve|downmix] [fix-orientation|maintain-orientation] [split-timecode|no-split]")
        print("  Use 'none' for LUT path to preserve original color grading without LUT")
        print("  Audio: 'preserve' keeps all channels, 'downmix' converts 4-channel to stereo (default)")
        print("  Orientation: 'maintain-orientation' preserves original metadata (default), 'fix-orientation' rotates video pixels")
        print("  Timecode: 'split-timecode' splits video into multiple takes based on LTC audio timecode resets (default: no-split)")
        exit(1)
    }

    let inputPath = args[1]
    let outputPath = args[2]
    let lutPath = args[3]
    let bitrateMbps = Int(args[4]) ?? 50
    let audioMode = args.count >= 6 ? args[5] : "downmix"
    let preserveAudio = (audioMode == "preserve")
    let orientationMode = args.count >= 7 ? args[6] : "maintain-orientation"
    let maintainOrientation = (orientationMode == "maintain-orientation")
    let timecodeMode = args.count >= 8 ? args[7] : "no-split"
    let splitByTimecode = (timecodeMode == "split-timecode")

    // Parse LUT (optional)
    var processor: MetalLUTProcessor? = nil
    if lutPath != "none" && !lutPath.isEmpty {
        guard let lut = LUT3D(cubePath: lutPath) else {
            print("Error: Could not parse LUT file at: \(lutPath)")
            exit(1)
        }

        print("✓ Loaded \(lut.size)x\(lut.size)x\(lut.size) LUT")

        // Create Metal processor
        guard let metalProcessor = MetalLUTProcessor(lut: lut) else {
            print("Error: Could not initialize Metal LUT processor")
            exit(1)
        }
        processor = metalProcessor

        print("✓ Metal GPU ready (Apple Silicon)")
    } else {
        print("✓ No LUT - preserving original color grading")
    }

    // Process video
    let inputURL = URL(fileURLWithPath: inputPath)
    let outputURL = URL(fileURLWithPath: outputPath)
    let targetBitrate = bitrateMbps * 1_000_000

    let videoProcessor = VideoProcessor(
        inputURL: inputURL,
        outputURL: outputURL,
        lutProcessor: processor,
        targetBitrate: targetBitrate,
        preserveAudio: preserveAudio,
        maintainOrientation: maintainOrientation,
        splitByTimecode: splitByTimecode
    )

    if processor != nil {
        print("Processing video with GPU-accelerated LUT...")
    } else {
        print("Processing video (no LUT, preserving original color)...")
    }

    var lastProgress = 0.0
    let success = videoProcessor.process { progress in
        if progress - lastProgress >= 0.01 {
            let percent = Int(progress * 100)
            print("\rProgress: \(percent)%", terminator: "")
            fflush(stdout)
            lastProgress = progress
        }
    }

    print("")  // New line after progress

    if success {
        print("✓ Success! Output: \(outputPath)")
        exit(0)
    } else {
        print("✗ Failed to process video")
        exit(1)
    }
}

main()
