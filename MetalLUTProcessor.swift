#!/usr/bin/env swift

import Foundation
import AVFoundation
import Metal
import CoreVideo
import VideoToolbox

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

    init(inputURL: URL, outputURL: URL, lutProcessor: MetalLUTProcessor?, targetBitrate: Int, preserveAudio: Bool = false, maintainOrientation: Bool = true) {
        self.inputURL = inputURL
        self.outputURL = outputURL
        self.lutProcessor = lutProcessor
        self.targetBitrate = targetBitrate
        self.preserveAudio = preserveAudio
        self.maintainOrientation = maintainOrientation
    }

    func process(progressCallback: @escaping (Double) -> Void) -> Bool {
        let asset = AVAsset(url: inputURL)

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
                instruction.timeRange = CMTimeRange(start: .zero, duration: asset.duration)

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

        let duration = asset.duration.seconds
        var processedFrames = 0
        let totalFrames = Int(duration * Double(videoTrack.nominalFrameRate))

        let dispatchGroup = DispatchGroup()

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

                let presentationTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                pixelBufferAdaptor.append(bufferToWrite, withPresentationTime: presentationTime)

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
                    audioInput.append(sampleBuffer)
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
        print("Usage: MetalLUTProcessor <input.mov> <output.mov> <lut.cube|none> <bitrate_mbps> [preserve|downmix] [fix-orientation|maintain-orientation]")
        print("  Use 'none' for LUT path to preserve original color grading without LUT")
        print("  Audio: 'preserve' keeps all channels, 'downmix' converts 4-channel to stereo (default)")
        print("  Orientation: 'maintain-orientation' preserves original metadata (default), 'fix-orientation' rotates video pixels")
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
        maintainOrientation: maintainOrientation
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
