//+++++++++++++++++++++++++++++++++++++++++++++++++++++
// MicroGrain Shader v1.0 by Hybred
// Adds clumped luma grain to break up overly clean or synthetic texture
// Run after MicrocontrastReducer when using both
// SDR only: grain is added in the display-encoded signal
// GitHub: https://github.com/xHybred/Hybred-Shaders/tree/main/Shaders
//+++++++++++++++++++++++++++++++++++++++++++++++++++++

#include "ReShade.fxh"

//+++++++++++++++++++++++++++++++++++++++++++++++++++++
// UI CONTROLS
//+++++++++++++++++++++++++++++++++++++++++++++++++++++

uniform float GrainAmount <
    ui_type = "slider";
    ui_min = 0.0;
    ui_max = 0.03;
    ui_step = 0.001;
    ui_label = "Micrograin Amount";
    ui_tooltip = "Peak luma grain added to midtones; 0 leaves the image untouched";
> = 0.015;

uniform float GrainSize <
    ui_type = "slider";
    ui_min = 1.0;
    ui_max = 4.0;
    ui_step = 1.0;
    ui_label = "Micrograin Size (pixels)";
    ui_tooltip = "Approximate size of the grain clumps in output pixels";
> = 2.0;

uniform float GrainDetailMask <
    ui_type = "slider";
    ui_min = 0.0;
    ui_max = 1.0;
    ui_step = 0.05;
    ui_label = "Micrograin Detail Mask";
    ui_tooltip = "Reduces grain where the image already has fine detail; 0 applies grain everywhere";
> = 0.5;

uniform bool AnimatedGrain <
    ui_label = "Animated Micrograin";
    ui_tooltip = "Changes the grain pattern each frame; keeps it from looking fixed in motion, but can shimmer";
> = true;

//+++++++++++++++++++++++++++++++++++++++++++++++++++++
// SHADER
//+++++++++++++++++++++++++++++++++++++++++++++++++++++

uniform int FrameCount < source = "framecount"; >;

float Luma(float3 rgb)
{
    return dot(rgb, float3(0.299, 0.587, 0.114));
}

// Hash without sine. Static grain reuses the same screen-space pattern each frame.
float GrainHash(float2 pixel)
{
    pixel = frac(pixel * float2(0.1031, 0.1030));
    pixel += dot(pixel, pixel + 33.33);
    return frac(pixel.x * pixel.y);
}

// Value noise clumps the grain instead of leaving it at one hash per pixel.
float GrainNoise(float2 pixel)
{
    float2 cell = floor(pixel);
    float2 f = frac(pixel);
    f = f * f * (3.0 - 2.0 * f);

    float a = GrainHash(cell);
    float b = GrainHash(cell + float2(1.0, 0.0));
    float c = GrainHash(cell + float2(0.0, 1.0));
    float d = GrainHash(cell + float2(1.0, 1.0));

    return lerp(lerp(a, b, f.x), lerp(c, d, f.x), f.y);
}

// Local high-pass so grain can avoid areas that already have texture.
// A cross is enough for the soft mask and saves four taps over a 3x3 box.
float GrainDetail(float2 uv, float luma)
{
    float2 pixel = ReShade::PixelSize;
    float sum = luma;

    sum += Luma(tex2D(ReShade::BackBuffer, uv + float2( pixel.x, 0.0)).rgb);
    sum += Luma(tex2D(ReShade::BackBuffer, uv + float2(-pixel.x, 0.0)).rgb);
    sum += Luma(tex2D(ReShade::BackBuffer, uv + float2(0.0,  pixel.y)).rgb);
    sum += Luma(tex2D(ReShade::BackBuffer, uv + float2(0.0, -pixel.y)).rgb);

    return abs(luma - sum / 5.0);
}

float3 PS_MicroGrain(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    float3 original = tex2D(ReShade::BackBuffer, uv).rgb;
    if (GrainAmount <= 0.0)
        return original;

    float luma = Luma(original);

    // Keep grain out of the sky and deep shadows; the target is surface texture.
    float luma_mask = smoothstep(0.01, 0.06, luma) * (1.0 - smoothstep(0.55, 0.85, luma));

    float detail_mask = 1.0;
    if (GrainDetailMask > 0.0)
    {
        float detail = GrainDetail(uv, luma);
        detail_mask = 1.0 - GrainDetailMask * smoothstep(0.01, 0.05, detail);
    }

    float2 frame_offset = AnimatedGrain ? float2(FrameCount * 17.0, FrameCount * 31.0) : 0.0;
    float2 grain_pos = pos.xy / max(GrainSize, 1.0) + frame_offset;

    // Keep some per-pixel detail in the clumps, otherwise the grain reads as coarse sand.
    float coarse_noise = GrainNoise(grain_pos);
    float fine_noise = GrainHash(pos.xy + frame_offset);
    float noise = lerp(coarse_noise, fine_noise, 0.5) * 2.0 - 1.0;
    float grain = noise * GrainAmount * luma_mask * detail_mask;

    // A luma shift moves R, G and B by the same amount, so chroma survives.
    return max(original + grain, 0.0);
}

//+++++++++++++++++++++++++++++++++++++++++++++++++++++
// TECHNIQUE
//+++++++++++++++++++++++++++++++++++++++++++++++++++++

technique MicroGrain
{
    pass
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_MicroGrain;
    }
}
