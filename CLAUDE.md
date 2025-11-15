# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

This is a video compression tool that applies 3D LUTs (optional) and compresses to H.265 using hardware acceleration on Apple Silicon Macs. The project offers two implementations plus a native Mac app:

1. **CPU-based** (`compress.py`) - Uses ffmpeg with VideoToolbox encoding, CPU-based LUT processing
2. **GPU-accelerated** (`compress_gpu.py`) - Uses custom Metal shaders for LUT processing + VideoToolbox encoding
3. **Mac App** (`LUT Compressor.app`) - SwiftUI interface wrapping the GPU processor

**Audio Handling:**
- Default: Downmixes 4-channel audio to stereo (extracts first 2 channels)
- Optional: Preserves all original audio channels with `--preserve-audio` flag

**Orientation Handling:**
- Default: Maintains original video orientation metadata (sideways videos stay sideways with rotation metadata)
- Optional: Physically rotates video pixels with `--fix-orientation` flag (for universal player compatibility)

**Timecode-Based Video Splitting:**
- Detects LTC (Linear Timecode) embedded in audio tracks
- Automatically splits video into multiple takes when timecode loops/resets
- Use case: Musicians recording multiple instrument takes in one continuous video with DAW timecode
- Enabled with `--split-by-timecode` flag (Python) or checkbox (Mac app)
- Fallback to single file if no timecode or no resets detected
- Supports left/right channel fallback for timecode audio

## Architecture

### Two-Layer Processing Pipeline

**compress.py (CPU-based):**
```
Video Input → ffmpeg (lut3d filter on CPU) → VideoToolbox H.265 Encoder → Output
```

**compress_gpu.py (GPU-accelerated):**
```
Video Input → Metal LUT Processor (Swift/Metal) → VideoToolbox H.265 Encoder → Output
                      ↓
              GPU compute shader applies tetrahedral interpolation
```

### Key Components

1. **Python Scripts** (`compress.py`, `compress_gpu.py`)
   - Batch processing orchestration
   - Video metadata extraction via ffprobe
   - Dynamic bitrate calculation based on resolution and frame rate
   - Progress bar visualization
   - Multi-tier fallback strategy for encoding failures

2. **Metal Shader** (`LUTShader.metal`)
   - Two kernel implementations:
     - `apply3DLUT`: Hardware trilinear interpolation (fast)
     - `apply3DLUT_Tetrahedral`: Software tetrahedral interpolation (accurate)
   - Processes thousands of pixels in parallel across all GPU cores

3. **Swift Processor** (`MetalLUTProcessor.swift`, `MetalLUTProcessorFast.swift`)
   - CUBE LUT parser
   - LTC (Linear Timecode) decoder for audio-based timecode detection
   - Metal GPU initialization and texture management
   - AVFoundation video decode/encode integration
   - VideoToolbox H.265 hardware encoding configuration
   - Multi-take splitting based on timecode resets

4. **Mac App** (`LUTCompressorApp.swift`)
   - Native SwiftUI interface with drag-and-drop
   - File and folder selection with subdirectory scanning toggle
   - Per-resolution/framerate custom bitrate inputs
   - LUT optional with "Clear" button
   - Directory memory (remembers last used locations independently)
   - Cancel button to stop processing mid-batch
   - Real-time progress monitoring
   - Verbose error logging to Console.app

## Common Development Commands

### Building the GPU Processor

```bash
# Compile Metal shaders + Swift executable
./build.sh

# Output: ./metal_lut_processor and ./default.metallib
```

### Building the Mac App

```bash
# Compile standalone Mac application
./build_app.sh

# Output: LUT Compressor.app/
```

### Running Compression

```bash
# CPU-based (works immediately, no build required)
python3 compress.py

# GPU-accelerated (requires building first)
python3 compress_gpu.py

# GPU with custom options
python3 compress_gpu.py --lut "Custom.cube" --bitrate 30 --input ~/Videos/raw

# GPU without LUT (preserves original color grading)
python3 compress_gpu.py --lut none

# GPU with audio and orientation options
python3 compress_gpu.py --preserve-audio --fix-orientation

# GPU with timecode-based splitting (for musicians)
python3 compress_gpu.py --split-by-timecode

# Combine all options
python3 compress_gpu.py --lut "Custom.cube" --preserve-audio --split-by-timecode

# Direct Metal processor invocation
./metal_lut_processor input.MOV output.MOV "your-lut.cube" 51 downmix maintain-orientation no-split

# Without LUT
./metal_lut_processor input.MOV output.MOV none 51

# With all options including timecode splitting
./metal_lut_processor input.MOV output.MOV "Custom.cube" 51 preserve fix-orientation split-timecode
```

### Testing and Validation

```bash
# Check video metadata
ffprobe -v quiet -print_format json -show_format -show_streams input.MOV

# Verify VideoToolbox support
ffmpeg -encoders 2>/dev/null | grep hevc_videotoolbox

# Verify Metal shader compilation
xcrun -sdk macosx metal -c LUTShader.metal -o test.air
rm test.air

# Check Metal support on system
system_profiler SPDisplaysDataType | grep Metal

# Monitor Media Engine usage during encoding
sudo powermetrics --samplers gpu_power -i 1000 -n 1
```

## Bitrate Calculation Algorithm

The project uses a bits-per-pixel (bpp) methodology tuned for H.265/HEVC efficiency:

- **1080p**: 0.13 bpp
- **4K**: 0.11 bpp
- **6K Open Gate**: 0.09 bpp
- **Higher**: 0.08 bpp

Formula: `bitrate = width × height × fps × bpp`

Bounded: min 5 Mbps, max 150 Mbps

## Audio Handling Options

**Default behavior (downmix to stereo):**
Some cameras (like Panasonic S5 IIx) record 4 mono audio streams in quadraphonic format, often with content only in the first 2 channels. By default, the tools:

1. Detect 4-channel audio configuration
2. Map first 2 audio streams (`-map 0:a:0 -map 0:a:1`)
3. Convert to stereo (`-ac 2`)
4. Encode as AAC at 256kbps

**Preserve all channels (`--preserve-audio`):**
For cameras with true multichannel audio or to preserve all tracks, use the `--preserve-audio` flag to keep all original audio channels.

## Orientation Handling

**Default behavior (maintain orientation metadata):**
Videos recorded in portrait or with rotation metadata preserve their original orientation metadata. Sideways videos will have dimensions like 5952×3968 with rotation=90 metadata, allowing players that respect rotation metadata to display them correctly.

**Fix orientation (`--fix-orientation`):**
Physically rotates video pixels during processing using AVFoundation video composition. A 90° rotated video becomes 3968×5952 with no rotation metadata, ensuring correct display in all players regardless of metadata support. Slightly slower due to pixel rotation.

## Multi-Tier Encoding Fallback Strategy

The `compress.py` script implements a 3-tier fallback to ensure maximum compatibility:

1. **Primary**: `hevc_videotoolbox` with `-allow_sw 0` (hardware-only)
2. **Fallback 1**: `hevc_videotoolbox` without `-allow_sw 0` (allows software assist)
3. **Fallback 2**: `libx265` pure software encoding with same bitrate targets

This ensures processing completes even if VideoToolbox hardware acceleration is unavailable.

## VideoToolbox Quality vs Bitrate

VideoToolbox encoding uses **quality-based rate control** (`-q:v`) rather than strict bitrate targeting:

- Scale: 0-100 (lower = better quality, larger files)
- Default: 65 (good balance)
- High quality: 50-60
- Smaller files: 70-80

The calculated bitrate is informational and guides quality selection, but VideoToolbox uses variable bitrate (VBR) encoding.

## Metal Shader Details

**Tetrahedral Interpolation:**
The custom Metal shader implements tetrahedral interpolation, which divides each LUT cube into 6 tetrahedra. This provides more accurate color mapping than hardware trilinear interpolation by:

1. Determining which tetrahedron contains the input color
2. Using only 4 LUT points (corners of that tetrahedron) instead of 8
3. Performing barycentric interpolation within the tetrahedron

This is the same algorithm used by professional tools like DaVinci Resolve.

## Timecode-Based Video Splitting

The tool includes a sophisticated LTC (Linear Timecode) decoder for automatically splitting videos into multiple takes based on audio timecode.

**Use Case:**
Musicians recording multiple takes of instrument performances in a single continuous video session. A DAW (e.g., Ableton Live) plays looping timecode audio into the camera's audio input. When the DAW loop restarts, the timecode resets to an earlier value, marking the boundary between takes.

**How It Works:**
1. **LTC Decoding**: Custom Swift implementation decodes biphase mark coded LTC from audio waveform
2. **Timecode Extraction**: Parses hours, minutes, seconds, and frames from 80-bit LTC frames
3. **Reset Detection**: Monitors timecode continuity; detects when current timecode < previous timecode
4. **Multi-File Output**: Splits video at reset points into separate files: `filename_take1.mov`, `filename_take2.mov`, etc.
5. **Channel Fallback**: Tries left audio channel first, falls back to right if no LTC detected

**Technical Details:**
- Supports standard LTC frame rates (24, 25, 30 fps) with auto-detection
- Uses AVMutableComposition for clean time-range based splitting
- Each take receives the same LUT application and H.265 encoding as single-file mode
- Pre-scans audio in first pass to identify all split points before video processing
- Zero-crossing detection with biphase mark decoding
- Validates sync word (0xBFFC) for frame integrity

**Edge Cases Handled:**
- **No timecode**: Processes as single file, displays warning
- **Silence before timecode**: First detected timecode establishes baseline
- **Single take**: Outputs `filename_take1_compressed.mov` (always includes take number when splitting enabled)
- **Corrupt timecode**: Skips invalid frames, continues seeking valid LTC
- **Mixed channels**: Handles timecode on either left or right channel

**File Naming:**
- Split mode: `PANA3653_take1.mov`, `PANA3653_take2.mov`, etc.
- Single file fallback: `PANA3653_take1_compressed.mov`

## Project Structure Rationale

- `input/` - Source video directory (user-managed)
- `output/` - Compressed video output (auto-created)
- User-provided `.cube` LUT file (optional - can use `--lut none` to skip)
- `default.metallib` - Compiled Metal shaders (generated by build)
- `metal_lut_processor` - Compiled Swift/Metal binary (generated by build)
- `LUT Compressor.app` - Mac application bundle (generated by build_app.sh)

The Metal shader library (`default.metallib`) must be in the same directory as the Swift executable for runtime loading.

## Mac App Features

The native Mac app provides a graphical interface with advanced features:

- **Directory Selection**: Choose input/output directories, not just individual files
- **Folder Drag & Drop**: Drag entire folders onto the app
- **Subdirectory Toggle**: Optionally scan subdirectories within selected folders (default: off)
- **Per-Resolution Bitrates**: Automatically detects video specs (e.g., "6K 24fps", "4K 60fps") and provides separate bitrate inputs for each
- **Optional LUT**: Clear button to remove LUT selection and process without color grading
- **Directory Memory**: Remembers last used locations independently for input, LUT, and output
- **Cancel Button**: Stop processing mid-batch
- **Timecode Splitting**: Checkbox to enable automatic splitting by LTC timecode resets
- **Settings Persistence**: Audio, orientation, and timecode splitting preferences are remembered across sessions

## Performance Characteristics

**compress.py (CPU-based):**
- 6K 24fps: ~1-2x realtime
- High CPU usage (200-400%) due to LUT processing
- VideoToolbox still handles H.265 encoding on Media Engine

**compress_gpu.py (GPU-accelerated):**
- 6K 24fps: ~5-10x realtime
- Low CPU usage (<50%)
- Full GPU pipeline (decode → LUT → encode)
- 5-10x faster than CPU version for LUT processing

## Troubleshooting Integration

The project includes comprehensive troubleshooting documentation in `TROUBLESHOOTING.md` covering:

- Console.app logging for Mac app debugging
- Common error codes and their solutions
- Component isolation testing procedures
- System verification commands

When debugging, always check Console.app first by searching for "LUT Compressor" - all detailed error output is logged there.

## Dependencies

**Required:**
- macOS with Apple Silicon (M1/M2/M3/M4)
- Python 3 (pre-installed on macOS)
- ffmpeg with VideoToolbox support (`brew install ffmpeg`)

**Optional (for GPU acceleration):**
- Xcode Command Line Tools (for building Metal processor)

**Testing dependency availability:**
```bash
# Check ffmpeg
which ffmpeg && ffmpeg -version

# Check VideoToolbox codec
ffmpeg -encoders 2>/dev/null | grep hevc_videotoolbox

# Check Swift compiler (for building)
xcrun swift --version

# Check Metal compiler (for building)
xcrun metal --version
```

## File Naming Convention

**Standard compression:**
- Pattern: `{original_stem}_compressed{original_extension}`
- Example: `PANA3653.MOV` → `PANA3653_compressed.MOV`

**Timecode splitting enabled:**
- Pattern: `{original_stem}_take{N}{original_extension}`
- Example: `PANA3653.MOV` → `PANA3653_take1.MOV`, `PANA3653_take2.MOV`, `PANA3653_take3.MOV`
- Single take (no resets): `PANA3653_take1_compressed.MOV`

The GPU version (`compress_gpu.py`) implements collision handling by appending incremental numbers if output files already exist: `_compressed_1.MOV`, `_compressed_2.MOV`, etc.
