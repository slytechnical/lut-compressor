import SwiftUI
import UniformTypeIdentifiers

@main
struct LUTCompressorApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
    }
}

struct ContentView: View {
    @StateObject private var processor = VideoProcessorManager()
    @State private var selectedLUT: URL?
    @State private var selectedVideos: [URL] = []
    @State private var outputDirectory: URL?
    @State private var customBitrate: String = ""
    @State private var useCustomBitrate = false
    @State private var isDragging = false

    var body: some View {
        VStack(spacing: 0) {
            // Header
            VStack(spacing: 8) {
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(.linearGradient(
                        colors: [.blue, .purple],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))

                Text("LUT Video Compressor")
                    .font(.title2.bold())

                Text("GPU-Accelerated • M4 Optimized")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .padding(.top, 30)
            .padding(.bottom, 20)

            Divider()

            // Main content
            ScrollView {
                VStack(spacing: 20) {
                    // Video drop zone
                    VStack(spacing: 12) {
                        Text("VIDEO FILES")
                            .font(.caption.bold())
                            .foregroundColor(.secondary)

                        ZStack {
                            RoundedRectangle(cornerRadius: 12)
                                .fill(isDragging ? Color.blue.opacity(0.1) : Color.gray.opacity(0.05))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .strokeBorder(
                                            isDragging ? Color.blue : Color.gray.opacity(0.3),
                                            style: StrokeStyle(lineWidth: 2, dash: [8])
                                        )
                                )

                            VStack(spacing: 12) {
                                Image(systemName: selectedVideos.isEmpty ? "video.badge.plus" : "checkmark.circle.fill")
                                    .font(.system(size: 40))
                                    .foregroundColor(selectedVideos.isEmpty ? .secondary : .green)

                                if selectedVideos.isEmpty {
                                    Text("Drop video files here")
                                        .font(.headline)
                                    Text("or click to browse")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                } else {
                                    Text("\(selectedVideos.count) file(s) selected")
                                        .font(.headline)
                                        .foregroundColor(.primary)

                                    ForEach(selectedVideos, id: \.self) { url in
                                        Text(url.lastPathComponent)
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            .padding()
                        }
                        .frame(height: 140)
                        .onDrop(of: [.fileURL], isTargeted: $isDragging) { providers in
                            handleDrop(providers: providers)
                        }
                        .onTapGesture {
                            selectVideos()
                        }
                    }

                    // LUT selection
                    VStack(spacing: 12) {
                        Text("LUT FILE")
                            .font(.caption.bold())
                            .foregroundColor(.secondary)

                        Button(action: selectLUT) {
                            HStack {
                                Image(systemName: "paintpalette.fill")
                                    .foregroundColor(selectedLUT == nil ? .secondary : .blue)

                                Text(selectedLUT?.lastPathComponent ?? "Choose LUT (.cube)")
                                    .lineLimit(1)

                                Spacer()

                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            .padding()
                            .background(Color.gray.opacity(0.05))
                            .cornerRadius(8)
                        }
                        .buttonStyle(.plain)
                    }

                    // Output directory
                    VStack(spacing: 12) {
                        Text("OUTPUT")
                            .font(.caption.bold())
                            .foregroundColor(.secondary)

                        Button(action: selectOutputDirectory) {
                            HStack {
                                Image(systemName: "folder.fill")
                                    .foregroundColor(outputDirectory == nil ? .secondary : .blue)

                                Text(outputDirectory?.lastPathComponent ?? "Choose Output Folder")
                                    .lineLimit(1)

                                Spacer()

                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            .padding()
                            .background(Color.gray.opacity(0.05))
                            .cornerRadius(8)
                        }
                        .buttonStyle(.plain)
                    }

                    // Settings
                    VStack(spacing: 12) {
                        Text("SETTINGS")
                            .font(.caption.bold())
                            .foregroundColor(.secondary)

                        Toggle(isOn: $useCustomBitrate) {
                            Text("Custom Bitrate")
                        }

                        if useCustomBitrate {
                            HStack {
                                TextField("Bitrate", text: $customBitrate)
                                    .textFieldStyle(.roundedBorder)
                                Text("Mbps")
                                    .foregroundColor(.secondary)
                            }
                        }
                    }

                    Divider()
                        .padding(.vertical, 8)

                    // Process button
                    Button(action: startProcessing) {
                        HStack {
                            if processor.isProcessing {
                                ProgressView()
                                    .scaleEffect(0.8)
                                    .frame(width: 16, height: 16)
                            } else {
                                Image(systemName: "bolt.fill")
                            }

                            Text(processor.isProcessing ? "Processing..." : "Compress Videos")
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(canProcess ? Color.blue : Color.gray.opacity(0.3))
                        .foregroundColor(.white)
                        .cornerRadius(12)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canProcess || processor.isProcessing)

                    // Progress
                    if processor.isProcessing {
                        VStack(spacing: 12) {
                            ProgressView(value: processor.progress)
                                .progressViewStyle(.linear)

                            HStack {
                                Text(processor.currentFile)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Spacer()
                                Text("\(Int(processor.progress * 100))%")
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(.secondary)
                            }
                        }
                    }

                    // Status message
                    if !processor.statusMessage.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Image(systemName: processor.hasError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                    .foregroundColor(processor.hasError ? .orange : .green)

                                Text(processor.hasError ? "Error" : "Success")
                                    .font(.caption.bold())
                                    .foregroundColor(.secondary)

                                Spacer()

                                Button("Copy") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(processor.statusMessage, forType: .string)
                                }
                                .font(.caption)
                            }

                            Text(processor.statusMessage)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            if processor.hasError {
                                Text("💡 Tip: Open Console.app to see full output")
                                    .font(.caption2)
                                    .foregroundColor(.secondary.opacity(0.7))
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(processor.hasError ? Color.orange.opacity(0.1) : Color.green.opacity(0.1))
                        .cornerRadius(8)
                    }
                }
                .padding(24)
            }
        }
        .frame(width: 480)
        .background(Color(NSColor.windowBackgroundColor))
    }

    var canProcess: Bool {
        !selectedVideos.isEmpty && selectedLUT != nil && outputDirectory != nil
    }

    func handleDrop(providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { url, error in
                if let url = url, url.pathExtension.lowercased() == "mov" ||
                   url.pathExtension.lowercased() == "mp4" ||
                   url.pathExtension.lowercased() == "mxf" {
                    DispatchQueue.main.async {
                        if !selectedVideos.contains(url) {
                            selectedVideos.append(url)
                        }
                    }
                }
            }
        }

        return true
    }

    func selectVideos() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
        panel.message = "Select video files to compress"

        if panel.runModal() == .OK {
            selectedVideos = panel.urls
        }
    }

    func selectLUT() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType(filenameExtension: "cube")!]
        panel.message = "Select LUT file (.cube)"

        if panel.runModal() == .OK {
            selectedLUT = panel.url
        }
    }

    func selectOutputDirectory() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = "Choose output directory"

        if panel.runModal() == .OK {
            outputDirectory = panel.url
        }
    }

    func startProcessing() {
        guard let lut = selectedLUT,
              let output = outputDirectory else { return }

        let bitrate = useCustomBitrate ? Int(customBitrate) : nil

        processor.processVideos(
            videos: selectedVideos,
            lut: lut,
            outputDirectory: output,
            customBitrate: bitrate
        )
    }
}

// MARK: - Video Processor Manager

class VideoProcessorManager: ObservableObject {
    @Published var isProcessing = false
    @Published var progress: Double = 0
    @Published var currentFile: String = ""
    @Published var statusMessage: String = ""
    @Published var hasError: Bool = false

    func processVideos(videos: [URL], lut: URL, outputDirectory: URL, customBitrate: Int?) {
        isProcessing = true
        hasError = false
        statusMessage = ""

        Task {
            for (index, video) in videos.enumerated() {
                await MainActor.run {
                    currentFile = "Processing \(index + 1) of \(videos.count): \(video.lastPathComponent)"
                }

                let outputURL = outputDirectory.appendingPathComponent(
                    video.deletingPathExtension().lastPathComponent + "_compressed." + video.pathExtension
                )

                // Get video info for bitrate calculation
                let bitrate: Int
                if let custom = customBitrate {
                    bitrate = custom
                } else {
                    bitrate = await calculateBitrate(for: video)
                }

                // Call metal_lut_processor
                let success = await runMetalProcessor(
                    input: video,
                    output: outputURL,
                    lut: lut,
                    bitrate: bitrate
                )

                if !success {
                    await MainActor.run {
                        hasError = true
                        statusMessage = "Failed to process \(video.lastPathComponent)"
                    }
                    break
                }

                await MainActor.run {
                    progress = Double(index + 1) / Double(videos.count)
                }
            }

            await MainActor.run {
                isProcessing = false
                if !hasError {
                    statusMessage = "Successfully processed \(videos.count) file(s)"
                }
            }
        }
    }

    func calculateBitrate(for video: URL) async -> Int {
        // Simple bitrate calculation - you can make this more sophisticated
        // For now, return a reasonable default
        return 50
    }

    func runMetalProcessor(input: URL, output: URL, lut: URL, bitrate: Int) async -> Bool {
        // Get the path to the Metal processor inside the app bundle
        let bundle = Bundle.main
        let processorPath: String

        if let bundlePath = bundle.path(forResource: "metal_lut_processor", ofType: nil) {
            processorPath = bundlePath
            print("✓ Found processor in bundle: \(processorPath)")
        } else {
            // Fallback to current directory
            processorPath = "./metal_lut_processor"
            print("⚠ Using fallback path: \(processorPath)")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: processorPath)
        process.arguments = [
            input.path,
            output.path,
            lut.path,
            String(bitrate)
        ]

        // Capture stdout and stderr
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        print("\n=== Starting Metal Processor ===")
        print("Command: \(processorPath)")
        print("Input: \(input.path)")
        print("Output: \(output.path)")
        print("LUT: \(lut.path)")
        print("Bitrate: \(bitrate) Mbps")

        do {
            try process.run()

            // Read output in background
            let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
            let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()

            process.waitUntilExit()

            let output = String(data: outputData, encoding: .utf8) ?? ""
            let errorOutput = String(data: errorData, encoding: .utf8) ?? ""

            print("\n--- Process Output ---")
            if !output.isEmpty {
                print(output)
            }

            if !errorOutput.isEmpty {
                print("\n--- Process Errors ---")
                print(errorOutput)
            }

            print("\nExit code: \(process.terminationStatus)")
            print("=== Metal Processor Finished ===\n")

            if process.terminationStatus != 0 {
                await MainActor.run {
                    self.statusMessage = "Error: Exit code \(process.terminationStatus). Check Console.app for details."
                    if !errorOutput.isEmpty {
                        self.statusMessage += "\n\(errorOutput.prefix(200))"
                    }
                }
                return false
            }

            return true
        } catch {
            print("❌ Error launching processor: \(error)")
            await MainActor.run {
                self.statusMessage = "Failed to launch processor: \(error.localizedDescription)"
            }
            return false
        }
    }
}

#Preview {
    ContentView()
}
