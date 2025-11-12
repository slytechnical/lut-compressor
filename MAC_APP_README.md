# LUT Compressor Mac App

At the top here is the only thing written by me. The rest of this was vibe coded

This is a mac app utility to compress vlog video files while slapping a lut on them

It has only been tested by me with a macbook pro m4 pro with panasonic vlog files

I will not
- maintain this
- support it in any way
- be to blame if it causes problems with your files or system

---

Beautiful, minimal Mac app for GPU-accelerated video compression with LUT application.

## Features

✨ **Drag-and-Drop Interface** - Just drop your video files
🎨 **Optional LUT Support** - Apply .cube LUTs or skip to preserve original color grading
⚡ **GPU Accelerated** - Uses Metal shaders on Apple Silicon GPU
📊 **Progress Tracking** - Real-time progress for each file
🎯 **Batch Processing** - Process multiple files at once
⚙️ **Custom Settings** - Per-resolution bitrate overrides, audio options, orientation handling

## Building the App

```bash
./build_app.sh
```

This creates `LUT Compressor.app` - a standalone Mac application.

## Installing

### If you downloaded from GitHub Releases:

macOS will block the app because it's not code-signed. Run this in Terminal:

```bash
# Remove quarantine flag
xattr -cr "LUT Compressor.app"

# Move to Applications
mv "LUT Compressor.app" /Applications/

# Open it
open /Applications/"LUT Compressor.app"
```

### If you built from source:

Apps built locally don't have quarantine issues:

```bash
# Just move it
cp -r "LUT Compressor.app" /Applications/

# Or run directly
open "LUT Compressor.app"
```

## Using the App

### Basic Workflow:

1. **Add Videos**
   - Drag and drop `.MOV`, `.MP4`, or `.MXF` files onto the drop zone
   - Or click the drop zone to browse for files

2. **Select LUT (Optional)**
   - Click "Choose LUT (.cube) or skip for no LUT" button
   - Select your `.cube` LUT file, or click "Clear" to skip LUT
   - Skipping LUT preserves original color grading

3. **Choose Output**
   - Click "Choose Output Folder"
   - Select where compressed videos should be saved

4. **Settings (Optional)**
   - Toggle "Custom Bitrate" for per-resolution bitrate overrides
   - Enter bitrate in Mbps (e.g., 30) for each resolution
   - Toggle "Preserve Audio" to keep all audio channels (default: downmix to stereo)
   - Toggle "Fix Orientation" to physically rotate pixels (default: maintain metadata)

5. **Compress**
   - Click "Compress Videos" button
   - Watch real-time progress
   - Files are saved with `_compressed` suffix

### Example:

```
Input:  PANA3653.MOV (2.5 GB, 6K)
LUT:    Sunset Hour.cube
Output: PANA3653_compressed.MOV (657 MB, 6K with LUT)
```

## How It Works

The app is a SwiftUI interface that calls the underlying `metal_lut_processor`:

```
App GUI → metal_lut_processor → GPU Processing
                ↓
    Decode → Optional LUT (Metal GPU) → Encode (VideoToolbox)
```

All processing happens on the GPU and Media Engine.

## Technical Details

**Built with:**
- SwiftUI (for the interface)
- Metal (for GPU-accelerated LUT processing)
- AVFoundation (for video processing)
- VideoToolbox (for H.265 encoding)

**Requirements:**
- macOS 14.0 or later
- Apple Silicon (M1/M2/M3/M4)
- The app includes the Metal processor binary

**File Structure:**
```
LUT Compressor.app/
├── Contents/
│   ├── Info.plist
│   └── MacOS/
│       ├── LUT Compressor (main executable)
│       ├── metal_lut_processor (GPU processor)
│       └── default.metallib (Metal shaders)
```

## Troubleshooting

### "App is damaged" error
If you see "LUT Compressor.app is damaged and can't be opened":

```bash
xattr -cr "LUT Compressor.app"
```

This removes the quarantine flag macOS adds to downloaded apps. This is needed because the app isn't code-signed with an Apple Developer certificate.

### App won't open (other reasons)
- Make sure you removed quarantine first (see above)
- Right-click → Open (first time only)
- Or: System Settings → Privacy & Security → Allow

### Processing fails
- Check that `metal_lut_processor` is in the app bundle
- Ensure LUT file is valid `.cube` format
- Check that output directory is writable

### Slow performance
- The GPU is being used! CPU usage will be low
- Processing time varies by resolution and Mac model
- This is normal for H.265 hardware compression

## Customization

The app is open source - customize it!

**Change the UI:**
Edit `LUTCompressorApp.swift` - it's pure SwiftUI

**Add features:**
- Different output formats
- Resolution scaling
- Multiple LUT support
- Preset management

**Rebuild:**
```bash
./build_app.sh
```

## Command-Line Alternative

Prefer terminal? Use the Python script instead:

```bash
python3 compress_gpu.py --help
```

Same GPU acceleration, scriptable interface.

## Distribution

To share the app with others:

1. **Zip it:**
   ```bash
   zip -r "LUT Compressor.zip" "LUT Compressor.app"
   ```

2. **Share the zip file**
   - Others can extract and run it
   - No installation needed (already includes Metal processor)

3. **For App Store distribution:**
   - Would need code signing
   - Would need an actual Xcode project
   - Would need Apple Developer account

This is a development build - perfect for personal use!

## License

Same as the main project - use freely for your own projects.

## Credits

Built with custom Metal shaders for Apple Silicon GPU acceleration.
Works with any video format and camera.
