#include <metal_stdlib>
using namespace metal;

struct VOut {
    float4 position [[position]];
    float2 ndc;
};

// One oversized triangle that covers the whole viewport; no vertex buffer needed.
vertex VOut fullscreenVertex(uint vid [[vertex_id]]) {
    const float2 pos[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };
    VOut o;
    o.position = float4(pos[vid], 0.0, 1.0);
    o.ndc = pos[vid];
    return o;
}

// Must match EyeUniforms in VideoRenderer.swift (8 floats, 32 bytes).
struct EyeUniforms {
    float eyeAspect;    // viewport width / height
    float videoAspect;  // video width / height
    float zoom;         // >1 = bigger image
    float offsetX;      // horizontal image/lens centre shift, in "height units"
    float k1;           // barrel distortion coefficients
    float k2;
    float distortion;   // 1 = apply barrel distortion
    float pad;
};

fragment float4 eyeFragment(VOut in [[stage_in]],
                            texture2d<float> tex [[texture(0)]],
                            constant EyeUniforms& u [[buffer(0)]]) {
    constexpr sampler s(address::clamp_to_edge, filter::linear);

    // q: position in the eye with uniform units (y spans -1..1, x spans -aspect..aspect).
    float2 q = float2(in.ndc.x * u.eyeAspect, in.ndc.y);
    q.x -= u.offsetX;

    if (u.distortion > 0.5) {
        // Pre-distort with a barrel curve so the headset's pincushion lens straightens it out.
        float r2 = dot(q, q) / (1.0 + u.eyeAspect * u.eyeAspect); // 1.0 at the corners
        q *= 1.0 + u.k1 * r2 + u.k2 * r2 * r2;
    }

    // Fit the video inside the eye (letterbox), then apply zoom.
    float hw;
    float hh;
    if (u.eyeAspect >= u.videoAspect) {
        hh = 1.0;
        hw = u.videoAspect;
    } else {
        hw = u.eyeAspect;
        hh = u.eyeAspect / u.videoAspect;
    }
    hw *= u.zoom;
    hh *= u.zoom;

    float2 uv = float2(q.x / hw * 0.5 + 0.5, 0.5 - q.y / hh * 0.5);
    if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) {
        return float4(0.0, 0.0, 0.0, 1.0);
    }
    return float4(tex.sample(s, uv).rgb, 1.0);
}
