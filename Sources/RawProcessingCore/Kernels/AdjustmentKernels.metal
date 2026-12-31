// Core Image kernels for AdjustmentPipeline (spec §7 Gate B1), replacing the
// deprecated CIKL `CIKernel(source:)`/`CIColorKernel(source:)` string kernels
// that used to live inline in AdjustmentPipeline.swift.
//
// Compiled into a `CoreImageKernels.metallib` resource by the `CompileMetalKernels`
// SwiftPM build plugin, which invokes `xcrun metal -fcikernel` /
// `xcrun metallib -cikernel` on this file -- NOT the `[[stitchable]]`
// attribute some newer Core Image Metal kernel examples use. Both were tried
// by hand: `[[stitchable]]` alone compiles, but a plain `metallib` link then
// treats every kernel function as dead code with nothing calling it and
// strips it, leaving `CIKernel.kernelNames(fromMetalLibraryData:)` empty.
// `-fcikernel`/`-cikernel` is what actually keeps the coreimage-namespaced
// functions in the library and resolvable by name at load time.
//
// Both `advancedToneCurve` and `hslAdjust` are declared `CIKernel`, not
// `CIColorKernel`, in AdjustmentPipeline.swift despite the latter originally
// (in its CIKL incarnation) being built via `CIColorKernel(source:)`: both
// kernels need a dependent texture read (a LUT lookup; a per-band weighted
// sample), which only a general kernel's `sampler` argument -- with
// `.sample()`/`.coord()`/`.transform()` -- supports. The CIKL predecessor's
// `CIColorKernel(source:)` apparently tolerated the same restriction it
// documents against, likely because `AdjustmentPipeline.applyHSL` always
// called the inherited `CIKernel.apply(extent:roiCallback:arguments:)`, not
// `CIColorKernel`'s own `apply(extent:arguments:)` overload -- an
// undocumented quirk not worth relying on again.
//
// Migrating this file: pixel-output equivalence against the CIKL originals
// was verified by hand (both kernels, 8 HSL bands, positive/negative
// hue/sat/lum, extended-range and achromatic pixels) before this file
// replaced them; see the AdjustmentPipelineTests/HSLAdjustmentsTests suites
// for the regression coverage that keeps it that way.

#include <CoreImage/CoreImage.h>
using namespace metal;

namespace {
    // GLSL-style floored modulo (what Core Image Kernel Language's `mod` did),
    // as opposed to Metal's `fmod`, which truncates toward zero and can return
    // negative values. The hue-wrap math below depends on the floored,
    // same-sign-as-divisor behaviour.
    inline float ci_mod(float x, float y) {
        return x - y * floor(x / y);
    }

/// Blends toward the selected hue at the source pixel's linear sRGB luminance.
inline float4 localSwatchTint(float4 pixel, float hue, float strength) {
    if (pixel.a <= 0.0 || strength == 0.0) { return pixel; }

    const float3 luminanceWeights = float3(0.2126, 0.7152, 0.0722);
    float luminance = dot(pixel.rgb, luminanceWeights) / pixel.a;
    if (luminance <= 0.0) { return pixel; }

    // Convert the saturated HSV swatch from display sRGB to linear RGB.
    float3 phase = fract(hue + float3(0.0, 2.0 / 3.0, 1.0 / 3.0));
    float3 swatch = clamp(abs(phase * 6.0 - 3.0) - 1.0, 0.0, 1.0);
    float3 linearSwatch = select(swatch / 12.92, pow((swatch + 0.055) / 1.055, 2.4), swatch > 0.04045);
    float swatchLuminance = dot(linearSwatch, luminanceWeights);

    // Scale chroma uniformly to fit the channel bounds without shifting luminance.
    // Allow additional headroom for pixels whose luminance is already above SDR white.
    float upperBound = 1.0 + 2.0 * max(luminance - 1.0, 0.0);
    float chromaScale = min(luminance / swatchLuminance, (upperBound - luminance) / (1.0 - swatchLuminance));
    float3 target = luminance + chromaScale * (linearSwatch - swatchLuminance);
    return float4(mix(pixel.rgb, target * pixel.a, strength), pixel.a);
}
} // namespace

extern "C" {
namespace coreimage {

float4 localColorOverlay(sample_t pixel, float hue, float strength) {
    return localSwatchTint(pixel, hue, strength);
}

float4 localGradientColors(sample_t pixel, sample_t ramp, float startHue, float startStrength, float endHue, float endStrength) {
    // As in localMaskWeight, premultiplied red carries the linear ramp.
    float t = clamp(ramp.r, 0.0, 1.0);
    float3 start = localSwatchTint(pixel, startHue, startStrength).rgb;
    float3 end = localSwatchTint(pixel, endHue, endStrength).rgb;
    return float4(mix(start, end, t), pixel.a);
}

/// Keeps a local effect's colour but restores the source pixel's alpha.
/// Both samples are premultiplied, so the colour is unpremultiplied first.
/// Callers guarantee the effect alpha is not below the source alpha, so a
/// zero effect alpha only occurs where the source is fully transparent.
float4 localRestoreAlpha(sample_t color, sample_t source) {
    float3 rgb = color.a > 0.0 ? color.rgb / color.a : float3(0.0);
    return float4(rgb * source.a, source.a);
}

/// Per-pixel 1D LUT lookup. `lut` packs three independently-composed tables
/// into one RGBA8 texture (R = Composite∘Red, G = Composite∘Green,
/// B = Composite∘Blue -- see `AdvancedToneCurveLUT.buildCombined` and
/// `AdjustmentPipeline.applyAdvancedToneCurve`), so one kernel pass samples
/// the same texture three times, once per channel, each reading a different
/// component (P3: per-channel curves, design spec §6.2/§8 step 4).
float4 advancedToneCurve(sampler image, sampler lut, float lutWidth) {
    float4 pixel = image.sample(image.coord());
    float lastIndex = lutWidth - 1.0;
    float2 lutSize = lut.size();
    // Only the table index is clamped -- it has to stay inside the 256-texel
    // texture -- while any extended-range excess is carried around the
    // lookup and added back afterwards. The pipeline works in extended-range
    // linear space, so a highlight at 1.5 must still read 1.5 after an
    // identity curve instead of being crushed into the LUT's own 0...1
    // domain.
    float rIn = clamp(pixel.r, 0.0, 1.0);
    float gIn = clamp(pixel.g, 0.0, 1.0);
    float bIn = clamp(pixel.b, 0.0, 1.0);
    float r = lut.sample(lut.transform(float2(rIn * lastIndex + 0.5, lutSize.y * 0.5))).r + (pixel.r - rIn);
    float g = lut.sample(lut.transform(float2(gIn * lastIndex + 0.5, lutSize.y * 0.5))).g + (pixel.g - gIn);
    float b = lut.sample(lut.transform(float2(bIn * lastIndex + 0.5, lutSize.y * 0.5))).b + (pixel.b - bIn);
    return float4(r, g, b, pixel.a);
}

/// One pass over all 8 bands per pixel, blending each band's hue/sat/lum
/// adjustment by `HSLKernelWeights`-equivalent triangular falloff (spec
/// §4.3). The falloff math is duplicated here rather than calling into
/// `HSLKernelWeights` -- the GPU kernel can't call Swift -- so any change to
/// the falloff shape must be made in both places; the unit tests on
/// `HSLKernelWeights` exist specifically to keep this constant correct even
/// though the kernel body itself can't be unit tested.
float4 hslAdjust(
    sampler image,
    float centers0, float centers1, float centers2, float centers3,
    float centers4, float centers5, float centers6, float centers7,
    float hues0, float hues1, float hues2, float hues3,
    float hues4, float hues5, float hues6, float hues7,
    float sats0, float sats1, float sats2, float sats3,
    float sats4, float sats5, float sats6, float sats7,
    float lums0, float lums1, float lums2, float lums3,
    float lums4, float lums5, float lums6, float lums7,
    float halfWidth
) {
    float4 pixel = image.sample(image.coord());
    float maxC = max(pixel.r, max(pixel.g, pixel.b));
    float minC = min(pixel.r, min(pixel.g, pixel.b));
    float delta = maxC - minC;
    float luma = (maxC + minC) * 0.5;

    // Achromatic pixels have no hue, and hue becomes numerically unstable
    // when chroma is below this same epsilon. Treating that fallback hue as
    // 0 incorrectly let the red/orange/magenta bands change neutral greys,
    // especially through the luminance control.
    if (delta <= 0.0001) { return pixel; }

    float hueDeg = 0.0;
    if (maxC == pixel.r) {
        hueDeg = 60.0 * ci_mod((pixel.g - pixel.b) / delta, 6.0);
    } else if (maxC == pixel.g) {
        hueDeg = 60.0 * (((pixel.b - pixel.r) / delta) + 2.0);
    } else {
        hueDeg = 60.0 * (((pixel.r - pixel.g) / delta) + 4.0);
    }
    if (hueDeg < 0.0) { hueDeg = hueDeg + 360.0; }

    float centers[8] = { centers0, centers1, centers2, centers3, centers4, centers5, centers6, centers7 };
    float hues[8] = { hues0, hues1, hues2, hues3, hues4, hues5, hues6, hues7 };
    float sats[8] = { sats0, sats1, sats2, sats3, sats4, sats5, sats6, sats7 };
    float lums[8] = { lums0, lums1, lums2, lums3, lums4, lums5, lums6, lums7 };

    float hueShift = 0.0;
    float satShift = 0.0;
    float lumShift = 0.0;
    float totalWeight = 0.0;
    for (int i = 0; i < 8; i++) {
        float rawDistance = abs(ci_mod(hueDeg, 360.0) - ci_mod(centers[i], 360.0));
        float distance = min(rawDistance, 360.0 - rawDistance);
        float weight = max(0.0, 1.0 - distance / halfWidth);
        hueShift += weight * hues[i];
        satShift += weight * sats[i];
        lumShift += weight * lums[i];
        totalWeight += weight;
    }

    // halfWidth is wide enough that no hue falls in a dead zone
    // (HSLKernelWeights.halfWidthDegrees), which means the 30-degree-apart
    // bands now overlap by more than 1.0 near their shared midpoints.
    // Renormalise there so the blend never amplifies past what a single band
    // at full strength would do; below 1.0 the weights are left alone, so a
    // lone band still falls off toward zero at its edge instead of being
    // stretched back up to full strength.
    if (totalWeight > 1.0) {
        hueShift /= totalWeight;
        satShift /= totalWeight;
        lumShift /= totalWeight;
    }

    // hue in degrees/100 keeps the shift in the same -1...1-ish order of
    // magnitude as sat/lum before they're applied as fractional adjustments
    // -- a 100-degree slider maps to roughly a 27-degree hue rotation,
    // consistent with the ±100 UI range meaning "full strength", not "spin
    // the hue wheel".
    float shiftedHue = ci_mod(hueDeg + hueShift * 0.27, 360.0);
    float newSat = clamp(1.0 + satShift / 100.0, 0.0, 2.0);
    float newLum = luma + (lumShift / 100.0) * 0.25;

    float c = delta * newSat;
    float x = c * (1.0 - abs(ci_mod(shiftedHue / 60.0, 2.0) - 1.0));
    float m = newLum - c * 0.5;
    float3 rgbPrime;
    if (shiftedHue < 60.0) { rgbPrime = float3(c, x, 0.0); }
    else if (shiftedHue < 120.0) { rgbPrime = float3(x, c, 0.0); }
    else if (shiftedHue < 180.0) { rgbPrime = float3(0.0, c, x); }
    else if (shiftedHue < 240.0) { rgbPrime = float3(0.0, x, c); }
    else if (shiftedHue < 300.0) { rgbPrime = float3(x, 0.0, c); }
    else { rgbPrime = float3(c, 0.0, x); }

    // Deliberately unclamped: the working space is extended-range linear,
    // and clamping here destroyed highlight headroom that later stages --
    // vignette darkening, the final output transform -- are supposed to be
    // able to pull back. For a neutral band this reconstruction is an exact
    // round-trip, so an input channel above 1.0 comes back out above 1.0.
    return float4(rgbPrime + m, pixel.a);
}

/// Black & White mixer (P4): collapses each pixel to a single luminance
/// value, weighted by how much each of the 8 hue bands' `mix` amount applies
/// to that pixel's own hue -- same triangular falloff weighting as
/// `hslAdjust` above (kept in sync with `HSLKernelWeights`, same reasoning as
/// that kernel's own comment), reused here for a different output rather
/// than duplicated because the *shape* of "how much does this pixel belong to
/// the red band" is identical; only what happens with that weight differs.
float4 monochromeMixer(
    sampler image,
    float centers0, float centers1, float centers2, float centers3,
    float centers4, float centers5, float centers6, float centers7,
    float mix0, float mix1, float mix2, float mix3,
    float mix4, float mix5, float mix6, float mix7,
    float halfWidth
) {
    float4 pixel = image.sample(image.coord());
    float maxC = max(pixel.r, max(pixel.g, pixel.b));
    float minC = min(pixel.r, min(pixel.g, pixel.b));
    float delta = maxC - minC;
    // Rec.709 luma -- matches the luminance weighting `applyColorGrading` and
    // `applySplitToning` already use in Swift, unlike `hslAdjust`'s own
    // lightness metric `(maxC + minC) * 0.5`, which is a different, cheaper
    // convention that tool doesn't need to share with a grayscale conversion.
    float luma = pixel.r * 0.2126 + pixel.g * 0.7152 + pixel.b * 0.0722;

    float mixShift = 0.0;
    if (delta > 0.0001) {
        float hueDeg = 0.0;
        if (maxC == pixel.r) {
            hueDeg = 60.0 * ci_mod((pixel.g - pixel.b) / delta, 6.0);
        } else if (maxC == pixel.g) {
            hueDeg = 60.0 * (((pixel.b - pixel.r) / delta) + 2.0);
        } else {
            hueDeg = 60.0 * (((pixel.r - pixel.g) / delta) + 4.0);
        }
        if (hueDeg < 0.0) { hueDeg = hueDeg + 360.0; }

        float centers[8] = { centers0, centers1, centers2, centers3, centers4, centers5, centers6, centers7 };
        float mix[8] = { mix0, mix1, mix2, mix3, mix4, mix5, mix6, mix7 };
        float totalWeight = 0.0;
        for (int i = 0; i < 8; i++) {
            float rawDistance = abs(ci_mod(hueDeg, 360.0) - ci_mod(centers[i], 360.0));
            float distance = min(rawDistance, 360.0 - rawDistance);
            float weight = max(0.0, 1.0 - distance / halfWidth);
            mixShift += weight * mix[i];
            totalWeight += weight;
        }
        if (totalWeight > 1.0) { mixShift /= totalWeight; }
    }
    // Achromatic pixels (delta <= epsilon) keep mixShift at 0 -- a neutral
    // grey has no hue for any band to act on, so it always maps straight to
    // its own luma, same "no hue means no band applies" rule `hslAdjust`
    // enforces via its early return.

    // Deliberately not upper-clamped, same extended-range reasoning as
    // `hslAdjust`'s own final return -- only the physically meaningless
    // negative-luma case is clamped away.
    float gray = max(luma * (1.0 + mixShift / 100.0), 0.0);
    return float4(gray, gray, gray, pixel.a);
}

/// Professional preview overlay for highlight clipping (red), shadow clipping (blue), and gamut warning (yellow).
float4 professionalPreviewOverlay(
    sample_t pixel,
    float showHighlightClipping,
    float showShadowClipping,
    float showGamutWarning
) {
    if (showHighlightClipping > 0.5 && (pixel.r >= 0.99 || pixel.g >= 0.99 || pixel.b >= 0.99)) {
        return float4(1.0, 0.0, 0.0, pixel.a);
    }
    if (showShadowClipping > 0.5 && (pixel.r <= 0.01 && pixel.g <= 0.01 && pixel.b <= 0.01)) {
        return float4(0.0, 0.2, 1.0, pixel.a);
    }
    if (showGamutWarning > 0.5 && (pixel.r > 1.0 || pixel.g > 1.0 || pixel.b > 1.0 || pixel.r < 0.0 || pixel.g < 0.0 || pixel.b < 0.0)) {
        return float4(1.0, 1.0, 0.0, pixel.a);
    }
    return pixel;
}

float4 localLuminanceRange(sample_t pixel, float lower, float upper, float feather) {
    const float luma = pixel.a > 0.0f
        ? dot(pixel.rgb, float3(0.2126f, 0.7152f, 0.0722f)) / pixel.a : 0.0f;

    // Keep full coverage inside the selected range. Feather softens the two
    // shoulders outside it. The domain endpoints leave that side unrestricted.
    float lowWeight = 1.0f;
    if (lower > 0.0f) {
        lowWeight = feather > 0.0f
            ? smoothstep(max(0.0f, lower - feather), lower, luma)
            : step(lower, luma);
    }
    float highWeight = 1.0f;
    if (upper < 1.0f) {
        highWeight = feather > 0.0f
            ? 1.0f - smoothstep(upper, min(1.0f, upper + feather), luma)
            : step(luma, upper);
    }
    const float weight = lowWeight * highWeight;
    return float4(weight, weight, weight, 1.0f);
}

/// The dots from one point of a mask stroke to the next, evenly spaced. The
/// last dot is the next point. The first point is not drawn again. The result
/// equals one radial gradient per dot, each composited over the one before.
/// `ends` holds both centers, `radii` the radius at each, and `feather` the
/// soft share of the radius.
float4 localBrushSegment(float4 ends, float2 radii, float count, float feather, destination dest) {
    const float2 step = (ends.zw - ends.xy) / count;
    const float2 offset = dest.coord() - ends.xy;
    const float spacing = length(step);
    const float nearest = dot(offset, step) / (spacing * spacing);
    const float reach = max(radii.x, radii.y) / spacing;
    const float last = min(floor(nearest + reach), count);
    float uncovered = 1.0f;
    for (float index = max(ceil(nearest - reach), 1.0f); index <= last; index += 1.0f) {
        const float radius = mix(radii.x, radii.y, index / count);
        const float edge = max(feather * radius, 0.5f);
        uncovered *= 1.0f - clamp((radius - distance(offset, step * index)) / edge, 0.0f, 1.0f);
    }
    return float4(1.0f - uncovered);
}

// Mask generators can emit opaque gray or premultiplied white with coverage
// in alpha. In both cases the premultiplied red channel carries coverage.
float4 localMaskWeight(sample_t mask, float inverted) {
    const float coverage = clamp(mask.r, 0.0f, 1.0f);
    const float weight = inverted > 0.5f ? 1.0f - coverage : coverage;
    return float4(weight, weight, weight, 1.0f);
}

float4 combineLocalMaskWeights(sample_t left, sample_t right, float operation) {
    const float a = clamp(left.r, 0.0f, 1.0f);
    const float b = clamp(right.r, 0.0f, 1.0f);
    float weight = max(a, b);
    if (operation == 1.0f) {
        weight = a * (1.0f - b);
    } else if (operation == 2.0f) {
        weight = a * b;
    }
    return float4(weight, weight, weight, 1.0f);
}

} // namespace coreimage
} // extern "C"

namespace {
    // Log luminance expands shadow contrast while keeping bright guides bounded.
    float skyGuide(float4 pixel) {
        const float3 weights(0.2126, 0.7152, 0.0722);
        float luminance = clamp(dot(pixel.rgb, weights), 0.0, 1.0);
        return log2(1.0 + 31.0 * luminance) / 5.0;
    }
}

extern "C" {
namespace coreimage {

float4 skyGuidedMoments(sample_t guide, sample_t mask) {
    float i = skyGuide(guide);
    return float4(i, i * i, i * mask.r, 1.0);
}

float4 skyGuidedCoefficients(sample_t moments, sample_t meanMask, float epsilon) {
    float meanI = moments.r;
    float meanP = meanMask.r;
    float variance = max(0.0, moments.g - meanI * meanI);
    float a = (moments.b - meanI * meanP) / (variance + epsilon);
    float b = meanP - a * meanI;
    return float4(a, b, 0.0, 1.0);
}

float4 skyGuidedReconstruction(sample_t coefficients, sample_t guide, sample_t coarse, sample_t band) {
    float alpha = coarse.r;
    if (band.r > 0.0) {
        float reconstructed = clamp(coefficients.r * skyGuide(guide) + coefficients.g, 0.0, 1.0);
        alpha = mix(alpha, reconstructed, clamp(band.r, 0.0, 1.0));
    }
    return float4(alpha, alpha, alpha, 1.0);
}

} // namespace coreimage
} // extern "C"

namespace {
    // Noise reduction mixes in a perceptual space. Mixing luminance in linear
    // light changes how strong the colour noise looks. Values outside 0...1
    // keep their sign.
    float3 perceptual(float3 v) { return sign(v) * pow(abs(v), 1.0 / 2.2); }
    float3 linearLight(float3 v) { return sign(v) * pow(abs(v), 2.2); }

    // CINoiseReduction also filters alpha, and at transparent edges its result
    // goes below 0 and above 1. Dividing by such an alpha gives huge values.
    float3 perceptualColor(float4 pixel) {
        return pixel.a > 0.01 ? perceptual(pixel.rgb / pixel.a) : float3(0.0);
    }
    float4 premultiplied(float3 color, float alpha) {
        alpha = clamp(alpha, 0.0, 1.0);
        return float4(linearLight(color) * alpha, alpha);
    }
}

extern "C" {
namespace coreimage {

float4 noiseReductionBlend(sample_t from, sample_t to, float amount) {
    float3 mixed = mix(perceptualColor(from), perceptualColor(to), amount);
    return premultiplied(mixed, mix(from.a, to.a, amount));
}

/// Luminance of the first image with the colour of the second.
float4 noiseReductionCombine(sample_t luminance, sample_t color) {
    const float3 weights(0.299, 0.587, 0.114);
    float3 l = perceptualColor(luminance);
    float3 c = perceptualColor(color);
    // The shift must not push a channel below zero when neither input is.
    float3 mixed = max(c + dot(l - c, weights), min(min(l, c), 0.0));
    return premultiplied(mixed, color.a);
}

} // namespace coreimage
} // extern "C"
