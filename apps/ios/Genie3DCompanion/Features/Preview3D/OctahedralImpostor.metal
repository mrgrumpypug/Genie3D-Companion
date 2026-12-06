#include <metal_stdlib>
using namespace metal;

struct ImpostorUniforms {
    float4 viewDirZoom;   // xyz = normalized viewDir, w = zoom
    float4 gridFlags;     // x = gridSize, y = hasNormals, z = texturesOn, w = materialMode
    float4 lightingAspect;// x = lightingMode, y = hasTint, z = aspectX, w = aspectY
    float4 tintColor;     // rgb = tintColor, w = unused
};

struct VertexOut {
    float4 position [[position]];
    float2 quadUV;        // 0..1 across viewport
};

vertex VertexOut impostorVertex(uint vid [[vertex_id]]) {
    float2 pos[4] = {
        float2(-1.0, -1.0),
        float2( 1.0, -1.0),
        float2(-1.0,  1.0),
        float2( 1.0,  1.0)
    };
    float2 uv[4] = {
        float2(0.0, 1.0),
        float2(1.0, 1.0),
        float2(0.0, 0.0),
        float2(1.0, 0.0)
    };
    VertexOut out;
    out.position = float4(pos[vid], 0.0, 1.0);
    out.quadUV = uv[vid];
    return out;
}

static inline float2 octEncode(float3 d) {
    float denom = abs(d.x) + abs(d.y) + abs(d.z);
    if (denom < 1e-6) return float2(0.0);
    float2 uv = float2(d.x, d.z) / denom;
    if (d.y < 0.0) {
        float2 wrapped = float2(
            (1.0 - abs(uv.y)) * (uv.x >= 0.0 ? 1.0 : -1.0),
            (1.0 - abs(uv.x)) * (uv.y >= 0.0 ? 1.0 : -1.0)
        );
        uv = wrapped;
    }
    return clamp(uv, -1.0, 1.0);
}

static inline float4 sampleCell(
    texture2d<float> tex,
    sampler smp,
    int2 cell,
    float2 localUV,
    float gridSize
) {
    float2 clampedCell = clamp(float2(cell), float2(0.0), float2(gridSize - 1.0));
    float2 cellUV = clamp(localUV, float2(0.004), float2(0.996));
    // Row 0 is bottom of GL FBO -> top-down Metal UV flips row index
    float atlasU = (clampedCell.x + cellUV.x) / gridSize;
    float atlasV = ((gridSize - 1.0 - clampedCell.y) + cellUV.y) / gridSize;
    return tex.sample(smp, float2(atlasU, atlasV));
}

fragment float4 impostorFragment(
    VertexOut in [[stage_in]],
    constant ImpostorUniforms& u [[buffer(0)]],
    texture2d<float> albedoTex [[texture(0)]],
    texture2d<float> normalTex [[texture(1)]]
) {
    constexpr sampler smp(coord::normalized, address::clamp_to_edge, filter::linear);

    float2 centered = (in.quadUV - 0.5) * u.lightingAspect.zw / max(u.viewDirZoom.w, 0.35) + 0.5;
    if (centered.x < 0.0 || centered.x > 1.0 || centered.y < 0.0 || centered.y > 1.0) {
        return float4(0.0);
    }

    float gridSize = u.gridFlags.x;
    float hasNormals = u.gridFlags.y;
    float texturesOn = u.gridFlags.z;
    float materialMode = u.gridFlags.w;
    float lightingMode = u.lightingAspect.x;
    float hasTint = u.lightingAspect.y;
    float3 viewDir = normalize(u.viewDirZoom.xyz);

    // Full-sphere octahedral grid lookup + barycentric 3-view blend
    float2 oct = octEncode(viewDir);
    float maxIdx = gridSize - 1.0;
    float2 gridPos = (oct * 0.5 + 0.5) * maxIdx;
    int2 i00 = int2(clamp(floor(gridPos), float2(0.0), float2(maxIdx)));
    int2 i11 = min(i00 + int2(1, 1), int2(int(maxIdx)));
    float2 f = clamp(gridPos - float2(i00), float2(0.0), float2(1.0));

    int2 c0 = i00;
    int2 c1;
    int2 c2 = i11;
    float w0, w1, w2;
    if (f.x > f.y) {
        c1 = int2(i11.x, i00.y);
        w0 = 1.0 - f.x;
        w1 = f.x - f.y;
        w2 = f.y;
    } else {
        c1 = int2(i00.x, i11.y);
        w0 = 1.0 - f.y;
        w1 = f.y - f.x;
        w2 = f.x;
    }

    float4 a0 = sampleCell(albedoTex, smp, c0, centered, gridSize);
    float4 a1 = sampleCell(albedoTex, smp, c1, centered, gridSize);
    float4 a2 = sampleCell(albedoTex, smp, c2, centered, gridSize);
    float4 albedo = a0 * w0 + a1 * w1 + a2 * w2;
    if (albedo.a < 0.04) {
        return float4(0.0);
    }
    albedo.rgb /= max(albedo.a, 0.001);

    float3 baseColor = albedo.rgb;
    if (texturesOn < 0.5 || materialMode == 1.0) {
        baseColor = float3(0.66, 0.69, 0.74);
    }
    if (hasTint > 0.5) {
        baseColor *= u.tintColor.rgb;
    }

    if (hasNormals > 0.5) {
        float4 n0 = sampleCell(normalTex, smp, c0, centered, gridSize);
        float4 n1 = sampleCell(normalTex, smp, c1, centered, gridSize);
        float4 n2 = sampleCell(normalTex, smp, c2, centered, gridSize);
        float4 nMix = n0 * w0 + n1 * w1 + n2 * w2;
        float3 N = normalize(nMix.rgb * 2.0 - 1.0);
        float3 V = viewDir;

        // Lighting presets: 0=studio, 1=soft, 2=dramatic
        float amb = lightingMode == 1.0 ? 0.55 : (lightingMode == 2.0 ? 0.16 : 0.34);
        float keyInt = lightingMode == 1.0 ? 0.62 : (lightingMode == 2.0 ? 1.25 : 0.92);
        float rimInt = lightingMode == 1.0 ? 0.25 : (lightingMode == 2.0 ? 0.72 : 0.45);

        float3 keyDir = normalize(float3(0.55, 0.72, 0.42));
        float3 rimDir = normalize(float3(-0.65, 0.40, -0.64));
        float3 H = normalize(keyDir + V);

        float ndl = max(dot(N, keyDir), 0.0);
        float rim = pow(1.0 - max(dot(N, V), 0.0), 2.5) * max(dot(N, rimDir) * 0.5 + 0.5, 0.0);

        float specPow = materialMode == 3.0 ? 64.0 : (materialMode == 2.0 ? 8.0 : 24.0);
        float specInt = materialMode == 3.0 ? 0.55 : (materialMode == 2.0 ? 0.04 : 0.16);
        float spec = pow(max(dot(N, H), 0.0), specPow) * specInt;

        float3 lit = baseColor * (amb + ndl * keyInt)
                   + float3(0.65, 0.55, 0.98) * (rim * rimInt)
                   + float3(1.0) * spec;
        return float4(clamp(lit, 0.0, 1.0) * albedo.a, albedo.a);
    }

    return float4(baseColor * albedo.a, albedo.a);
}
