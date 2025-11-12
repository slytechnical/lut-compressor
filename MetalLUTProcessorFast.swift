#!/usr/bin/env swift

import Foundation
import AVFoundation
import Metal
import CoreVideo
import VideoToolbox

// MARK: - CUBE LUT Parser

struct LUT3D {
    let size: Int
    let data: [Float]

    init?(cubePath: String) {
        guard let content = try? String(contentsOfFile: cubePath, encoding: .utf8) else {
            print("Error: Could not read CUBE file")
            return nil
        }

        var lutSize = 0
        var lutData: [Float] = []

        let lines = content.components(separatedBy: .newlines)

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                continue
            }

            if trimmed.hasPrefix("LUT_3D_SIZE") {
                let components = trimmed.components(separatedBy: .whitespaces)
                if components.count >= 2, let size = Int(components[1]) {
                    lutSize = size
                }
                continue
            }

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

// MARK: - Metal LUT Processor (OPTIMIZED)

class MetalLUTProcessor {
    let device: MTLDevice
    let commandQueue: MTLCommandQueue
    let pipelineState: MTLComputePipelineState
    let lutTexture: MTLTexture
    private var textureCache: CVMetalTextureCache?

    // Concurrency control
    private let maxInflightBuffers = 3
    private let inflightSemaphore: DispatchSemaphore

    init?(lut: LUT3D) {
        guard let device = MTLCreateSystemDefaultDevice() else {
            print("Error: Metal is not supported")
            return nil
        }
        self.device = device

        guard let commandQueue = device.makeCommandQueue() else {
            print("Error: Could not create command queue")
            return nil
        }
        self.commandQueue = commandQueue

        self.inflightSemaphore = DispatchSemaphore(value: maxInflightBuffers)

        // Compile Metal shader from source
        let metalSource = """
        #include <metal_stdlib>
        using namespace metal;

        kernel void apply3DLUT(
            texture2d<float, access::read> inputTexture [[texture(0)]],
            texture2d<float, access::write> outputTexture [[texture(1)]],
            texture3d<float, access::sample> lutTexture [[texture(2)]],
            uint2 gid [[thread_position_in_grid]]
        ) {
            if (gid.x >= inputTexture.get_width() || gid.y >= inputTexture.get_height()) {
                return;
            }
            float4 inputColor = inputTexture.read(gid);
            constexpr sampler lutSampler(coord::normalized, address::clamp_to_edge, filter::linear);
            float3 lutCoord = inputColor.rgb;
            float4 outputColor = lutTexture.sample(lutSampler, lutCoord);
            outputColor.a = inputColor.a;
            outputTexture.write(outputColor, gid);
        }
        """

        guard let library = try? device.makeLibrary(source: metalSource, options: nil) else {
            print("Error: Could not compile shader")
            return nil
        }

        guard let function = library.makeFunction(name: "apply3DLUT") else {
            print("Error: Could not find shader function")
            return nil
        }

        guard let pipelineState = try? device.makeComputePipelineState(function: function) else {
            print("Error: Could not create pipeline")
            return nil
        }
        self.pipelineState = pipelineState

        // Create 3D LUT texture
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

        // Upload LUT data
        let bytesPerRow = lut.size * 4 * MemoryLayout<Float>.stride
        let bytesPerImage = bytesPerRow * lut.size

        var rgbaData: [Float] = []
        for i in stride(from: 0, to: lut.data.count, by: 3) {
            rgbaData.append(lut.data[i])
            rgbaData.append(lut.data[i + 1])
            rgbaData.append(lut.data[i + 2])
            rgbaData.append(1.0)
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

        // Create texture cache
        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache)
        self.textureCache = cache
    }

    func processPixelBuffer(_ pixelBuffer: CVPixelBuffer, completion: @escaping (CVPixelBuffer?) -> Void) {
        guard let cache = textureCache else {
            completion(nil)
            return
        }

        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)

        // Input texture
        var inputTexture: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault, cache, pixelBuffer, nil,
            .bgra8Unorm, width, height, 0, &inputTexture
        )

        guard let inputTex = inputTexture,
              let inputMetalTexture = CVMetalTextureGetTexture(inputTex) else {
            completion(nil)
            return
        }

        // Output buffer
        var outputPixelBuffer: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]

        CVPixelBufferCreate(kCFAllocatorDefault, width, height,
                           kCVPixelFormatType_32BGRA, attrs as CFDictionary,
                           &outputPixelBuffer)

        guard let outputBuffer = outputPixelBuffer else {
            completion(nil)
            return
        }

        var outputTexture: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault, cache, outputBuffer, nil,
            .bgra8Unorm, width, height, 0, &outputTexture
        )

        guard let outputTex = outputTexture,
              let outputMetalTexture = CVMetalTextureGetTexture(outputTex) else {
            completion(nil)
            return
        }

        // GPU processing - NO WAITING!
        guard let commandBuffer = commandQueue.makeCommandBuffer(),
              let computeEncoder = commandBuffer.makeComputeCommandEncoder() else {
            completion(nil)
            return
        }

        computeEncoder.setComputePipelineState(pipelineState)
        computeEncoder.setTexture(inputMetalTexture, index: 0)
        computeEncoder.setTexture(outputMetalTexture, index: 1)
        computeEncoder.setTexture(lutTexture, index: 2)

        let threadgroupSize = MTLSize(width: 16, height: 16, depth: 1)
        let threadgroups = MTLSize(
            width: (width + 15) / 16,
            height: (height + 15) / 16,
            depth: 1
        )

        computeEncoder.dispatchThreadgroups(threadgroups, threadsPerThreadgroup: threadgroupSize)
        computeEncoder.endEncoding()

        // ASYNC completion - key optimization!
        commandBuffer.addCompletedHandler { _ in
            self.inflightSemaphore.signal()
            completion(outputBuffer)
        }

        inflightSemaphore.wait()
        commandBuffer.commit()
    }
}

// MARK: - Video Processor (OPTIMIZED)

class VideoProcessor {
    let inputURL: URL
    let outputURL: URL
    let lutProcessor: MetalLUTProcessor
    let targetBitrate: Int

    init(inputURL: URL, outputURL: URL, lutProcessor: MetalLUTProcessor, targetBitrate: Int) {
        self.inputURL = inputURL
        self.outputURL = outputURL
        self.lutProcessor = lutProcessor
        self.targetBitrate = targetBitrate
    }

    func process(progressCallback: @escaping (Double) -> Void) -> Bool {
        let asset = AVAsset(url: inputURL)

        guard let videoTrack = asset.tracks(withMediaType: .video).first else {
            print("Error: No video track")
            return false
        }

        let audioTracks = asset.tracks(withMediaType: .audio)

        guard let reader = try? AVAssetReader(asset: asset) else {
            print("Error: Could not create reader")
            return false
        }

        let videoOutputSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]

        let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: videoOutputSettings)
        reader.add(videoOutput)

        var audioOutput: AVAssetReaderTrackOutput?
        if let audioTrack = audioTracks.first {
            audioOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
            reader.add(audioOutput!)
        }

        try? FileManager.default.removeItem(at: outputURL)

        guard let writer = try? AVAssetWriter(url: outputURL, fileType: .mov) else {
            print("Error: Could not create writer")
            return false
        }

        let naturalSize = videoTrack.naturalSize

        // Optimized VideoToolbox settings
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: naturalSize.width,
            AVVideoHeightKey: naturalSize.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: targetBitrate,
                AVVideoExpectedSourceFrameRateKey: videoTrack.nominalFrameRate,
                AVVideoAllowFrameReorderingKey: false  // Faster encoding
            ]
        ]

        let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        writerInput.expectsMediaDataInRealTime = false
        writerInput.performsMultiPassEncodingIfSupported = false  // Single pass = faster

        let pixelBufferAdaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: writerInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(naturalSize.width),
                kCVPixelBufferHeightKey as String: Int(naturalSize.height),
                kCVPixelBufferMetalCompatibilityKey as String: true
            ]
        )

        writer.add(writerInput)

        var audioWriterInput: AVAssetWriterInput?
        if !audioTracks.isEmpty {
            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 256000
            ]
            audioWriterInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            audioWriterInput?.expectsMediaDataInRealTime = false
            writer.add(audioWriterInput!)
        }

        guard reader.startReading(), writer.startWriting() else {
            print("Error: Could not start")
            return false
        }

        writer.startSession(atSourceTime: .zero)

        let duration = asset.duration.seconds
        let fps = videoTrack.nominalFrameRate
        let totalFrames = Int(duration * Double(fps))
        var processedFrames = 0

        let dispatchGroup = DispatchGroup()
        let processingQueue = DispatchQueue(label: "processing", qos: .userInitiated)

        // Process video with PIPELINING
        dispatchGroup.enter()
        writerInput.requestMediaDataWhenReady(on: processingQueue) {
            while writerInput.isReadyForMoreMediaData {
                guard let sampleBuffer = videoOutput.copyNextSampleBuffer() else {
                    writerInput.markAsFinished()
                    dispatchGroup.leave()
                    break
                }

                guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                    continue
                }

                let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                let semaphore = DispatchSemaphore(value: 0)

                // Async GPU processing
                self.lutProcessor.processPixelBuffer(pixelBuffer) { processedBuffer in
                    if let buffer = processedBuffer {
                        pixelBufferAdaptor.append(buffer, withPresentationTime: pts)

                        processedFrames += 1
                        if processedFrames % 24 == 0 {  // Update every second
                            let progress = Double(processedFrames) / Double(totalFrames)
                            progressCallback(min(progress, 1.0))
                        }
                    }
                    semaphore.signal()
                }

                semaphore.wait()
            }
        }

        // Audio processing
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

// MARK: - Main

func main() {
    let args = CommandLine.arguments

    guard args.count >= 5 else {
        print("Usage: <input> <output> <lut> <bitrate_mbps>")
        exit(1)
    }

    let inputPath = args[1]
    let outputPath = args[2]
    let lutPath = args[3]
    let bitrateMbps = Int(args[4]) ?? 50

    guard let lut = LUT3D(cubePath: lutPath) else {
        print("Error: Could not load LUT")
        exit(1)
    }

    print("✓ Loaded \(lut.size)x\(lut.size)x\(lut.size) LUT")

    guard let processor = MetalLUTProcessor(lut: lut) else {
        print("Error: Could not initialize Metal")
        exit(1)
    }

    print("✓ Metal GPU ready")

    let inputURL = URL(fileURLWithPath: inputPath)
    let outputURL = URL(fileURLWithPath: outputPath)

    let videoProcessor = VideoProcessor(
        inputURL: inputURL,
        outputURL: outputURL,
        lutProcessor: processor,
        targetBitrate: bitrateMbps * 1_000_000
    )

    print("Processing with GPU pipeline...")

    var lastProgress = 0.0
    let success = videoProcessor.process { progress in
        if progress - lastProgress >= 0.01 {
            let percent = Int(progress * 100)
            print("\rProgress: \(percent)%", terminator: "")
            fflush(stdout)
            lastProgress = progress
        }
    }

    print("")

    if success {
        print("✓ Success! Output: \(outputPath)")
        exit(0)
    } else {
        print("✗ Failed")
        exit(1)
    }
}

main()
