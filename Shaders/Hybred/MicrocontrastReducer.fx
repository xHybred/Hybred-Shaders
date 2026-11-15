//+++++++++++++++++++++++++++++++++++++++++++++++++++++
// Microcontrast Reduction Shader v1.8 by Hybred
// Reduces a band of local contrast while preserving global luminance structure
// SDR only: luma is reduced in the display-encoded signal
// GitHub: https://github.com/xHybred/Hybred-Shaders/tree/main/Shaders
//+++++++++++++++++++++++++++++++++++++++++++++++++++++

#include "ReShade.fxh"

//+++++++++++++++++++++++++++++++++++++++++++++++++++++
// UI CONTROLS
//+++++++++++++++++++++++++++++++++++++++++++++++++++++

uniform float Strength <
    ui_type = "slider";
    ui_min = 0.0;
    ui_max = 1.0;
    ui_step = 0.05;
    ui_label = "Reduction Strength";
    ui_tooltip = "Portion of the detail band removed; 0 leaves the image untouched";
> = 0.45;

uniform float FineRadius <
    ui_type = "slider";
    ui_min = 0.0;
    ui_max = 3.0;
    ui_step = 0.25;
    ui_label = "Fine Radius (pixels)";
    ui_tooltip = "Inner radius of the detail band in output pixels; 0 removes all detail above the coarse radius";
> = 1.5;

uniform float Radius <
    ui_type = "slider";
    ui_min = 0.5;
    ui_max = 4.0;
    ui_step = 0.25;
    ui_label = "Coarse Radius (pixels)";
    ui_tooltip = "Outer radius of the detail band in output pixels; larger values include broader detail";
> = 2.75;

uniform bool ShowRemovedDetail <
    ui_label = "Show Removed Detail";
    ui_tooltip = "Shows the luma detail being removed; 50% gray is unchanged";
> = false;

//+++++++++++++++++++++++++++++++++++++++++++++++++++++
// SHADER
//+++++++++++++++++++++++++++++++++++++++++++++++++++++

float Luma(float3 rgb)
{
    return dot(rgb, float3(0.299, 0.587, 0.114));
}

float GaussianWeight(float2 offset, float sigma)
{
    return exp(-dot(offset, offset) / (2.0 * sigma * sigma));
}

// Sort the radii so crossing the sliders cannot invert the band.
float2 GetRadii()
{
    return float2(min(FineRadius, Radius), max(FineRadius, Radius));
}

// One pass keeps both blurs on the same taps and avoids intermediate render targets.
float3 PS_MicrocontrastReduce(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    float2 radii = GetRadii();
    float fine_sigma = max(radii.x, 0.01) * 0.4;
    float coarse_sigma = max(radii.y, 0.01) * 0.4;
    int fine_irad = int(ceil(radii.x));
    int coarse_irad = int(ceil(radii.y));
    float2 pixel = ReShade::PixelSize;

    float fine_sum = 0.0;
    float fine_wsum = 0.0;
    float coarse_sum = 0.0;
    float coarse_wsum = 0.0;

    for (int y = -coarse_irad; y <= coarse_irad; y++)
    {
        for (int x = -coarse_irad; x <= coarse_irad; x++)
        {
            float2 offset = float2(x, y);
            float luma = Luma(tex2D(ReShade::BackBuffer, uv + offset * pixel).rgb);
            float coarse_weight = GaussianWeight(offset, coarse_sigma);
            coarse_sum += luma * coarse_weight;
            coarse_wsum += coarse_weight;

            if (abs(x) <= fine_irad && abs(y) <= fine_irad)
            {
                float fine_weight = GaussianWeight(offset, fine_sigma);
                fine_sum += luma * fine_weight;
                fine_wsum += fine_weight;
            }
        }
    }

    float fine_blur = fine_sum / fine_wsum;
    float coarse_blur = coarse_sum / coarse_wsum;
    float removed = (fine_blur - coarse_blur) * Strength;

    if (ShowRemovedDetail)
        return saturate(0.5 + removed * 4.0);

    // A luma shift moves R, G and B by the same amount, so the original chroma survives untouched.
    float3 original = tex2D(ReShade::BackBuffer, uv).rgb;
    float3 result = original - removed;
    return max(result, 0.0);
}

//+++++++++++++++++++++++++++++++++++++++++++++++++++++
// TECHNIQUE
//+++++++++++++++++++++++++++++++++++++++++++++++++++++

technique MicrocontrastReducer
{
    pass
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_MicrocontrastReduce;
    }
}
