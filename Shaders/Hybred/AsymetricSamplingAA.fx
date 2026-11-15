//+++++++++++++++++++++++++++++++++++++++++++++++++++++
// Asymetric Sampling Anti-Aliasing v1.5 by Hybred
// Off-center sampling meant to exploit persistence of vision to reduce aliasing
// This is more effective the higher your FPS is. 120fps+ recommended
// GitHub: https://github.com/xHybred/Hybred-Shaders/tree/main/Shaders
//+++++++++++++++++++++++++++++++++++++++++++++++++++++

#include "ReShade.fxh"

uniform uint frame_count < source = "framecount"; >;

struct VSOUT { float4 vpos : SV_POSITION; float2 uv : TEXCOORD0; };

//+++++++++++++++++++++++++++++++++++++++++++++++++++++
// UI CONTROLS
//+++++++++++++++++++++++++++++++++++++++++++++++++++++

uniform float JitterAmount < \
    ui_label = "Noise Jitter Amount"; \
    ui_min = 0.0; \
    ui_max = 1.0; \
    ui_step = 0.05; \
    ui_type = "slider"; \
    ui_tooltip = "Maximum jitter radius in pixels. 0.5 samples the full pixel, 0.25 covers 25% of its area. Values above 0.5 add noise"; \
> = 0.45;

uniform float BlurAmount < \
    ui_label = "Edge Blur Amount"; \
    ui_min = 0.0; \
    ui_max = 1.0; \
    ui_step = 0.05; \
    ui_type = "slider"; \
    ui_tooltip = "Blur radius applied after jittering. 0 uses the jittered sample directly"; \
> = 0.40;

uniform float EdgeThreshold < \
    ui_label = "Bright Edge Detect"; \
    ui_min = 0.0; \
    ui_max = 0.5; \
    ui_step = 0.005; \
    ui_type = "slider"; \
    ui_tooltip = "Base edge detection threshold. Higher values leave more of the image alone"; \
> = 0.25;

uniform float ContrastPredicationRange < \
    ui_label = "Dark Edge Detect"; \
    ui_min = 0.0; \
    ui_max = 1.0; \
    ui_step = 0.05; \
    ui_type = "slider"; \
    ui_tooltip = "How much the threshold drops in dark areas. Higher values catch more dark edges"; \
> = 0.8;

uniform bool DetectColorEdges < \
    ui_label = "Detect Color-Only Edges"; \
    ui_tooltip = "Also treat large color changes with little brightness change as edges"; \
> = true;

uniform bool LowFramerateMode < \
    ui_label = "Low Frame Rate Mode"; \
    ui_tooltip = "Average four jittered samples per edge pixel. Reduces noise at low frame rates, costs about four times as much"; \
> = false;

uniform bool EdgeDebug < \
    ui_label = "Show Edge Mask"; \
    ui_tooltip = "Show detected edges as white"; \
> = false;

//+++++++++++++++++++++++++++++++++++++++++++++++++++++
// SHADER
//+++++++++++++++++++++++++++++++++++++++++++++++++++++

#define BUFFER_INFO float2(BUFFER_RCP_WIDTH, BUFFER_RCP_HEIGHT)
#define LUMA_WEIGHTS float3(2.0, 6.0, 1.0)
#define LUMA_NORM_WEIGHTS (LUMA_WEIGHTS / 9.0)
#define R2_SEQUENCE float2(0.754877666, 0.569840291)

// 8-bit gamma-encoded backbuffers need matching sRGB read and write views.
// Without the write view the shader outputs linear values and edges turn black.
#if (BUFFER_COLOR_SPACE == 1) && (BUFFER_COLOR_BIT_DEPTH <= 8)
#define ASAA_SRGB 1
#else
#define ASAA_SRGB 0
#endif

texture2D ColorTex : COLOR;
sampler2D sColorTex
{
	Texture = ColorTex;
	AddressU = Clamp; AddressV = Clamp;
	MipFilter = Point; MinFilter = Linear; MagFilter = Linear;
	SRGBTexture = ASAA_SRGB;
};

// Backbuffer has no mips. LOD 0 also keeps derivative use out of the discard path.
float3 SampleColor(float2 uv)
{
	return tex2Dlod(sColorTex, float4(uv, 0.0, 0.0)).rgb;
}

// Sin-free hash; stable at large coordinates and no short repeating cycle.
float2 Hash22(float2 p)
{
	float3 p3 = frac(float3(p, 0.0) * float3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return frac((p3.xx + p3.yz) * p3.zy);
}

void EdgeDetectionVS(
	in uint id : SV_VertexID,
	out float4 position : SV_Position,
	out float2 texcoord : TEXCOORD0,
	out float4 offset[2] : TEXCOORD1
)
{
	PostProcessVS(id, position, texcoord);
	offset[0] = mad(BUFFER_INFO.xyxy, float4(-1.0, 0.0, 0.0, -1.0), texcoord.xyxy);
	offset[1] = mad(BUFFER_INFO.xyxy, float4( 1.0, 0.0, 0.0,  1.0), texcoord.xyxy);
}

float Luma(float3 c)
{
	return saturate(dot(c, LUMA_NORM_WEIGHTS));
}

float EdgeDelta(float3 a, float3 b)
{
	float3 d = abs(a - b);
	float result = dot(d, LUMA_WEIGHTS);
	if (DetectColorEdges)
	{
		// Catch isoluminant edges the luma test misses.
		result = max(result, max(d.r, max(d.g, d.b)) * 3.0);
	}
	return result;
}

float3 BlurEdge(float2 sampleUV, float2 normalDir, float2 tangentDir)
{
	float3 center = SampleColor(sampleUV);
	float3 acrossA = SampleColor(sampleUV + normalDir);
	float3 acrossB = SampleColor(sampleUV - normalDir);
	float3 alongA = SampleColor(sampleUV + tangentDir);
	float3 alongB = SampleColor(sampleUV - tangentDir);
	return 0.40 * center
		+ 0.20 * (acrossA + acrossB)
		+ 0.10 * (alongA + alongB);
}

float3 BlurAt(float2 sampleUV, float2 normalDir, float2 tangentDir)
{
	float3 result;
	// All five taps would land on the same texel at zero radius.
	if (BlurAmount <= 0.0)
		result = SampleColor(sampleUV);
	else
		result = BlurEdge(sampleUV, normalDir, tangentDir);
	return result;
}

void PS_Main(in VSOUT i, out float3 o : SV_Target0, in float4 offset[2] : TEXCOORD1)
{
	float3 curr = SampleColor(i.uv);
	o = curr;

	float3 left = SampleColor(offset[0].xy);
	float3 top = SampleColor(offset[0].zw);
	float3 right = SampleColor(offset[1].xy);
	float3 bottom = SampleColor(offset[1].zw);

	float currLuma = Luma(curr);
	float leftLuma = Luma(left);
	float topLuma = Luma(top);
	float rightLuma = Luma(right);
	float bottomLuma = Luma(bottom);

	float brightT = max(EdgeThreshold, 1e-5);
	float darkT = max(EdgeThreshold * (1.0 - ContrastPredicationRange), 1e-5);
	float thresholdRange = brightT - darkT;

	// Dark side sets the threshold so both sides of a boundary trigger.
	float ld = EdgeDelta(curr, left) / (darkT + thresholdRange * min(currLuma, leftLuma));
	float td = EdgeDelta(curr, top) / (darkT + thresholdRange * min(currLuma, topLuma));
	float rd = EdgeDelta(curr, right) / (darkT + thresholdRange * min(currLuma, rightLuma));
	float bd = EdgeDelta(curr, bottom) / (darkT + thresholdRange * min(currLuma, bottomLuma));

	float edgeStrength = max(max(ld, td), max(rd, bd));

	// Soft cut at the threshold.
	float edge = smoothstep(0.75, 1.0, edgeStrength);

	if (EdgeDebug)
	{
		o = float3(edge, edge, edge);
		return;
	}

	if (edge <= 0.0)
		discard;

	if (BlurAmount <= 0.0 && JitterAmount <= 0.0)
	{
		o = curr;
		return;
	}

	// Follow the gradient. Tangent taps average along the edge, not across it.
	float2 normalDir = 0.0;
	float2 tangentDir = 0.0;
	if (BlurAmount > 0.0)
	{
		float2 gradient = float2(rightLuma - leftLuma, bottomLuma - topLuma);
		float len2 = dot(gradient, gradient);
		float2 dir = gradient * rsqrt(max(len2, 1e-10));
		// Horizontal fallback when luma is flat (color-only edges).
		dir += float2(1.0, 0.0) * step(len2, 1e-10);
		normalDir = dir * (BUFFER_PIXEL_SIZE * BlurAmount);
		tangentDir = float2(-normalDir.y, normalDir.x);
	}

	// R2 sequence with a per-pixel phase; less shimmer than white noise.
	float2 phase = Hash22(i.vpos.xy);
	float2 frameOffset = (float)frame_count * R2_SEQUENCE;
	float2 jitterRadius = BUFFER_PIXEL_SIZE * JitterAmount * 2.0;

	float3 blurred;
	if (LowFramerateMode)
	{
		blurred = 0.0;
		float2 sampleBase = phase + frameOffset * 4.0;
		[unroll]
		for (int s = 0; s < 4; s++)
		{
			float2 noise = frac(sampleBase + R2_SEQUENCE * (float)s);
			float2 sampleUV = i.uv + (noise - 0.5) * jitterRadius;
			blurred += BlurAt(sampleUV, normalDir, tangentDir);
		}
		blurred *= 0.25;
	}
	else
	{
		float2 noise = frac(phase + frameOffset);
		float2 sampleUV = i.uv + (noise - 0.5) * jitterRadius;
		blurred = BlurAt(sampleUV, normalDir, tangentDir);
	}

	o = lerp(curr, blurred, edge);
}

//+++++++++++++++++++++++++++++++++++++++++++++++++++++
// TECHNIQUE
//+++++++++++++++++++++++++++++++++++++++++++++++++++++

technique ASAA
{
	pass
	{
		VertexShader = EdgeDetectionVS;
		PixelShader = PS_Main;
		SRGBWriteEnable = ASAA_SRGB;
	}
}
