#!/usr/bin/env python3
"""
Video compression script with LUT application
Applies LUT and compresses to H.265 using hardware acceleration (Apple Silicon)
"""

import os
import subprocess
import json
import sys
import re
import argparse
from pathlib import Path

# Configuration
INPUT_DIR = Path("./input")
OUTPUT_DIR = Path("./output")
LUT_FILE = "your-lut.cube"  # Change to your LUT filename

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
        return 30.0  # Default fallback

def print_progress_bar(iteration, total, prefix='', suffix='', length=40, fill='█'):
    """Print a progress bar to the console"""
    percent = 100 * (iteration / float(total))
    filled_length = int(length * iteration // total)
    bar = fill * filled_length + '-' * (length - filled_length)
    print(f'\r{prefix} |{bar}| {percent:.1f}% {suffix}', end='', flush=True)
    if iteration == total:
        print()

def parse_ffmpeg_progress(line, duration_seconds):
    """Parse ffmpeg stderr output for progress information"""
    # Look for time progress in format: time=00:01:23.45
    time_match = re.search(r'time=(\d{2}):(\d{2}):(\d{2}\.\d{2})', line)
    if time_match and duration_seconds > 0:
        hours = int(time_match.group(1))
        minutes = int(time_match.group(2))
        seconds = float(time_match.group(3))
        current_time = hours * 3600 + minutes * 60 + seconds
        progress = min(current_time / duration_seconds, 1.0)
        return progress
    return None

def calculate_target_bitrate(width, height, fps):
    """
    Calculate optimal bitrate based on resolution and frame rate.
    Uses bits-per-pixel method tuned for H.265/HEVC.

    Supports common resolutions:
    - 1080p, 4K, 5.9K, 6K open gate
    - Various frame rates (24, 30, 60, 120fps)
    """
    pixel_count = width * height

    # Determine bits-per-pixel based on resolution
    # Higher resolutions benefit more from H.265 efficiency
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
    # Min: 5 Mbps, Max: 150 Mbps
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
        audio_streams = []

        for stream in data.get('streams', []):
            if stream['codec_type'] == 'video':
                video_stream = stream
            elif stream['codec_type'] == 'audio':
                audio_streams.append(stream)

        if not video_stream:
            return None

        # Parse frame rate
        frame_rate_str = video_stream.get('r_frame_rate', '30/1')
        fps = parse_frame_rate(frame_rate_str)

        # Count total audio channels
        total_channels = sum(stream.get('channels', 0) for stream in audio_streams)

        info = {
            'width': video_stream.get('width'),
            'height': video_stream.get('height'),
            'codec': video_stream.get('codec_name'),
            'pixel_format': video_stream.get('pix_fmt'),
            'frame_rate': frame_rate_str,
            'fps': fps,
            'bit_rate': video_stream.get('bit_rate', 'N/A'),
            'duration': data['format'].get('duration', 'N/A'),
            'has_audio': len(audio_streams) > 0,
            'audio_streams': len(audio_streams),
            'audio_channels': total_channels,
            'color_space': video_stream.get('color_space', 'unknown'),
            'color_primaries': video_stream.get('color_primaries', 'unknown'),
            'color_transfer': video_stream.get('color_transfer', 'unknown')
        }

        return info
    except (subprocess.CalledProcessError, json.JSONDecodeError, KeyError) as e:
        print(f"Error getting video info: {e}")
        return None

def compress_video(input_path, output_path, lut_path, current_file=1, total_files=1, preserve_audio=False):
    """Compress video with LUT applied using H.265 GPU acceleration"""

    print(f"\n{'='*60}")
    print(f"File {current_file} of {total_files}: {input_path.name}")
    print(f"{'='*60}")

    # Get video info
    info = get_video_info(input_path)
    if not info:
        print(f"  [ERROR] Could not read video info")
        return False

    # Calculate optimal bitrate
    target_bitrate = calculate_target_bitrate(info['width'], info['height'], info['fps'])

    # Parse duration to float
    try:
        duration_seconds = float(info['duration'])
    except (ValueError, TypeError):
        duration_seconds = 0

    print(f"  Resolution: {info['width']}x{info['height']}")
    print(f"  Codec: {info['codec']}")
    print(f"  Frame Rate: {info['frame_rate']} ({info['fps']:.2f} fps)")
    print(f"  Duration: {duration_seconds:.1f}s")
    print(f"  Color Space: {info['color_space']}")

    # Display audio info
    if info['has_audio']:
        print(f"  Audio: {info['audio_streams']} stream(s), {info['audio_channels']} channel(s) total")
    else:
        print(f"  Audio: None")

    print(f"  Target Bitrate: {target_bitrate} Mbps")
    print()

    # Construct ffmpeg command
    # Using VideoToolbox for hardware acceleration (Apple Silicon)
    # Note: VideoToolbox quality scale is 0-100 (lower = better quality)
    # We'll calculate quality based on target bitrate expectations
    vt_quality = 65  # Good balance of quality/size (50-70 range is typical)

    cmd = [
        'ffmpeg',
        '-i', str(input_path),
        '-vf', f"lut3d='{lut_path}'",     # Apply LUT (CPU process, but feed to hardware encoder)
        '-c:v', 'hevc_videotoolbox',      # H.265 hardware encoding
        '-q:v', str(vt_quality),          # Quality-based (better for VT than bitrate)
        '-tag:v', 'hvc1',                  # Compatibility tag
        '-allow_sw', '0',                  # Force hardware, fail if unavailable
        '-realtime', '0',                  # Prioritize quality over speed
    ]

    # Handle audio encoding
    # Some cameras record 4 mono streams (quadraphonic), often with content only in first 2
    if info['has_audio']:
        if info['audio_streams'] == 4 and info['audio_channels'] == 4 and not preserve_audio:
            # Quadraphonic audio: take first 2 streams and merge to stereo
            print(f"  Audio mode: Using first 2 channels (stereo) from 4-channel recording")
            cmd.extend([
                '-map', '0:v:0',           # Map video
                '-map', '0:a:0',           # Map first audio stream
                '-map', '0:a:1',           # Map second audio stream
                '-ac', '2',                # Output 2 channels (stereo)
                '-c:a', 'aac',             # AAC codec
                '-b:a', '256k'             # Good quality stereo
            ])
        else:
            # Other configurations: encode all audio (preserve original channels)
            if preserve_audio and info['audio_streams'] == 4:
                print(f"  Audio mode: Preserving all 4 channels from original recording")
            cmd.extend([
                '-c:a', 'aac',
                '-b:a', '256k'
            ])
    else:
        cmd.extend(['-an'])

    # Preserve metadata and add output
    cmd.extend([
        '-movflags', '+faststart',      # Enable streaming
        '-y',                            # Overwrite output
        str(output_path)
    ])

    print(f"  Encoding with H.265 using Hardware Media Engine (VideoToolbox)...")
    print(f"  Note: LUT application uses CPU, encoding uses dedicated hardware")
    print()

    try:
        # Run ffmpeg with progress monitoring
        process = subprocess.Popen(
            cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            bufsize=1
        )

        # Monitor progress
        last_progress = 0
        for line in process.stderr:
            progress = parse_ffmpeg_progress(line, duration_seconds)
            if progress is not None and progress > last_progress:
                last_progress = progress
                print_progress_bar(
                    int(progress * 100),
                    100,
                    prefix='Encoding Progress:',
                    suffix=f'{int(progress * 100)}%',
                    length=40
                )

        process.wait()

        if process.returncode != 0:
            raise subprocess.CalledProcessError(process.returncode, cmd)

        # Complete progress bar
        print_progress_bar(100, 100, prefix='Encoding Progress:', suffix='100%', length=40)
        print()

        # Get output file size
        output_size = output_path.stat().st_size / (1024 * 1024)  # MB
        input_size = input_path.stat().st_size / (1024 * 1024)    # MB
        compression_ratio = (1 - output_size / input_size) * 100

        print(f"  [SUCCESS] Output: {output_path.name}")
        print(f"  Original size: {input_size:.1f} MB")
        print(f"  Compressed size: {output_size:.1f} MB")
        print(f"  Space saved: {compression_ratio:.1f}%")

        return True

    except subprocess.CalledProcessError as e:
        print(f"\n  [WARNING] Hardware-only encoding failed, trying with software fallback allowed...")

        # Try VideoToolbox again without forcing hardware-only
        cmd_vt_sw = cmd.copy()
        # Remove the '-allow_sw', '0' flags
        try:
            allow_sw_idx = cmd_vt_sw.index('-allow_sw')
            cmd_vt_sw.pop(allow_sw_idx)  # Remove '-allow_sw'
            cmd_vt_sw.pop(allow_sw_idx)  # Remove '0'
        except (ValueError, IndexError):
            pass

        try:
            process = subprocess.Popen(
                cmd_vt_sw,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                bufsize=1
            )

            last_progress = 0
            for line in process.stderr:
                progress = parse_ffmpeg_progress(line, duration_seconds)
                if progress is not None and progress > last_progress:
                    last_progress = progress
                    print_progress_bar(
                        int(progress * 100),
                        100,
                        prefix='Encoding Progress:',
                        suffix=f'{int(progress * 100)}%',
                        length=40
                    )

            process.wait()

            if process.returncode == 0:
                print_progress_bar(100, 100, prefix='Encoding Progress:', suffix='100%', length=40)
                print()

                output_size = output_path.stat().st_size / (1024 * 1024)
                input_size = input_path.stat().st_size / (1024 * 1024)
                compression_ratio = (1 - output_size / input_size) * 100

                print(f"  [SUCCESS] Output: {output_path.name}")
                print(f"  Original size: {input_size:.1f} MB")
                print(f"  Compressed size: {output_size:.1f} MB")
                print(f"  Space saved: {compression_ratio:.1f}%")
                return True
        except:
            pass

        # If VideoToolbox still fails, try software encoding
        print(f"\n  [WARNING] VideoToolbox failed, trying pure software encoding (libx265)...")

        cmd_software = [
            'ffmpeg',
            '-i', str(input_path),
            '-vf', f"lut3d='{lut_path}'",
            '-c:v', 'libx265',
            '-b:v', f'{target_bitrate}M',    # Same bitrate as GPU encoding
            '-maxrate', f'{target_bitrate * 1.5}M',  # Allow some buffer
            '-bufsize', f'{target_bitrate * 2}M',
            '-preset', 'medium',             # Encoding speed
            '-pix_fmt', 'yuv420p',
        ]

        # Apply same audio handling as hardware encoding
        if info['has_audio']:
            if info['audio_streams'] == 4 and info['audio_channels'] == 4 and not preserve_audio:
                cmd_software.extend([
                    '-map', '0:v:0',
                    '-map', '0:a:0',
                    '-map', '0:a:1',
                    '-ac', '2',
                    '-c:a', 'aac',
                    '-b:a', '256k'
                ])
            else:
                cmd_software.extend(['-c:a', 'aac', '-b:a', '256k'])
        else:
            cmd_software.extend(['-an'])

        cmd_software.extend([
            '-movflags', '+faststart',
            '-y',
            str(output_path)
        ])

        try:
            # Run software encoding with progress monitoring
            process = subprocess.Popen(
                cmd_software,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                bufsize=1
            )

            # Monitor progress
            last_progress = 0
            for line in process.stderr:
                progress = parse_ffmpeg_progress(line, duration_seconds)
                if progress is not None and progress > last_progress:
                    last_progress = progress
                    print_progress_bar(
                        int(progress * 100),
                        100,
                        prefix='Encoding Progress:',
                        suffix=f'{int(progress * 100)}%',
                        length=40
                    )

            process.wait()

            if process.returncode != 0:
                raise subprocess.CalledProcessError(process.returncode, cmd_software)

            # Complete progress bar
            print_progress_bar(100, 100, prefix='Encoding Progress:', suffix='100%', length=40)
            print()

            output_size = output_path.stat().st_size / (1024 * 1024)
            input_size = input_path.stat().st_size / (1024 * 1024)
            compression_ratio = (1 - output_size / input_size) * 100

            print(f"  [SUCCESS] Output: {output_path.name}")
            print(f"  Original size: {input_size:.1f} MB")
            print(f"  Compressed size: {output_size:.1f} MB")
            print(f"  Space saved: {compression_ratio:.1f}%")
            return True

        except subprocess.CalledProcessError as e2:
            print(f"\n  [ERROR] Software encoding also failed")
            return False

def main():
    """Main processing function"""

    # Parse command-line arguments
    parser = argparse.ArgumentParser(
        description='Video compression with LUT application',
        formatter_class=argparse.RawDescriptionHelpFormatter
    )
    parser.add_argument('--preserve-audio', action='store_true',
                        help='Preserve all original audio channels instead of downmixing to stereo (default: downmix 4-channel to stereo)')
    args = parser.parse_args()

    print("=" * 60)
    print("Video Compression with LUT Application")
    print("Hardware Encoding (Apple Silicon)")
    print("=" * 60)

    # Check if input directory exists
    if not INPUT_DIR.exists():
        print(f"\n[ERROR] Input directory not found: {INPUT_DIR}")
        print(f"Please create the directory and add your video files:")
        print(f"  mkdir {INPUT_DIR}")
        sys.exit(1)

    # Check if LUT file exists (in root directory)
    lut_path = Path(LUT_FILE)
    if not lut_path.exists():
        print(f"[ERROR] LUT file not found: {LUT_FILE}")
        print(f"Make sure '{LUT_FILE}' is in the same directory as this script")
        sys.exit(1)

    print(f"\nLUT file: {LUT_FILE}")
    print(f"Input directory: {INPUT_DIR}")

    # Create output directory
    OUTPUT_DIR.mkdir(exist_ok=True)
    print(f"Output directory: {OUTPUT_DIR}")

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
        output_file = OUTPUT_DIR / f"{video_file.stem}_compressed{video_file.suffix}"

        if compress_video(video_file, output_file, lut_path, current_file=idx, total_files=total_files, preserve_audio=args.preserve_audio):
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
