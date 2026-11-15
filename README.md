# Hybred Shaders

ReShade shaders for anti-aliasing, edge sharpening and microcontrast.

| Shader | What it does |
| --- | --- |
| [SMAA-ACE](Shaders/Hybred/SMAA-ACE.fx) | SMAA with a compute pass for the blend weights |
| [ASAA](Shaders/Hybred/AsymetricSamplingAA.fx) | Low-latency stochastic AA that samples the framebuffer off-center |
| [Edge Sharpen](Shaders/Hybred/EdgeSharpen.fx) | Sharpens edges only, with an optional pixelation mode |
| [Microcontrast Reducer](Shaders/Hybred/MicrocontrastReducer.fx) | Softens a band of harsh microcontrast from sharpening or upscaling |
| [MicroGrain](Shaders/Hybred/MicroGrain.fx) | Adds clumped grain to break up overly clean or synthetic texture |

## Installation

1. Copy `Shaders/Hybred` into `reshade-shaders/Shaders/Hybred`.
2. Copy `Textures` into `reshade-shaders/Textures`. SMAA-ACE needs `AreaTex.dds` and `SearchTex.dds`.
3. Enable the effects you want in the ReShade overlay.

Only SMAA-ACE needs the textures. The other shaders are standalone `.fx` files.

## SMAA-ACE

SMAA-ACE is SMAA with a compute pass. A pixel shader finds edges at full resolution. A compute shader then packs the edge pixels in each workgroup and calculates blend weights only for those. The final pass blends the result. Skipping the weight pass on non-edge pixels keeps the expensive part proportional to how much of the screen is actually aliased.

The compute path works on D3D11, D3D12, OpenGL and Vulkan, and it is the faster path on those APIs. ReShade has no compute support on D3D9 or D3D10, so use **SMAA-ACE (Pixel Fallback)** there. It produces the same result with the reference pixel-shader passes, just slower.

### Settings

- **Edge Threshold**: how large a color difference must be before a pixel counts as an edge. Lower it to catch softer edges; raise it if the shader starts smoothing textures or text. `0.070` is the default; the slider runs from `0.05` to `0.09`.
- **Max Search Steps** / **Max Diagonal Steps**: how far the shader looks along an edge. Higher values handle long, shallow edges better but cost more. Lower them at high resolution.
- **Corner Rounding**: how much sharp corners are rounded. `25` matches SMAA. Lower it if HUD corners look soft.
- **Low-Contrast Edges**: catches edges a fixed threshold misses. Costs about 40-55% more in the edge pass. Leave it off unless you need it.
- **CMAA Local Contrast** / **CMAA/SMAA Synergy**: refine the low-contrast detector. They do nothing unless Low-Contrast Edges is on.
- **Debug View**: `Edges` shows the edge mask, `Blend Weights` shows the calculated weights.
- HDR keeps its native encoding. The sRGB views are only used on 8-bit sRGB swap chains.

## Asymetric Sampling Anti-Aliasing (ASAA)

ASAA samples the framebuffer at a random point inside each pixel instead of at the pixel center. Successive frames blend by persistence of vision, so it looks smooth in motion without an accumulation buffer or motion vectors. It needs a high frame rate to work well; 120 fps or more is ideal.

Jitter is independent on both axes, so edges are sampled in every direction instead of only along the diagonal. The edge test also catches color changes with little brightness change, which a luma-only test misses.

### Settings

- **Noise Jitter Amount**: jitter radius in pixels. `0.5` samples the full pixel, `0.25` covers about 25% of its area. The default is `0.45`. Higher values give more anti-aliasing and more noise; lower values reduce both.
- **Edge Blur Amount**: blur radius applied after jittering. `0` uses the jittered sample directly. Raise it if edges still shimmer, lower it if the image looks too soft.
- **Detect Color-Only Edges**: treats saturated color boundaries as edges even when their brightness is similar. Turn it off if the shader starts affecting areas you want left alone.
- **Low Frame Rate Mode**: averages four jittered samples per edge pixel. Off by default, and costs about four times the edge work. Use it if you cannot hold a high frame rate and the noise bothers you.
- **Show Edge Mask**: shows detected edges as white. Useful when tuning the thresholds.

### Notes

- For single-player games, use [REST](https://github.com/4lex4nder/ReshadeEffectShaderToggler/releases) to keep the shader off the UI.
- Turn off the game's AA and TAA first. ASAA is meant to replace them. Running it over an already anti-aliased image re-samples smoothed edges and can make them look worse.
- Pair it with SMAA-ACE or CMAA2, and put ASAA above SMAA-ACE in the technique list. ReShade runs techniques top to bottom. I tested the order: ASAA then SMAA-ACE gives the best balance of sharpness and smooth edges; ASAA alone is sharper but noisier; SMAA-ACE alone softens thin features such as 1px grid lines; SMAA before ASAA produces harsh outlines. Sharpening after everything is optional.
- The default path is cheap. The five-tap blur only runs on detected edge pixels.
- **Cons:** does less on simple geometric edges.
- **Pros:** cleans up spurious pixels and aliasing on complex shapes where other post-process AA tends to struggle.

## Edge Sharpen

Sharpens edges instead of the whole image. Useful when you want outlines and edges to stand out without sharpening flat textures. It also has an optional pixelation mode that makes edges look aliased, as if the game had no AA. Either part can be used alone.

### Settings

- **Detection Threshold**: which edges are affected. Lower values catch more edges, higher values only touch strong ones.
- **Sample Radius**: how far the edge detector looks. Raise it for larger, softer edges; lower it for fine detail.
- **Sharpening** and **Pixelation**: independent. Set either to `0` to disable that part.
- **Show Detection Threshold**: shows which pixels are being processed. Useful while tuning.

## Microcontrast Reducer

Softens a band of microcontrast. Useful when forced sharpening or ML upscaling such as DLSS 4 makes textures look harsh or over-detailed. Detail between the two radii is reduced; finer and broader detail is left alone.

### Settings

- **Reduction Strength**: how much of the selected detail band is removed. `0.45` is the default, matched to DLSS with a sharpening pass against native 100%. Use `0.60` for the softer 130% supersampled look, and `0` for stock DLSS that does not need band reduction.
- **Fine Radius (pixels)**: inner edge of the detail band. Detail finer than this is left alone. `1.5` is the default; `0` turns the effect into a high-pass filter.
- **Coarse Radius (pixels)**: outer edge of the detail band. Detail broader than this is left alone. `2.75` is the default.
- **Show Removed Detail**: displays the luma detail being removed, with 50% gray as unchanged. Useful while tuning.

The radii are sorted automatically, so the effect still works if they cross. For stronger smoothing, widening the band to Fine `2.0` / Coarse `4.0` removes broader detail but can soften edges. Only luma is changed; chroma is left alone. The effect is meant for SDR output.

When using both shaders, run MicroGrain after this one.

## MicroGrain

Adds clumped luma grain to break up overly clean or synthetic texture, such as stock DLSS output. It is meant for surfaces; the mask keeps it out of the sky and deep shadows. Run it after Microcontrast Reducer when both are enabled.

### Settings

- **Micrograin Amount**: peak luma grain added to midtones. `0.015` is the default; it adds visible texture without making flat surfaces look sandy. `0` disables the effect.
- **Micrograin Size**: approximate size of the grain clumps in output pixels. `2` is the default; `1` is the finest, `2`-`4` get coarser.
- **Micrograin Detail Mask**: reduces grain where the image already has fine detail. `0.5` is the default; `0` applies grain everywhere.
- **Animated Micrograin**: changes the grain pattern each frame. On by default so the grain does not look fixed to the screen in motion. It can shimmer; disable it for a static pattern, though that can look stuck when moving.

The grain is soft value-noise clumps with a fine per-pixel component, rather than one-pixel dots or uniform sand. It is screen-space, and only luma is changed so chroma is left alone. The effect is meant for SDR output. MicroGrain is a standalone `.fx` file; if it is not loaded or its technique is disabled, it costs nothing at runtime.

If you used the old combined shader, update preset references from `MicroGrain@MicrocontrastReducer.fx` to `MicroGrain@MicroGrain.fx`. The grain settings now live under `[MicroGrain.fx]`; `MICROGRAIN=0` is no longer needed.

## Resources

If you need help, join my [personal Discord server](https://discord.com/invite/dc74er8TJF), the [Motion Clarity Discord](https://discord.gg/JcKNMmDdpT) or the [r/MotionClarity subreddit](https://www.reddit.com/r/MotionClarity/).

**Inspiration:** All code in this shader is original, but the ASAA idea came from [ShaderToy Stochastic anti-aliasing](https://www.shadertoy.com/view/mtXcDN) and [Gaussian anti-aliasing](https://github.com/bburrough/GaussianAntialiasing). Recreating either properly in ReShade is not possible without an addon, so my version is too different to call the same thing.

**Credits:** SMAA-ACE uses the original SMAA algorithm, area texture and search texture by Jorge Jimenez, Jose I. Echevarria, Tiago Sousa and Diego Gutierrez, released under the MIT license.

**License:** MIT, see [LICENSE](LICENSE).
