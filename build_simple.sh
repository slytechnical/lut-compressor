#!/bin/bash
#
# Simple build script for Metal-accelerated LUT processor
# Uses embedded shader source (no separate Metal compiler needed)
#

set -e

echo "Building Metal-accelerated LUT processor (embedded shader version)..."
echo ""

# Compile Swift executable with embedded Metal shader
swiftc -O \
    -framework Metal \
    -framework CoreVideo \
    -framework AVFoundation \
    -framework VideoToolbox \
    -framework CoreMedia \
    -framework Foundation \
    MetalLUTProcessorEmbedded.swift \
    -o metal_lut_processor

echo "✓ Build complete!"
echo ""
echo "Executable: ./metal_lut_processor"
echo ""
echo "Usage:"
echo "  ./metal_lut_processor <input.mov> <output.mov> <lut.cube> <bitrate_mbps>"
echo ""
echo "Example:"
echo "  ./metal_lut_processor input/PANA3653.MOV output/test.MOV 'Sunset Hour.cube' 50"
echo ""
