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

// Must match EyeUniforms in VideoRenderer.swift (10 × float4 = 160 bytes).
struct EyeUniforms {
    float4 eye;      // x eyeAspect, y tan(half vertical lens FOV), z mode (0 flat, 1 world, 2 grid), w side (-1 left, +1 right, 0 mono)
    float4 lens;     // x lens-centre shift (height units), y k1, z k2, w distortion on
    float4 rot0;     // view → render rotation, column 0
    float4 rot1;     // column 1
    float4 rot2;     // column 2
    float4 eyePos;   // xyz eye position in the room (metres), w room brightness 0…1
    float4 screen;   // x half width, y half height, z distance (metres), w comfort frame on
    float4 video;    // x video aspect, y video alpha (fade on stalls), z zoom (flat mode), w has video
    float4 horizon;  // x cos(roll fix), y sin(roll fix), z pitch fix (half-heights), w floor height (metres, negative)
    float4 comfort;  // x vignette inner radius, y vignette on, z island mask (fraction of eye width), w scene fade
};

constant float3 kScreenOff = float3(0.035, 0.038, 0.045);
constant float3 kFrameColor = float3(0.30, 0.34, 0.42);

// local: -1…1 across the video rectangle (y up). Applies the horizon lock, then samples.
static float3 videoColor(float2 local, constant EyeUniforms& u, texture2d<float> tex, sampler s) {
    if (u.video.w < 0.5) { return kScreenOff; }
    float2 p = float2(local.x * u.video.x, local.y);      // isotropic: x in half-height units
    float2 r = float2(u.horizon.x * p.x - u.horizon.y * p.y,
                      u.horizon.y * p.x + u.horizon.x * p.y);
    r.y += u.horizon.z;
    float2 uv = float2(r.x / u.video.x * 0.5 + 0.5, 0.5 - r.y * 0.5);
    if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) { return kScreenOff * 0.5; }
    float3 c = tex.sample(s, uv).rgb;
    return mix(kScreenOff, c, clamp(u.video.y, 0.0, 1.0));
}

// Dark, still room with a faint floor grid: a stable reference for your balance sense.
static float3 roomColor(float3 ro, float3 rd, float brightness, float floorY) {
    float t = clamp(rd.y * 0.5 + 0.5, 0.0, 1.0);
    float3 col = mix(float3(0.012, 0.014, 0.020), float3(0.045, 0.050, 0.065), t);
    if (rd.y < -0.001) {
        float tf = (floorY - ro.y) / rd.y;
        float3 p = ro + rd * tf;
        float2 g = abs(fract(p.xz) - 0.5);                  // 0.5 on a grid line
        float2 w = fwidth(p.xz);
        float2 l = smoothstep(float2(0.5) - w * 1.5, float2(0.5), g);
        float line = max(l.x, l.y) * exp(-tf * 0.10);
        col = mix(float3(0.028, 0.030, 0.038), float3(0.17, 0.19, 0.24), line);
    }
    return col * brightness;
}

static float3 worldColor(float3 ro, float3 rd, constant EyeUniforms& u, texture2d<float> tex, sampler s) {
    float3 col = roomColor(ro, rd, u.eyePos.w, u.horizon.w);
    float hw = u.screen.x, hh = u.screen.y, d = u.screen.z;
    if (rd.z < -1e-4) {
        float t = (-d - ro.z) / rd.z;
        if (t > 0.0) {
            float3 p = ro + rd * t;
            float dx = fabs(p.x) - hw;
            float dy = fabs(p.y) - hh;
            if (dx <= 0.0 && dy <= 0.0) {
                col = videoColor(float2(p.x / hw, p.y / hh), u, tex, s);
            } else if (u.screen.w > 0.5 && max(dx, dy) < 0.012 * d) {
                col = kFrameColor;
            }
        }
    }
    return col;
}

// World-locked 10° grid at infinity, for the headset setup wizard.
static float3 gridColor(float3 rd) {
    float az = atan2(rd.x, -rd.z) * 57.29578;
    float el = asin(clamp(rd.y, -1.0, 1.0)) * 57.29578;
    float2 a = float2(az, el) / 10.0;
    float2 g = fabs(fract(a + 0.5) - 0.5);
    float2 w = fwidth(a);
    float2 l = 1.0 - smoothstep(w * 0.75, w * 1.75, g);
    float line = max(l.x, l.y);
    float3 col = float3(0.02, 0.02, 0.03) + float3(0.0, 0.70, 0.85) * line;
    bool onCross = (fabs(az) < 0.35 && fabs(el) < 5.0) || (fabs(el) < 0.35 && fabs(az) < 5.0);
    return onCross ? float3(1.0, 0.35, 0.2) : col;
}

fragment float4 eyeFragment(VOut in [[stage_in]],
                            texture2d<float> tex [[texture(0)]],
                            constant EyeUniforms& u [[buffer(0)]]) {
    constexpr sampler s(address::clamp_to_edge, filter::linear);

    // Dynamic Island: blank the same strip on the outer edge of BOTH eyes so they still match.
    float side = u.eye.w;
    if (side != 0.0 && u.comfort.z > 0.0) {
        float fromOuter = side < 0.0 ? (in.ndc.x + 1.0) * 0.5 : (1.0 - in.ndc.x) * 0.5;
        if (fromOuter < u.comfort.z) { return float4(0.0, 0.0, 0.0, 1.0); }
    }

    // q: position in the eye with uniform units (y spans -1..1, x spans -aspect..aspect).
    float aspect = u.eye.x;
    float2 q = float2(in.ndc.x * aspect, in.ndc.y);
    q.x -= u.lens.x;
    float2 q0 = q;

    if (u.lens.w > 0.5) {
        // Pre-distort with a barrel curve so the headset's pincushion lens straightens it out.
        float r2 = dot(q, q) / (1.0 + aspect * aspect); // 1.0 at the corners
        q *= 1.0 + u.lens.y * r2 + u.lens.z * r2 * r2;
    }

    float3 col;
    if (u.eye.z < 0.5) {
        // Flat: the picture fills the eye (letterboxed), fixed to your face.
        float va = u.video.x;
        float hw = aspect >= va ? va : aspect;
        float hh = aspect >= va ? 1.0 : aspect / va;
        hw *= u.video.z;
        hh *= u.video.z;
        float2 local = q / float2(hw, hh);
        if (fabs(local.x) <= 1.0 && fabs(local.y) <= 1.0) {
            col = videoColor(local, u, tex, s);
        } else {
            col = float3(0.0);
            if (u.screen.w > 0.5 && max(fabs(q.x) - hw, fabs(q.y) - hh) < 0.025) { col = kFrameColor; }
        }
    } else {
        float3 dv = normalize(float3(q.x * u.eye.y, q.y * u.eye.y, -1.0));
        float3x3 rot = float3x3(u.rot0.xyz, u.rot1.xyz, u.rot2.xyz);
        float3 rd = normalize(rot * dv);
        col = u.eye.z > 1.5 ? gridColor(rd) : worldColor(u.eyePos.xyz, rd, u, tex, s);
    }

    // Comfort vignette (fixed to your face): closes in while the drone moves or turns.
    if (u.comfort.y > 0.5) {
        float r = length(q0);
        float v = 1.0 - smoothstep(u.comfort.x, u.comfort.x + 0.45, r);
        col *= v;
    }
    col *= clamp(u.comfort.w, 0.0, 1.0);
    return float4(col, 1.0);
}
