# Panasonic S5 IIx Video Compression Tool

A Python script for batch compressing Panasonic S5 IIx footage with LUT application and hardware-accelerated H.265 encoding on Apple Silicon (M1/M2/M3/M4).

## Features

- ✅ **Hardware-accelerated H.265 encoding** using Apple's VideoToolbox Media Engine
- ✅ **Dynamic bitrate calculation** based on resolution and frame rate
- ✅ **LUT application** - Sunset Hour LUT baked into output
- ✅ **Smart audio handling** - Converts S5 IIx's 4-channel audio to stereo (first 2 channels)
- ✅ **Batch processing** with progress bars for both per-file and overall progress
- ✅ **Multiple format support** - MOV, MP4, MXF
- ✅ **Preserves originals** - Compressed files go to separate output directory

## Requirements

- **macOS** with Apple Silicon (M1/M2/M3/M4 recommended for hardware acceleration)
- **Python 3** (pre-installed on macOS)
- **ffmpeg** with VideoToolbox support

### Installing ffmpeg

```bash
brew install ffmpeg
```

Or verify your existing installation has VideoToolbox:
```bash
ffmpeg -encoders 2>/dev/null | grep hevc_videotoolbox
```

## Project Structure

```
proxytest/
├── compress.py           # Main compression script
├── Sunset Hour.cube      # LUT file (must be in root directory)
├── input/                # Place your video files here
│   ├── PANA3653.MOV
│   ├── PANA3654.MOV
│   └── ...
├── output/               # Compressed files output here (auto-created)
│   ├── PANA3653_compressed.MOV
│   └── ...
└── README.md            # This file
```

## Setup

1. **Clone or download** this project
2. **Add your LUT file** to the root directory (default: `Sunset Hour.cube`)
3. **Create input directory** and add video files:
   ```bash
   mkdir input
   # Copy your S5 IIx footage into ./input/
   ```

## Usage

### Basic Usage

```bash
python3 compress.py
```

That's it! The script will:
1. Find all video files in `./input/`
2. Process each file with the LUT
3. Compress to H.265 using M4 Media Engine
4. Save to `./output/` with `_compressed` suffix

### Example Output

```
============================================================
Panasonic S5 IIx Video Compression with LUT
============================================================

LUT file: Sunset Hour.cube
Input directory: input
Output directory: output

Found 1 video file(s)

============================================================
File 1 of 1: PANA3653.MOV
============================================================
  Resolution: 5952x3968
  Codec: hevc
  Frame Rate: 24000/1001 (23.98 fps)
  Duration: 107.6s
  Color Space: bt709
  Audio: 4 stream(s), 4 channel(s) total
  Target Bitrate: 51.0 Mbps

  Encoding with H.265 using M4 Media Engine (VideoToolbox)...
  Note: LUT application uses CPU, encoding uses GPU hardware

Encoding Progress: |████████████████████████████████████████| 100.0% 100%

  [SUCCESS] Output: PANA3653_compressed.MOV
  Original size: 6890.2 MB
  Compressed size: 689.4 MB
  Space saved: 90.0%

Overall Progress: |████████████████████████████████████████| 100.0% Complete!

============================================================
PROCESSING COMPLETE
============================================================
Successfully processed: 1
Failed: 0

Compressed files are in: output
Original files are preserved - you can delete them manually
============================================================
```

## How It Works

### Resolution-Aware Bitrate Calculation

The script automatically calculates optimal bitrate based on your footage:

| Resolution | Frame Rate | Approx. Bitrate |
|------------|------------|-----------------|
| 1080p      | 24fps      | ~6.5 Mbps       |
| 1080p      | 60fps      | ~16 Mbps        |
| 1080p      | 120fps     | ~32 Mbps        |
| 4K         | 24fps      | ~22 Mbps        |
| 4K         | 60fps      | ~54 Mbps        |
| 6K Open Gate | 24fps    | ~51 Mbps        |
| 6K Open Gate | 30fps    | ~64 Mbps        |

### Audio Processing

The Panasonic S5 IIx records 4 mono audio streams (quadraphonic):
- **Channels 1-2**: Active audio (built-in mics or 3.5mm input)
- **Channels 3-4**: Typically silent (unless using XLR adapter)

**What the script does:**
- Detects 4-channel S5 IIx audio
- Extracts first 2 channels
- Converts to stereo AAC at 256kbps
- Discards empty channels 3-4

### Hardware Acceleration

**Important:** The CPU usage you see during encoding is **normal and expected**.

- **LUT color grading** = CPU processing (no GPU acceleration available in ffmpeg)
- **H.265 encoding** = M4 Media Engine (dedicated hardware, not GPU cores)

Activity Monitor won't show this as "GPU" usage because the Media Engine is separate from GPU shader cores. Your M4's video encoder is being fully utilized even though it doesn't appear in GPU metrics.

To verify Media Engine usage:
```bash
sudo powermetrics --samplers gpu_power -i 1000 -n 1
```
Look for "Video Encoder" utilization while encoding.

### Encoding Strategy

1. **Primary method**: VideoToolbox hardware encoding with quality-based rate control (`-q:v 65`)
2. **Fallback 1**: VideoToolbox with software assist allowed
3. **Fallback 2**: Pure software encoding with libx265 (if hardware fails)

## Configuration

Edit `compress.py` to customize:

```python
# Line 14-16: Directory paths
INPUT_DIR = Path("./input")
OUTPUT_DIR = Path("./output")
LUT_FILE = "Sunset Hour.cube"

# Line 186: VideoToolbox quality (0-100, lower = better quality, bigger files)
vt_quality = 65  # Default: 65 (good balance)
# Try: 50-60 for higher quality, 70-80 for smaller files

# Line 46-53: Bitrate calculation (bits-per-pixel values)
if pixel_count <= 1920 * 1080:  # 1080p
    bpp = 0.13
elif pixel_count <= 3840 * 2160:  # 4K
    bpp = 0.11
elif pixel_count <= 5952 * 3968:  # 6K open gate
    bpp = 0.09
```

## Supported Formats

### Input Formats
- `.MOV` (Panasonic S5 IIx native)
- `.MP4`
- `.MXF`

### Output Format
- H.265/HEVC in MOV container
- AAC stereo audio (256kbps)
- Same resolution as source
- LUT baked in

## Troubleshooting

### "LUT file not found"
- Ensure `Sunset Hour.cube` is in the **root directory** (same level as `compress.py`)
- Check exact filename (case-sensitive)

### "No video files found"
- Make sure video files are in `./input/` directory
- Check file extensions are `.MOV`, `.MP4`, or `.MXF`

### Hardware encoding fails
- The script will automatically fall back to software encoding
- Software encoding is slower but still works

### Very high CPU usage
- **This is normal!** LUT processing is CPU-intensive
- The M4 Media Engine is still handling H.265 encoding
- Expect 200-400% CPU usage on multi-core processors

### Progress bar not updating
- Some files may process very quickly
- Progress updates every ~1% of completion
- Short clips may complete before first update

## Performance

On Apple M4 Pro:
- **6K 24fps**: ~1-2x realtime (2 min video takes 1-2 min to encode)
- **4K 60fps**: ~2-3x realtime
- **1080p 120fps**: ~5-10x realtime

Performance varies based on:
- Resolution and frame rate
- LUT complexity
- Available RAM
- Thermal conditions

## File Size Expectations

Typical compression ratios from S5 IIx originals:
- **6K Open Gate 24fps**: 85-90% reduction (400GB → 40-60GB)
- **4K 60fps**: 80-85% reduction
- **1080p**: 70-80% reduction

## Why H.265?

**H.265 was chosen for archival because:**
- ✅ 50% better compression than H.264
- ✅ Wide hardware decoding support (all modern devices)
- ✅ Proven longevity (will be supported for decades)
- ✅ Excellent quality at lower bitrates
- ✅ Native hardware support on Apple Silicon

**Alternatives considered:**
- **AV1**: Better compression but much slower encoding, less hardware support
- **ProRes**: Professional quality but 5-10x larger files
- **H.264**: Universal compatibility but 2x larger than H.265

## License

This is a personal tool. Use freely for your own projects.

## Credits

- LUT application inspired by ffmpeg's `lut3d` filter
- VideoToolbox integration based on Apple Silicon optimization guides
- Bitrate calculations tuned for Panasonic S5 IIx footage characteristics

## Contributing

Feel free to fork and modify for your own camera system!

Common modifications:
- Change LUT file
- Adjust bitrate calculations for different cameras
- Add support for different audio configurations
- Customize output naming schemes
