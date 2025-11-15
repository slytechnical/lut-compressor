import SwiftUI
import UniformTypeIdentifiers

struct VideoSpec: Identifiable, Hashable {
    let id = UUID()
    let width: Int
    let height: Int
    let fps: Double

    var displayName: String {
        VideoSpec.makeKey(width: width, height: height, fps: fps)
    }

    var key: String {
        displayName
    }

    // Static function to ensure consistent key generation
    static func makeKey(width: Int, height: Int, fps: Double) -> String {
        let resolutionName: String
        if height >= 3968 {
            resolutionName = "6K"
        } else if height >= 2160 {
            resolutionName = "4K"
        } else if height >= 1080 {
            resolutionName = "1080p"
        } else {
            resolutionName = "\(width)×\(height)"
        }

        // Round fps to nearest integer for consistent matching
        let roundedFps = Int(round(fps))
        return "\(resolutionName) \(roundedFps)fps"
    }
}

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
    @State private var inputDirectory: URL? // Track source directory for videos
    @State private var includeSubdirectories = false
    @State private var isDragging = false

    // Track detected video specs and custom bitrates
    @State private var detectedSpecs: [VideoSpec] = []
    @State private var customBitrates: [String: String] = [:] // "6K 24fps" -> bitrate string

    // Persistent settings
    @AppStorage("preserveAudio") private var preserveAudio = false
    @AppStorage("fixOrientation") private var fixOrientation = false
    @AppStorage("splitByTimecode") private var splitByTimecode = false

    // Remember last used directories independently
    @AppStorage("lastVideoDirectory") private var lastVideoDirectory: String = ""
    @AppStorage("lastLUTDirectory") private var lastLUTDirectory: String = ""
    @AppStorage("lastOutputDirectory") private var lastOutputDirectory: String = ""
    @AppStorage("lastSelectedLUT") private var lastSelectedLUT: String = ""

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

                Text("GPU-Accelerated • Apple Silicon")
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
                        HStack {
                            Text("VIDEO FILES")
                                .font(.caption.bold())
                                .foregroundColor(.secondary)

                            Spacer()

                            // Quick action buttons
                            if inputDirectory != nil {
                                Button(action: openInputDirectory) {
                                    HStack(spacing: 4) {
                                        Image(systemName: "folder.badge.gearshape")
                                        Text("Open")
                                    }
                                    .font(.caption)
                                    .foregroundColor(.blue)
                                }
                                .buttonStyle(.plain)

                                Button(action: createCompressedOutputDirectory) {
                                    HStack(spacing: 4) {
                                        Image(systemName: "plus.square.on.square")
                                        Text("Output Here")
                                    }
                                    .font(.caption)
                                    .foregroundColor(.green)
                                }
                                .buttonStyle(.plain)
                            }
                        }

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
                                    Text("Drop videos or folders here")
                                        .font(.headline)
                                    Text("or click to browse")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                } else {
                                    VStack(spacing: 8) {
                                        HStack {
                                            Text("\(selectedVideos.count) file(s) selected")
                                                .font(.headline)
                                                .foregroundColor(.primary)

                                            Spacer()

                                            Button(action: {
                                                selectedVideos = []
                                                inputDirectory = nil
                                                detectedSpecs = []
                                                customBitrates = [:]
                                            }) {
                                                Text("Clear")
                                                    .font(.caption)
                                                    .foregroundColor(.red)
                                            }
                                            .buttonStyle(.plain)
                                        }

                                        ScrollView {
                                            VStack(alignment: .leading, spacing: 4) {
                                                ForEach(selectedVideos, id: \.self) { url in
                                                    Text(url.lastPathComponent)
                                                        .font(.caption)
                                                        .foregroundColor(.secondary)
                                                        .lineLimit(1)
                                                        .frame(maxWidth: .infinity, alignment: .leading)
                                                }
                                            }
                                            .frame(maxWidth: .infinity)
                                        }
                                        .frame(maxHeight: 80)
                                    }
                                }
                            }
                            .padding()
                        }
                        .frame(minHeight: 140)
                        .onDrop(of: [.fileURL], isTargeted: $isDragging) { providers in
                            handleDrop(providers: providers)
                        }
                        .onTapGesture {
                            selectVideos()
                        }
                    }

                    // LUT selection
                    VStack(spacing: 12) {
                        HStack {
                            Text("LUT FILE (OPTIONAL)")
                                .font(.caption.bold())
                                .foregroundColor(.secondary)

                            Spacer()

                            if selectedLUT != nil {
                                Button(action: { selectedLUT = nil }) {
                                    HStack(spacing: 4) {
                                        Image(systemName: "xmark.circle.fill")
                                        Text("Clear")
                                    }
                                    .font(.caption)
                                    .foregroundColor(.red)
                                }
                                .buttonStyle(.plain)

                                Button(action: openLUTDirectory) {
                                    HStack(spacing: 4) {
                                        Image(systemName: "folder.badge.gearshape")
                                        Text("Open")
                                    }
                                    .font(.caption)
                                    .foregroundColor(.blue)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        Button(action: selectLUT) {
                            HStack {
                                Image(systemName: "paintpalette.fill")
                                    .foregroundColor(selectedLUT == nil ? .secondary : .blue)

                                Text(selectedLUT?.lastPathComponent ?? "Choose LUT (.cube) or skip for no LUT")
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
                        HStack {
                            Text("OUTPUT")
                                .font(.caption.bold())
                                .foregroundColor(.secondary)

                            Spacer()

                            if outputDirectory != nil {
                                Button(action: openOutputDirectory) {
                                    HStack(spacing: 4) {
                                        Image(systemName: "folder.badge.gearshape")
                                        Text("Open")
                                    }
                                    .font(.caption)
                                    .foregroundColor(.blue)
                                }
                                .buttonStyle(.plain)
                            }
                        }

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

                        // Dynamic bitrate inputs based on detected video specs
                        if !detectedSpecs.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Bitrate Overrides (Optional)")
                                    .font(.caption)
                                    .foregroundColor(.secondary)

                                ForEach(detectedSpecs) { spec in
                                    HStack {
                                        Text(spec.displayName)
                                            .font(.caption)
                                            .frame(width: 80, alignment: .leading)

                                        TextField("Auto", text: Binding(
                                            get: { customBitrates[spec.key] ?? "" },
                                            set: { customBitrates[spec.key] = $0 }
                                        ))
                                        .textFieldStyle(.roundedBorder)
                                        .frame(width: 60)

                                        Text("Mbps")
                                            .font(.caption)
                                            .foregroundColor(.secondary)

                                        Spacer()
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }

                        Toggle(isOn: $includeSubdirectories) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Include Subdirectories")
                                Text("Scan folders recursively for videos")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }

                        Toggle(isOn: $preserveAudio) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Preserve All Audio Channels")
                                Text("Default: Downmix 4-channel audio to stereo")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }

                        Toggle(isOn: $fixOrientation) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Fix Orientation (Rotate Pixels)")
                                Text("Default: Maintain original orientation metadata")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }

                        Toggle(isOn: $splitByTimecode) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Split into multiple files by looping audio timecode")
                                Text("For musicians: Detects LTC timecode resets and splits into separate take files")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }

                    Divider()
                        .padding(.vertical, 8)

                    // Process button
                    HStack(spacing: 12) {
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

                        if processor.isProcessing {
                            Button(action: {
                                processor.cancelProcessing()
                            }) {
                                HStack {
                                    Image(systemName: "xmark.circle.fill")
                                    Text("Cancel")
                                        .font(.headline)
                                }
                                .frame(width: 120)
                                .padding()
                                .background(Color.red)
                                .foregroundColor(.white)
                                .cornerRadius(12)
                            }
                            .buttonStyle(.plain)
                        }
                    }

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
                                    let textToCopy = processor.hasError
                                        ? (processor.fullErrorLog.isEmpty ? processor.statusMessage : processor.fullErrorLog)
                                        : processor.statusMessage
                                    NSPasteboard.general.setString(textToCopy, forType: .string)
                                }
                                .font(.caption)
                            }

                            Text(processor.statusMessage)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            if processor.hasError {
                                Divider()
                                    .padding(.vertical, 4)

                                DisclosureGroup("Show Full Error Log") {
                                    ScrollView {
                                        Text(processor.fullErrorLog.isEmpty ? "(No detailed log available)" : processor.fullErrorLog)
                                            .font(.system(size: 10, design: .monospaced))
                                            .textSelection(.enabled)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .frame(maxHeight: 200)
                                    .background(Color.black.opacity(0.05))
                                    .cornerRadius(4)
                                }
                                .font(.caption)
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
        .onAppear {
            // Load last selected LUT on startup
            if !lastSelectedLUT.isEmpty, FileManager.default.fileExists(atPath: lastSelectedLUT) {
                selectedLUT = URL(fileURLWithPath: lastSelectedLUT)
            }
        }
    }

    var canProcess: Bool {
        !selectedVideos.isEmpty && outputDirectory != nil
    }

    func handleDrop(providers: [NSItemProvider]) -> Bool {
        var droppedVideos: [URL] = []

        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { url, error in
                if let url = url {
                    var isDirectory: ObjCBool = false
                    if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) {
                        DispatchQueue.main.async {
                            if isDirectory.boolValue {
                                // Dropped a folder - scan for videos
                                let foundVideos = self.findVideoFiles(in: url, includeSubdirectories: self.includeSubdirectories)
                                for videoURL in foundVideos {
                                    if !self.selectedVideos.contains(videoURL) {
                                        self.selectedVideos.append(videoURL)
                                        droppedVideos.append(videoURL)
                                    }
                                }
                                // Track input directory
                                self.inputDirectory = url
                            } else if url.pathExtension.lowercased() == "mov" ||
                                      url.pathExtension.lowercased() == "mp4" ||
                                      url.pathExtension.lowercased() == "mxf" {
                                // Dropped a video file
                                if !self.selectedVideos.contains(url) {
                                    self.selectedVideos.append(url)
                                    droppedVideos.append(url)
                                }
                                // Track parent directory
                                self.inputDirectory = url.deletingLastPathComponent()
                            }

                            // Detect specs after adding videos
                            if !droppedVideos.isEmpty {
                                self.detectVideoSpecs(from: self.selectedVideos)
                            }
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
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
        panel.message = "Select video files or folders to compress"

        // Open at last used video directory
        if !lastVideoDirectory.isEmpty, FileManager.default.fileExists(atPath: lastVideoDirectory) {
            panel.directoryURL = URL(fileURLWithPath: lastVideoDirectory)
        }

        if panel.runModal() == .OK {
            var videoURLs: [URL] = []
            var sourceDirectory: URL?

            for url in panel.urls {
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) {
                    if isDirectory.boolValue {
                        // Scan directory for video files
                        videoURLs.append(contentsOf: findVideoFiles(in: url, includeSubdirectories: includeSubdirectories))
                        // Save this directory for next time
                        lastVideoDirectory = url.path
                        sourceDirectory = url
                    } else {
                        // It's a file - save parent directory
                        videoURLs.append(url)
                        let parentDir = url.deletingLastPathComponent()
                        lastVideoDirectory = parentDir.path
                        sourceDirectory = parentDir
                    }
                }
            }

            selectedVideos = videoURLs
            inputDirectory = sourceDirectory

            // Detect video specs for bitrate inputs
            detectVideoSpecs(from: videoURLs)
        }
    }

    func detectVideoSpecs(from videos: [URL]) {
        Task {
            var specs: [VideoSpec] = []
            var seenKeys = Set<String>()

            for video in videos {
                if let info = getBasicVideoInfo(video) {
                    let spec = VideoSpec(width: info.width, height: info.height, fps: info.fps)
                    if !seenKeys.contains(spec.key) {
                        specs.append(spec)
                        seenKeys.insert(spec.key)
                    }
                }
            }

            await MainActor.run {
                self.detectedSpecs = specs.sorted { $0.displayName < $1.displayName }
            }
        }
    }

    func getBasicVideoInfo(_ videoURL: URL) -> (width: Int, height: Int, fps: Double)? {
        // Try multiple common ffprobe locations
        let possiblePaths = [
            "/opt/homebrew/bin/ffprobe",  // Apple Silicon Homebrew
            "/usr/local/bin/ffprobe",      // Intel Homebrew
            "/usr/bin/ffprobe"             // System location
        ]

        var ffprobePath: String?
        for path in possiblePaths {
            if FileManager.default.fileExists(atPath: path) {
                ffprobePath = path
                break
            }
        }

        guard let ffprobe = ffprobePath else {
            print("Warning: ffprobe not found in common locations")
            return nil
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: ffprobe)
        process.arguments = [
            "-v", "quiet",
            "-print_format", "json",
            "-show_streams",
            "-select_streams", "v:0",
            videoURL.path
        ]

        let pipe = Pipe()
        process.standardOutput = pipe

        do {
            try process.run()
            process.waitUntilExit()

            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let streams = json["streams"] as? [[String: Any]],
               let stream = streams.first {

                let width = stream["width"] as? Int ?? 0
                let height = stream["height"] as? Int ?? 0

                // Parse frame rate
                var fps = 30.0
                if let rFrameRate = stream["r_frame_rate"] as? String {
                    let parts = rFrameRate.split(separator: "/")
                    if parts.count == 2,
                       let num = Double(parts[0]),
                       let den = Double(parts[1]),
                       den > 0 {
                        fps = num / den
                    }
                }

                print("Detected: \(videoURL.lastPathComponent) - \(width)x\(height) @ \(fps)fps")
                return (width, height, fps)
            }
        } catch {
            print("Error getting video info for \(videoURL.lastPathComponent): \(error)")
        }

        return nil
    }

    func findVideoFiles(in directory: URL, includeSubdirectories: Bool = false) -> [URL] {
        let videoExtensions = ["mov", "mp4", "mxf", "MOV", "MP4", "MXF"]
        var videoFiles: [URL] = []

        if includeSubdirectories {
            // Recursive scan
            guard let enumerator = FileManager.default.enumerator(
                at: directory,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else {
                return videoFiles
            }

            for case let fileURL as URL in enumerator {
                if videoExtensions.contains(fileURL.pathExtension) {
                    videoFiles.append(fileURL)
                }
            }
        } else {
            // Only scan direct contents, not subdirectories
            guard let contents = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else {
                return videoFiles
            }

            for fileURL in contents {
                // Only include regular files (not directories) with video extensions
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDirectory),
                   !isDirectory.boolValue,
                   videoExtensions.contains(fileURL.pathExtension) {
                    videoFiles.append(fileURL)
                }
            }
        }

        return videoFiles
    }

    func selectLUT() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType(filenameExtension: "cube")!]
        panel.message = "Select LUT file (.cube)"

        // Open at last used LUT directory
        if !lastLUTDirectory.isEmpty, FileManager.default.fileExists(atPath: lastLUTDirectory) {
            panel.directoryURL = URL(fileURLWithPath: lastLUTDirectory)
        }

        if panel.runModal() == .OK, let url = panel.url {
            selectedLUT = url
            // Save both the LUT file and directory for next time
            lastSelectedLUT = url.path
            lastLUTDirectory = url.deletingLastPathComponent().path
        }
    }

    func selectOutputDirectory() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = "Choose output directory"

        // Open at last used output directory
        if !lastOutputDirectory.isEmpty, FileManager.default.fileExists(atPath: lastOutputDirectory) {
            panel.directoryURL = URL(fileURLWithPath: lastOutputDirectory)
        }

        if panel.runModal() == .OK, let url = panel.url {
            outputDirectory = url
            // Save this directory for next time
            lastOutputDirectory = url.path
        }
    }

    func openInputDirectory() {
        guard let dir = inputDirectory else { return }
        NSWorkspace.shared.open(dir)
    }

    func openLUTDirectory() {
        guard let lut = selectedLUT else { return }
        NSWorkspace.shared.activateFileViewerSelecting([lut])
    }

    func openOutputDirectory() {
        guard let dir = outputDirectory else { return }
        NSWorkspace.shared.open(dir)
    }

    func createCompressedOutputDirectory() {
        guard let inputDir = inputDirectory else { return }

        let compressedDir = inputDir.appendingPathComponent("compressed")

        // Create the directory if it doesn't exist
        do {
            if !FileManager.default.fileExists(atPath: compressedDir.path) {
                try FileManager.default.createDirectory(at: compressedDir, withIntermediateDirectories: true)
            }
            outputDirectory = compressedDir
            lastOutputDirectory = compressedDir.path
        } catch {
            print("Error creating compressed directory: \(error)")
        }
    }

    func startProcessing() {
        guard let output = outputDirectory else { return }

        // Convert custom bitrates from strings to integers
        var bitrateMap: [String: Int] = [:]
        for (key, value) in customBitrates {
            let trimmed = value.trimmingCharacters(in: .whitespaces)

            // Try direct integer conversion first
            if let bitrate = Int(trimmed) {
                bitrateMap[key] = bitrate
            }
            // If that fails, try parsing as float and rounding (handles "70.5" -> 70)
            else if let floatValue = Double(trimmed) {
                bitrateMap[key] = Int(round(floatValue))
            }
        }

        processor.processVideos(
            videos: selectedVideos,
            lut: selectedLUT,  // Can be nil
            outputDirectory: output,
            customBitrates: bitrateMap,
            preserveAudio: preserveAudio,
            fixOrientation: fixOrientation,
            splitByTimecode: splitByTimecode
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
    @Published var fullErrorLog: String = ""

    private var isCancelled = false
    private var currentProcess: Process?

    func cancelProcessing() {
        isCancelled = true

        // Kill the current process if running
        if let process = currentProcess, process.isRunning {
            process.terminate()
        }

        Task { @MainActor in
            statusMessage = "Cancelled by user"
            hasError = true
            isProcessing = false
        }
    }

    func generateUniqueOutputURL(for inputURL: URL, in outputDirectory: URL) -> URL {
        let baseName = inputURL.deletingPathExtension().lastPathComponent
        let ext = inputURL.pathExtension
        var outputURL = outputDirectory.appendingPathComponent("\(baseName)_compressed.\(ext)")

        // If file exists, append increment
        var increment = 1
        while FileManager.default.fileExists(atPath: outputURL.path) {
            outputURL = outputDirectory.appendingPathComponent("\(baseName)_compressed_\(increment).\(ext)")
            increment += 1
        }

        return outputURL
    }

    func processVideos(videos: [URL], lut: URL?, outputDirectory: URL, customBitrates: [String: Int], preserveAudio: Bool = false, fixOrientation: Bool = false, splitByTimecode: Bool = false) {
        isProcessing = true
        hasError = false
        statusMessage = ""
        progress = 0
        isCancelled = false
        currentProcess = nil

        Task {
            for (index, video) in videos.enumerated() {
                // Check for cancellation
                if isCancelled {
                    await MainActor.run {
                        isProcessing = false
                    }
                    return
                }

                await MainActor.run {
                    currentFile = "Processing \(index + 1) of \(videos.count): \(video.lastPathComponent)"
                }

                let outputURL = generateUniqueOutputURL(for: video, in: outputDirectory)

                // Get video info for bitrate calculation
                let bitrate: Int
                if let videoInfo = await getVideoInfo(for: video) {
                    // Create spec key directly from video info using the static function
                    let specKey = VideoSpec.makeKey(width: videoInfo.width, height: videoInfo.height, fps: videoInfo.fps)

                    // Check for custom bitrate for this spec
                    if let custom = customBitrates[specKey] {
                        bitrate = custom
                    } else {
                        bitrate = await calculateBitrate(for: video)
                    }
                } else {
                    bitrate = await calculateBitrate(for: video)
                }

                // Call metal_lut_processor
                // Note: runMetalProcessor will update self.progress during encoding (0-100%)
                let success = await runMetalProcessor(
                    input: video,
                    output: outputURL,
                    lut: lut,
                    bitrate: bitrate,
                    preserveAudio: preserveAudio,
                    fixOrientation: fixOrientation,
                    splitByTimecode: splitByTimecode
                )

                if !success {
                    await MainActor.run {
                        hasError = true
                        // Don't overwrite statusMessage - it was already set in runMetalProcessor
                    }
                    break
                }

                // After each file completes, progress stays at file's completion level
                // (runMetalProcessor sets it to 1.0 when done)
            }

            await MainActor.run {
                isProcessing = false
                if !hasError {
                    statusMessage = "Successfully processed \(videos.count) file(s)"
                }
            }
        }
    }

    func getVideoInfo(for video: URL) async -> (width: Int, height: Int, fps: Double)? {
        return await withCheckedContinuation { continuation in
            // Try multiple common ffprobe locations
            let possiblePaths = [
                "/opt/homebrew/bin/ffprobe",  // Apple Silicon Homebrew
                "/usr/local/bin/ffprobe",      // Intel Homebrew
                "/usr/bin/ffprobe"             // System location
            ]

            var ffprobePath: String?
            for path in possiblePaths {
                if FileManager.default.fileExists(atPath: path) {
                    ffprobePath = path
                    break
                }
            }

            guard let ffprobe = ffprobePath else {
                print("Error: ffprobe not found in VideoProcessorManager")
                continuation.resume(returning: nil)
                return
            }

            let process = Process()
            process.executableURL = URL(fileURLWithPath: ffprobe)
            process.arguments = [
                "-v", "quiet",
                "-print_format", "json",
                "-show_streams",
                "-select_streams", "v:0",
                video.path
            ]

            let pipe = Pipe()
            process.standardOutput = pipe

            do {
                try process.run()
                process.waitUntilExit()

                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let streams = json["streams"] as? [[String: Any]],
                   let stream = streams.first {

                    let width = stream["width"] as? Int ?? 0
                    let height = stream["height"] as? Int ?? 0

                    // Parse frame rate
                    var fps = 30.0
                    if let rFrameRate = stream["r_frame_rate"] as? String {
                        let parts = rFrameRate.split(separator: "/")
                        if parts.count == 2,
                           let num = Double(parts[0]),
                           let den = Double(parts[1]),
                           den > 0 {
                            fps = num / den
                        }
                    }

                    print("VideoProcessorManager getVideoInfo: \(video.lastPathComponent) - \(width)x\(height) @ \(fps)fps")
                    continuation.resume(returning: (width, height, fps))
                    return
                }
            } catch {
                print("Error getting video info: \(error)")
            }

            continuation.resume(returning: nil)
        }
    }

    func calculateBitrate(for video: URL) async -> Int {
        // Simple bitrate calculation - you can make this more sophisticated
        // For now, return a reasonable default
        return 50
    }

    func runMetalProcessor(input: URL, output: URL, lut: URL?, bitrate: Int, preserveAudio: Bool = false, fixOrientation: Bool = false, splitByTimecode: Bool = false) async -> Bool {
        // Get the path to the Metal processor inside the app bundle
        let bundle = Bundle.main
        let processorPath: String

        // Construct path to MacOS directory where executables are stored
        if let executablePath = bundle.executablePath {
            let macosDir = (executablePath as NSString).deletingLastPathComponent
            processorPath = (macosDir as NSString).appendingPathComponent("metal_lut_processor")
            print("✓ Using processor in bundle: \(processorPath)")
        } else {
            // Fallback to current directory (for development)
            processorPath = "./metal_lut_processor"
            print("⚠ Using fallback path: \(processorPath)")
        }

        let lutArg = lut?.path ?? "none"

        let process = Process()
        process.executableURL = URL(fileURLWithPath: processorPath)
        process.arguments = [
            input.path,
            output.path,
            lutArg,
            String(bitrate),
            preserveAudio ? "preserve" : "downmix",
            fixOrientation ? "fix-orientation" : "maintain-orientation",
            splitByTimecode ? "split-timecode" : "no-split"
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
        print("LUT: \(lutArg)")
        print("Bitrate: \(bitrate) Mbps")

        let outputLock = NSLock()
        let errorLock = NSLock()
        var stdoutText = ""
        var stderrText = ""

        do {
            try process.run()

            // Store process reference for cancellation
            await MainActor.run {
                self.currentProcess = process
            }

            // Read output in real-time to capture progress
            let outputHandle = outputPipe.fileHandleForReading
            let errorHandle = errorPipe.fileHandleForReading

            outputHandle.readabilityHandler = { handle in
                let data = handle.availableData
                if data.count > 0, let text = String(data: data, encoding: .utf8) {
                    outputLock.lock()
                    stdoutText += text
                    outputLock.unlock()
                    print(text, terminator: "")

                    // Parse progress lines like "Progress: 42%"
                    if let progressMatch = text.range(of: #"Progress: (\d+)%"#, options: .regularExpression) {
                        let progressStr = text[progressMatch].replacingOccurrences(of: "Progress: ", with: "").replacingOccurrences(of: "%", with: "")
                        if let progressInt = Int(progressStr) {
                            Task { @MainActor in
                                self.progress = Double(progressInt) / 100.0
                            }
                        }
                    }
                }
            }

            errorHandle.readabilityHandler = { handle in
                let data = handle.availableData
                if data.count > 0, let text = String(data: data, encoding: .utf8) {
                    errorLock.lock()
                    stderrText += text
                    errorLock.unlock()
                    print(text, terminator: "")
                }
            }

            process.waitUntilExit()

            // Clear process reference
            await MainActor.run {
                self.currentProcess = nil
            }

            // Clean up handlers
            outputHandle.readabilityHandler = nil
            errorHandle.readabilityHandler = nil

            print("\n--- Process Output ---")
            if !stdoutText.isEmpty {
                print(stdoutText)
            }

            if !stderrText.isEmpty {
                print("\n--- Process Errors ---")
                print(stderrText)
            }

            print("\nExit code: \(process.terminationStatus)")
            print("=== Metal Processor Finished ===\n")

            // Set progress to 100% on successful completion
            if process.terminationStatus == 0 {
                await MainActor.run {
                    self.progress = 1.0
                }
            }

            if process.terminationStatus != 0 {
                let fullLog = """
                === Metal Processor Error ===
                Command: \(processorPath)
                Input: \(input.path)
                Output: \(output.path)
                LUT: \(lutArg)
                Bitrate: \(bitrate) Mbps

                Exit Code: \(process.terminationStatus)

                --- Output ---
                \(stdoutText.isEmpty ? "(empty)" : stdoutText)

                --- Errors ---
                \(stderrText.isEmpty ? "(empty)" : stderrText)
                """

                await MainActor.run {
                    self.fullErrorLog = fullLog
                    self.statusMessage = "Processing failed with exit code \(process.terminationStatus)"
                }
                return false
            }

            return true
        } catch {
            print("❌ Error launching processor: \(error)")

            let fullLog = """
            === Failed to Launch Metal Processor ===
            Command: \(processorPath)
            Input: \(input.path)
            Output: \(output.path)
            LUT: \(lutArg)
            Bitrate: \(bitrate) Mbps

            Error: \(error.localizedDescription)

            Details:
            \(error)
            """

            await MainActor.run {
                self.hasError = true
                self.fullErrorLog = fullLog
                self.statusMessage = "Failed to launch processor: \(error.localizedDescription)"
            }
            return false
        }
    }
}

#Preview {
    ContentView()
}
