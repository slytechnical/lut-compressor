# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

This is a video compression tool for Panasonic S5 IIx footage that applies 3D LUTs and compresses to H.265 using hardware acceleration on Apple Silicon Macs. The project offers two implementations:

1. **CPU-based** (`compress.py`) - Uses ffmpeg with VideoToolbox encoding, CPU-based LUT processing
2. **GPU-accelerated** (`compress_gpu.py`) - Uses custom Metal shaders for LUT processing + VideoToolbox encoding

Both versions preserve the Panasonic S5 IIx's unique 4-channel audio configuration by extracting only the first 2 channels (where actual audio typically exists) and discarding the silent channels 3-4.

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
   - Metal GPU initialization and texture management
   - AVFoundation video decode/encode integration
   - VideoToolbox H.265 hardware encoding configuration

4. **Mac App** (`LUTCompressorApp.swift`)
   - Native SwiftUI interface
   - File picker integration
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

# Direct Metal processor invocation
./metal_lut_processor input.MOV output.MOV "Sunset Hour.cube" 51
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

## S5 IIx Audio Handling

The Panasonic S5 IIx records 4 mono audio streams in quadraphonic format. The script detects this pattern and:

1. Maps first 2 audio streams (`-map 0:a:0 -map 0:a:1`)
2. Converts to stereo (`-ac 2`)
3. Encodes as AAC at 256kbps
4. Discards empty channels 3-4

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

## Project Structure Rationale

- `input/` - Source video directory (user-managed)
- `output/` - Compressed video output (auto-created)
- `Sunset Hour.cube` - Default LUT (must be in root, required)
- `default.metallib` - Compiled Metal shaders (generated by build)
- `metal_lut_processor` - Compiled Swift/Metal binary (generated by build)

The Metal shader library (`default.metallib`) must be in the same directory as the Swift executable for runtime loading.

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

Compressed output files use the pattern: `{original_stem}_compressed{original_extension}`

Example: `PANA3653.MOV` → `PANA3653_compressed.MOV`

The GPU version (`compress_gpu.py`) implements collision handling by appending incremental numbers if output files already exist: `_compressed_1.MOV`, `_compressed_2.MOV`, etc.
