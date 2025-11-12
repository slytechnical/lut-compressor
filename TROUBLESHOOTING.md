# Troubleshooting Guide

## Mac App Errors

If the Mac app shows "Failed to process" error, here's how to debug:

### Step 1: Check Console.app

The app now logs **everything** to Console.app:

1. **Open Console.app** (it should already be open)
2. In the search bar, type: `LUT Compressor`
3. Try processing a video again
4. Watch the console output

You'll see detailed logs like:
```
=== Starting Metal Processor ===
Command: /path/to/metal_lut_processor
Input: /path/to/input.MOV
Output: /path/to/output.MOV
LUT: /path/to/lut.cube
Bitrate: 51 Mbps

--- Process Output ---
✓ Loaded 33x33x33 LUT
✓ Metal GPU ready
...

Exit code: 0
=== Metal Processor Finished ===
```

### Step 2: Common Issues

#### Error: "metal_lut_processor not found"

**Solution:** The processor wasn't copied into the app bundle.

```bash
# Rebuild the app
./build_app.sh

# Verify it's in the bundle
ls -lh "LUT Compressor.app/Contents/MacOS/"
```

Should show:
- `LUT Compressor` (main app)
- `metal_lut_processor` (GPU processor)
- `default.metallib` (Metal shaders)

#### Error: "Permission denied"

**Solution:** Metal processor isn't executable.

```bash
chmod +x "LUT Compressor.app/Contents/MacOS/metal_lut_processor"
```

#### Error: Exit code 1

**Common causes:**
- Invalid LUT file (not a valid .cube file)
- Output directory not writable
- Input file corrupted or unsupported codec

**Check:**
1. Try processing with command line first:
   ```bash
   ./metal_lut_processor "input.MOV" "output.MOV" "LUT.cube" 50
   ```
2. Check Console.app for specific error message

#### Error: "Could not create reader/writer"

**Causes:**
- Input file is already open in another app
- Output directory doesn't exist or isn't writable
- Disk is full

**Solution:**
- Close other apps using the video file
- Choose a different output directory
- Check available disk space

### Step 3: Test Components Separately

#### Test 1: Metal Processor (Command Line)

```bash
cd /path/to/proxytest
./metal_lut_processor \
  "input/PANA3653.MOV" \
  "output/test.MOV" \
  "Sunset Hour.cube" \
  51
```

If this works but the app doesn't, it's an app bundle issue.

#### Test 2: Python Script

```bash
python3 compress_gpu.py
```

If this works, compare what's different in the app.

#### Test 3: Check File Paths

Make sure paths don't have special characters:
- ✅ Good: `~/Videos/clip.MOV`
- ❌ Bad: `~/Videos/clip's-file.MOV` (apostrophe)
- ❌ Bad: `~/Videos/clip (1).MOV` (parentheses might cause issues)

### Step 4: Verbose App Logging

The app now shows error details in the UI:

1. **Error message** - First line shows what failed
2. **Copy button** - Copy full error to clipboard
3. **Text selection** - Select and copy error details
4. **Console tip** - Reminder to check Console.app

### Step 5: Manual Debug Run

Run the app from Terminal to see all output:

```bash
# Close the app first
killall "LUT Compressor"

# Run from terminal
"LUT Compressor.app/Contents/MacOS/LUT Compressor"
```

All debug output will appear in your terminal!

### Step 6: Check System

#### Verify Metal Support

```bash
system_profiler SPDisplaysDataType | grep Metal
```

Should show: `Metal: Supported`

#### Check Available Space

```bash
df -h ~/Desktop
```

Make sure you have at least 2x the size of your input file.

#### Verify Permissions

```bash
ls -l "LUT Compressor.app/Contents/MacOS/"
```

All files should be executable (`-rwxr-xr-x`).

## Common Error Messages & Solutions

### "Error: Could not read CUBE file"

**Cause:** LUT file path is invalid or file is corrupted

**Solution:**
- Verify LUT file exists
- Try a different LUT file
- Re-download the LUT file

### "Error: Metal is not supported"

**Cause:** Running on Intel Mac or macOS too old

**Solution:**
- Requires Apple Silicon (M1/M2/M3/M4)
- Requires macOS 14.0 or later

### "Error: No video track found"

**Cause:** File isn't a valid video or is corrupted

**Solution:**
- Try playing the video in QuickTime first
- Re-export from camera
- Try a different video file

### "Exit code -6 (SIGABRT)"

**Cause:** App crashed, usually Metal shader issue

**Solution:**
- Check Console.app for crash logs
- Verify `default.metallib` is in app bundle
- Rebuild the app: `./build_app.sh`

### "Exit code -9 (SIGKILL)"

**Cause:** System killed the process (out of memory)

**Solution:**
- Close other apps
- Process smaller files first
- Check Activity Monitor for memory usage

## Still Having Issues?

### Collect Diagnostic Info

```bash
# System info
sw_vers
system_profiler SPHardwareDataType | grep "Chip"

# App bundle contents
ls -lhR "LUT Compressor.app/Contents/"

# Test processor directly
./metal_lut_processor 2>&1 | head -20
```

### Try the Python Script Instead

The Python script (`compress_gpu.py`) uses the same Metal processor but may give clearer errors:

```bash
python3 compress_gpu.py --help
```

### Rebuild Everything

```bash
# Rebuild Metal processor
./build.sh

# Rebuild Mac app
./build_app.sh

# Test
open "LUT Compressor.app"
```

## Debug Checklist

- [ ] Opened Console.app and searched for "LUT Compressor"
- [ ] Verified all files in app bundle with `ls -lh`
- [ ] Tested metal_lut_processor from command line
- [ ] Checked input file plays in QuickTime
- [ ] Verified LUT file is valid .cube format
- [ ] Ensured output directory exists and is writable
- [ ] Confirmed enough disk space available
- [ ] Closed other apps that might be using the video
- [ ] Ran app from Terminal to see all output
- [ ] Checked Console.app crash logs if app crashes

## Getting Help

When asking for help, include:

1. **Error message** from the app (use Copy button)
2. **Console.app output** (search for "LUT Compressor")
3. **File info:**
   ```bash
   ffprobe -v error -show_format -show_streams input.MOV
   ```
4. **System info:**
   ```bash
   sw_vers && system_profiler SPHardwareDataType | grep "Chip"
   ```

This helps diagnose the issue quickly!
