#!/bin/bash
#
# Build script for Metal-accelerated LUT processor
# Compiles Swift code with Metal shaders into a single executable
#

set -e

echo "Building Metal-accelerated LUT processor..."

# Compile Metal shader library
xcrun -sdk macosx metal -c LUTShader.metal -o LUTShader.air
xcrun -sdk macosx metallib LUTShader.air -o default.metallib

echo "✓ Metal shaders compiled"

# Compile Swift executable
swiftc -O \
    -framework Metal \
    -framework CoreVideo \
    -framework AVFoundation \
    -framework VideoToolbox \
    -framework CoreMedia \
    -framework CoreAudio \
    -framework Foundation \
    MetalLUTProcessor.swift \
    -o metal_lut_processor

echo "✓ Swift executable compiled"

# Clean up intermediate files
rm -f LUTShader.air

echo ""
echo "✓ Build complete!"
echo ""
echo "Executable: ./metal_lut_processor"
echo "Metal library: ./default.metallib"
echo ""
echo "Usage:"
echo "  ./metal_lut_processor <input.mov> <output.mov> <lut.cube> <bitrate_mbps>"
echo ""
