#!/usr/bin/env python3
"""
GPU-Accelerated Video compression script with Metal shaders
Uses Metal GPU compute shaders for LUT application (Apple Silicon)
Uses VideoToolbox for hardware H.265 encoding

This version is MUCH faster than the CPU-based LUT processing in compress.py
"""

import os
import subprocess
import json
import sys
import re
import argparse
from pathlib import Path

# Default Configuration
DEFAULT_INPUT_DIR = Path("./input")
DEFAULT_OUTPUT_DIR = Path("./output")
DEFAULT_LUT_FILE = "your-lut.cube"  # Change to your LUT filename, or use --lut none
METAL_PROCESSOR = "./metal_lut_processor"

# Supported video extensions
VIDEO_EXTENSIONS = {'.mov', '.mp4', '.mxf', '.MOV', '.MP4', '.MXF'}

def parse_frame_rate(frame_rate_str):
    """Parse frame rate from fraction string (e.g., '24/1' or '30000/1001')"""
    try:
        if '/' in frame_rate_str:
            numerator, denominator = map(int, frame_rate_str.split('/'))
            return numerator / denominator
        return float(frame_rate_str)
    except (ValueError, ZeroDivisionError):
        return 30.0

def print_progress_bar(iteration, total, prefix='', suffix='', length=40, fill='█'):
    """Print a progress bar to the console"""
    percent = 100 * (iteration / float(total))
    filled_length = int(length * iteration // total)
    bar = fill * filled_length + '-' * (length - filled_length)
    print(f'\r{prefix} |{bar}| {percent:.1f}% {suffix}', end='', flush=True)
    if iteration == total:
        print()

def calculate_target_bitrate(width, height, fps):
    """
    Calculate optimal bitrate based on resolution and frame rate.
    Uses bits-per-pixel method tuned for H.265/HEVC.
    """
    pixel_count = width * height

    # Determine bits-per-pixel based on resolution
    if pixel_count <= 1920 * 1080:  # 1080p
        bpp = 0.13
    elif pixel_count <= 3840 * 2160:  # 4K
        bpp = 0.11
    elif pixel_count <= 5952 * 3968:  # 6K open gate
        bpp = 0.09
    else:  # Higher resolutions
        bpp = 0.08

    # Calculate bitrate: pixels * fps * bits-per-pixel
    bitrate_bps = pixel_count * fps * bpp
    bitrate_mbps = bitrate_bps / 1_000_000

    # Apply reasonable bounds
    bitrate_mbps = max(5, min(150, bitrate_mbps))

    return round(bitrate_mbps, 1)

def get_video_info(video_path):
    """Extract video metadata using ffprobe"""
    cmd = [
        'ffprobe',
        '-v', 'quiet',
        '-print_format', 'json',
        '-show_format',
        '-show_streams',
        str(video_path)
    ]

    try:
        result = subprocess.run(cmd, capture_output=True, text=True, check=True)
        data = json.loads(result.stdout)

        # Find video stream
        video_stream = None
        for stream in data.get('streams', []):
            if stream['codec_type'] == 'video':
                video_stream = stream
                break

        if not video_stream:
            return None

        # Parse frame rate
        frame_rate_str = video_stream.get('r_frame_rate', '30/1')
        fps = parse_frame_rate(frame_rate_str)

        info = {
            'width': video_stream.get('width'),
            'height': video_stream.get('height'),
            'codec': video_stream.get('codec_name'),
            'frame_rate': frame_rate_str,
            'fps': fps,
            'duration': data['format'].get('duration', 'N/A'),
        }

        return info
    except (subprocess.CalledProcessError, json.JSONDecodeError, KeyError) as e:
        print(f"Error getting video info: {e}")
        return None

def generate_unique_output_path(input_path, output_dir):
    """Generate a unique output filename, appending increments if file exists"""
    base_name = input_path.stem
    ext = input_path.suffix
    output_path = output_dir / f"{base_name}_compressed{ext}"

    # If file exists, append increment
    increment = 1
    while output_path.exists():
        output_path = output_dir / f"{base_name}_compressed_{increment}{ext}"
        increment += 1

    return output_path

def compress_video_gpu(input_path, output_path, lut_path, current_file=1, total_files=1, bitrate_override=None, resolution_override=None, preserve_audio=False, fix_orientation=False, split_by_timecode=False):
    """Compress video with GPU-accelerated LUT and hardware H.265 encoding"""

    print(f"\n{'='*60}")
    print(f"File {current_file} of {total_files}: {input_path.name}")
    print(f"{'='*60}")

    # Get video info
    info = get_video_info(input_path)
    if not info:
        print(f"  [ERROR] Could not read video info")
        return False

    # Calculate optimal bitrate or use override
    if bitrate_override:
        target_bitrate = bitrate_override
        print(f"  Using custom bitrate: {target_bitrate} Mbps")
    else:
        target_bitrate = calculate_target_bitrate(info['width'], info['height'], info['fps'])

    try:
        duration_seconds = float(info['duration'])
    except (ValueError, TypeError):
        duration_seconds = 0

    print(f"  Resolution: {info['width']}x{info['height']}")
    print(f"  Codec: {info['codec']}")
    print(f"  Frame Rate: {info['frame_rate']} ({info['fps']:.2f} fps)")
    print(f"  Duration: {duration_seconds:.1f}s")
    if not bitrate_override:
        print(f"  Target Bitrate: {target_bitrate} Mbps (calculated)")
    else:
        print(f"  Target Bitrate: {target_bitrate} Mbps (custom)")

    if resolution_override:
        print(f"  Output Resolution: {resolution_override} (custom)")

    print()
    print(f"  🚀 Processing with GPU-accelerated LUT (Metal + Hardware Encoding)")
    print()

    # Note: Resolution override would require modifying the Metal processor
    # For now, it always uses source resolution
    # TODO: Add resolution scaling support to Metal processor

    # Build command for Metal LUT processor
    cmd = [
        METAL_PROCESSOR,
        str(input_path),
        str(output_path),
        str(lut_path),
        str(int(target_bitrate)),
        "preserve" if preserve_audio else "downmix",
        "fix-orientation" if fix_orientation else "maintain-orientation",
        "split-timecode" if split_by_timecode else "no-split"
    ]

    try:
        # Run the Metal processor
        # It handles: decode -> LUT (GPU) -> encode (VideoToolbox)
        # All in one pass, all on GPU!
        process = subprocess.Popen(
            cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            bufsize=1
        )

        # Monitor progress from Metal processor output
        for line in process.stdout:
            if "Progress:" in line:
                # Extract progress percentage
                try:
                    percent_match = re.search(r'(\d+)%', line)
                    if percent_match:
                        percent = int(percent_match.group(1))
                        print_progress_bar(
                            percent,
                            100,
                            prefix='GPU Encoding:',
                            suffix=f'{percent}%',
                            length=40
                        )
                except:
                    pass
            elif line.strip():
                print(f"  {line.strip()}")

        process.wait()

        if process.returncode != 0:
            print(f"\n  [ERROR] Metal processor failed with code {process.returncode}")
            return False

        # Complete progress bar
        print_progress_bar(100, 100, prefix='GPU Encoding:', suffix='100%', length=40)
        print()

        # Get output file size
        if output_path.exists():
            output_size = output_path.stat().st_size / (1024 * 1024)  # MB
            input_size = input_path.stat().st_size / (1024 * 1024)    # MB
            compression_ratio = (1 - output_size / input_size) * 100

            print(f"  [SUCCESS] Output: {output_path.name}")
            print(f"  Original size: {input_size:.1f} MB")
            print(f"  Compressed size: {output_size:.1f} MB")
            print(f"  Space saved: {compression_ratio:.1f}%")
            return True
        else:
            print(f"  [ERROR] Output file was not created")
            return False

    except Exception as e:
        print(f"  [ERROR] Failed to process: {e}")
        return False

def main():
    """Main processing function"""

    # Parse command-line arguments
    parser = argparse.ArgumentParser(
        description='GPU-accelerated video compression with LUT application',
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="""
Examples:
  # Basic usage (use defaults)
  python3 compress_gpu.py

  # Custom LUT file
  python3 compress_gpu.py --lut "My Custom.cube"

  # Custom bitrate (25 Mbps)
  python3 compress_gpu.py --bitrate 25

  # Custom input/output directories
  python3 compress_gpu.py --input ~/Videos/raw --output ~/Videos/compressed

  # Combine options
  python3 compress_gpu.py --lut "Film.cube" --bitrate 30 --input ./footage
        """
    )

    parser.add_argument('--lut', type=str, default=DEFAULT_LUT_FILE,
                        help=f'Path to LUT file (default: {DEFAULT_LUT_FILE}). Use "none" to preserve original color grading without LUT.')
    parser.add_argument('--bitrate', type=int, default=None,
                        help='Override bitrate in Mbps (default: auto-calculated based on resolution)')
    parser.add_argument('--resolution', type=str, default=None,
                        help='Output resolution like "1920x1080" (default: source resolution) [NOT YET IMPLEMENTED]')
    parser.add_argument('--input', type=str, default=str(DEFAULT_INPUT_DIR),
                        help=f'Input directory path (default: {DEFAULT_INPUT_DIR})')
    parser.add_argument('--output', type=str, default=str(DEFAULT_OUTPUT_DIR),
                        help=f'Output directory path (default: {DEFAULT_OUTPUT_DIR})')
    parser.add_argument('--preserve-audio', action='store_true',
                        help='Preserve all original audio channels instead of downmixing to stereo (default: downmix 4-channel to stereo)')
    parser.add_argument('--fix-orientation', action='store_true',
                        help='Physically rotate video pixels to display right-side up (default: maintain original orientation metadata)')
    parser.add_argument('--split-by-timecode', action='store_true',
                        help='Automatically split video into multiple takes based on LTC timecode resets in audio (for musicians recording multiple takes)')

    args = parser.parse_args()

    # Use arguments or defaults
    INPUT_DIR = Path(args.input)
    OUTPUT_DIR = Path(args.output)
    LUT_FILE = args.lut
    bitrate_override = args.bitrate
    resolution_override = args.resolution

    print("=" * 60)
    print("GPU-Accelerated Video Compression")
    print("Metal Shaders + Hardware Encoding (Apple Silicon)")
    print("=" * 60)

    # Check if Metal processor exists
    metal_processor_path = Path(METAL_PROCESSOR)
    if not metal_processor_path.exists():
        print(f"\n[ERROR] Metal processor not found: {METAL_PROCESSOR}")
        print("Please run './build.sh' first to compile the GPU processor")
        sys.exit(1)

    # Check if input directory exists
    if not INPUT_DIR.exists():
        print(f"\n[ERROR] Input directory not found: {INPUT_DIR}")
        print(f"Please create the directory and add your video files:")
        print(f"  mkdir {INPUT_DIR}")
        sys.exit(1)

    # Check if LUT file exists (unless "none")
    if LUT_FILE.lower() == "none":
        lut_path = Path("none")  # Will be passed as "none" to processor
        print(f"\n✓ No LUT - preserving original color grading")
    else:
        lut_path = Path(LUT_FILE)
        if not lut_path.exists():
            print(f"[ERROR] LUT file not found: {LUT_FILE}")
            print(f"Make sure '{LUT_FILE}' exists, or use --lut none to skip LUT")
            sys.exit(1)
        print(f"\n✓ LUT file: {LUT_FILE}")
    print(f"✓ Input directory: {INPUT_DIR}")
    print(f"✓ GPU processor: {METAL_PROCESSOR}")
    if bitrate_override:
        print(f"✓ Custom bitrate: {bitrate_override} Mbps")
    if resolution_override:
        print(f"⚠ Resolution override not yet implemented: {resolution_override}")

    # Create output directory
    OUTPUT_DIR.mkdir(exist_ok=True)
    print(f"✓ Output directory: {OUTPUT_DIR}")

    # Find all video files
    video_files = [
        f for f in INPUT_DIR.iterdir()
        if f.is_file() and f.suffix in VIDEO_EXTENSIONS
    ]

    if not video_files:
        print(f"\n[WARNING] No video files found in {INPUT_DIR}")
        print("Supported formats: .MOV, .MP4, .MXF")
        sys.exit(0)

    print(f"\nFound {len(video_files)} video file(s)")

    # Process each video
    success_count = 0
    failed_count = 0
    total_files = len(video_files)

    for idx, video_file in enumerate(video_files, start=1):
        output_file = generate_unique_output_path(video_file, OUTPUT_DIR)

        if compress_video_gpu(
            video_file,
            output_file,
            lut_path,
            current_file=idx,
            total_files=total_files,
            bitrate_override=bitrate_override,
            resolution_override=resolution_override,
            preserve_audio=args.preserve_audio,
            fix_orientation=args.fix_orientation,
            split_by_timecode=args.split_by_timecode
        ):
            success_count += 1
        else:
            failed_count += 1

    # Show completed overall progress
    print()
    print_progress_bar(total_files, total_files, prefix='Overall Progress:', suffix='Complete!', length=40)
    print()

    # Summary
    print("\n" + "=" * 60)
    print("PROCESSING COMPLETE")
    print("=" * 60)
    print(f"Successfully processed: {success_count}")
    print(f"Failed: {failed_count}")
    print(f"\nCompressed files are in: {OUTPUT_DIR}")
    print("Original files are preserved - you can delete them manually")
    print("=" * 60)

if __name__ == "__main__":
    main()
