//
// LUTShader.metal
// GPU-accelerated 3D LUT application for video processing
// Optimized for Apple Silicon (M1/M2/M3/M4)
//

#include <metal_stdlib>
using namespace metal;

// Kernel function to apply 3D LUT to video frame
kernel void apply3DLUT(
    texture2d<float, access::read> inputTexture [[texture(0)]],
    texture2d<float, access::write> outputTexture [[texture(1)]],
    texture3d<float, access::sample> lutTexture [[texture(2)]],
    uint2 gid [[thread_position_in_grid]]
) {
    // Check bounds
    if (gid.x >= inputTexture.get_width() || gid.y >= inputTexture.get_height()) {
        return;
    }

    // Read input pixel (RGB)
    float4 inputColor = inputTexture.read(gid);

    // Create sampler for LUT texture (use linear interpolation for smooth gradients)
    constexpr sampler lutSampler(
        coord::normalized,
        address::clamp_to_edge,
        filter::linear
    );

    // Sample the 3D LUT
    // Input color (0-1) is used as 3D texture coordinate
    float3 lutCoord = inputColor.rgb;
    float4 outputColor = lutTexture.sample(lutSampler, lutCoord);

    // Preserve alpha channel
    outputColor.a = inputColor.a;

    // Write output
    outputTexture.write(outputColor, gid);
}

// Alternative kernel with tetrahedral interpolation for higher quality
// (more accurate than hardware trilinear interpolation)
kernel void apply3DLUT_Tetrahedral(
    texture2d<float, access::read> inputTexture [[texture(0)]],
    texture2d<float, access::write> outputTexture [[texture(1)]],
    texture3d<float, access::read> lutTexture [[texture(2)]],
    constant uint &lutSize [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= inputTexture.get_width() || gid.y >= inputTexture.get_height()) {
        return;
    }

    float4 inputColor = inputTexture.read(gid);
    float3 rgb = inputColor.rgb;

    // Scale to LUT dimensions
    float lutSizeF = float(lutSize - 1);
    float3 scaledRGB = rgb * lutSizeF;

    // Get base index
    uint3 baseIndex = uint3(floor(scaledRGB));

    // Clamp to LUT bounds
    baseIndex = clamp(baseIndex, uint3(0), uint3(lutSize - 2));

    // Fractional part for interpolation
    float3 frac = scaledRGB - float3(baseIndex);

    // Tetrahedral interpolation
    // This is more accurate than trilinear for 3D LUTs
    float3 result;

    // Read the 8 corners of the cube
    float3 c000 = lutTexture.read(baseIndex + uint3(0, 0, 0)).rgb;
    float3 c001 = lutTexture.read(baseIndex + uint3(0, 0, 1)).rgb;
    float3 c010 = lutTexture.read(baseIndex + uint3(0, 1, 0)).rgb;
    float3 c011 = lutTexture.read(baseIndex + uint3(0, 1, 1)).rgb;
    float3 c100 = lutTexture.read(baseIndex + uint3(1, 0, 0)).rgb;
    float3 c101 = lutTexture.read(baseIndex + uint3(1, 0, 1)).rgb;
    float3 c110 = lutTexture.read(baseIndex + uint3(1, 1, 0)).rgb;
    float3 c111 = lutTexture.read(baseIndex + uint3(1, 1, 1)).rgb;

    // Tetrahedral interpolation based on which tetrahedron we're in
    if (frac.r >= frac.g) {
        if (frac.g >= frac.b) {
            // R > G > B
            result = c000 + frac.r * (c100 - c000) + frac.g * (c110 - c100) + frac.b * (c111 - c110);
        } else if (frac.r >= frac.b) {
            // R > B > G
            result = c000 + frac.r * (c100 - c000) + frac.b * (c101 - c100) + frac.g * (c111 - c101);
        } else {
            // B > R > G
            result = c000 + frac.b * (c001 - c000) + frac.r * (c101 - c001) + frac.g * (c111 - c101);
        }
    } else {
        if (frac.b >= frac.g) {
            // B > G > R
            result = c000 + frac.b * (c001 - c000) + frac.g * (c011 - c001) + frac.r * (c111 - c011);
        } else if (frac.b >= frac.r) {
            // G > B > R
            result = c000 + frac.g * (c010 - c000) + frac.b * (c011 - c010) + frac.r * (c111 - c011);
        } else {
            // G > R > B
            result = c000 + frac.g * (c010 - c000) + frac.r * (c110 - c010) + frac.b * (c111 - c110);
        }
    }

    float4 outputColor = float4(result, inputColor.a);
    outputTexture.write(outputColor, gid);
}
