# LUT Compressor Mac App

Beautiful, minimal Mac app for GPU-accelerated video compression with LUT application.

## Features

✨ **Drag-and-Drop Interface** - Just drop your video files
🎨 **LUT Support** - Apply .cube LUTs during compression
⚡ **GPU Accelerated** - Uses Metal shaders on M4 GPU
📊 **Progress Tracking** - Real-time progress for each file
🎯 **Batch Processing** - Process multiple files at once
⚙️ **Custom Settings** - Override bitrate if needed

## Building the App

```bash
./build_app.sh
```

This creates `LUT Compressor.app` - a standalone Mac application.

## Installing

```bash
# Copy to Applications folder
cp -r "LUT Compressor.app" /Applications/

# Or just double-click the app to run it
open "LUT Compressor.app"
```

## Using the App

### Basic Workflow:

1. **Add Videos**
   - Drag and drop `.MOV`, `.MP4`, or `.MXF` files onto the drop zone
   - Or click the drop zone to browse for files

2. **Select LUT**
   - Click "Choose LUT" button
   - Select your `.cube` LUT file

3. **Choose Output**
   - Click "Choose Output Folder"
   - Select where compressed videos should be saved

4. **Settings (Optional)**
   - Toggle "Custom Bitrate" if you want to override auto-calculation
   - Enter bitrate in Mbps (e.g., 30)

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
    Decode → LUT (Metal GPU) → Encode (VideoToolbox)
```

All processing happens on your M4's GPU and Media Engine.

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

### App won't open
- Right-click → Open (first time only)
- Or: System Settings → Privacy & Security → Allow

### Processing fails
- Check that `metal_lut_processor` is in the app bundle
- Ensure LUT file is valid `.cube` format
- Check that output directory is writable

### Slow performance
- The GPU is being used! CPU usage will be low
- Processing time: ~2 minutes for 2 minutes of 6K footage
- This is normal for H.265 compression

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

Built with custom Metal shaders for M4 GPU acceleration.
Designed for Panasonic S5 IIx footage but works with any video format.
