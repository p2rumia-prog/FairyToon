// FairyToon wet surface: UV-stable soak front, normal-weighted rain, and flipbook rain streaks. Original implementation.
#ifndef FAIRYTOON_WET_INCLUDED
#define FAIRYTOON_WET_INCLUDED

// One active character, written by FairyToonWetness. These are deliberately not material properties.
float4 _FT_Wet0; // world soak line, wetness, current water surface (or -1e5), seconds since leaving
float4 _FT_Wet1; // rain wetness, edge width in metres, reserved, reserved
float4 _FT_WetDebug; // lab ablation, all 0 normally: x no water specular, y no haze loss, z no trails, w no step-1 darkening / smoothness

TEXTURE2D(_FT_WetRainMask);
TEXTURE2D(_FT_WetRainNormal);
float4 _FT_WetRain0; // x metres per tile, y frames per second, z darken, w water level
float4 _FT_WetRain1; // x normal strength, y normal opacity, z gloss opacity, w 1 if textures are bound
float4 _FT_WetRootPos;     // xyz character root position
float4 _FT_WetRootRight;   // xyz character root right (unit)
float4 _FT_WetRootForward; // xyz character root forward (unit)

float FairyToonWetHash(float2 p)
{
    float3 h = frac(float3(p.x, p.y, p.x) * 0.1031);
    h += dot(h, h.yzx + 33.33);
    return frac((h.x + h.y) * h.z);
}

float FairyToonWetNoise(float2 uv)
{
    float2 p = uv * 64.0;
    float2 cell = floor(p);
    float2 f = frac(p);
    f = f * f * (3.0 - 2.0 * f);
    return lerp(lerp(FairyToonWetHash(cell), FairyToonWetHash(cell + float2(1, 0)), f.x),
                lerp(FairyToonWetHash(cell + float2(0, 1)), FairyToonWetHash(cell + 1.0), f.x), f.y);
}

half FairyToonWetMask(float3 positionWS, float3 N, float2 uv, out half edge)
{
    edge = 0.0;
    if (_FT_Wet0.y <= 0.0 && _FT_Wet1.x <= 0.0) return 0.0;
    float jitter = (FairyToonWetNoise(uv) * 2.0 - 1.0) * _WetEdgeNoise;
    float soakLine = _FT_Wet0.x;
    float w = max(_FT_Wet1.y, 0.001);
    float y = positionWS.y + jitter;
    half below = 1.0 - smoothstep(soakLine - w, soakLine + w, y);
    half soak = saturate(below * _FT_Wet0.y * (1.0 + _WetPorosity));
    half rain = _FT_Wet1.x * lerp(0.6, 1.0, saturate(N.y * 0.5 + 0.5));
    // A narrow smooth band just below the front; rain alone never paints a horizontal edge.
    float front = (y - (soakLine - w * 0.5)) / w;
    edge = exp2(-4.0 * front * front) * below * soak;
    return saturate(max(soak, rain));
}

void FairyToonApplyWet(inout FairyToonSurface s, float2 uv0)
{
    half edge;
    s.wet = FairyToonWetMask(s.positionWS, s.N, uv0, edge);
    if (s.wet <= 0.0) return;
    half gray = FairyToonGray(s.albedo);
    half3 dark = saturate(lerp(gray, s.albedo, _WetSaturation)) * (1.0 - _WetDarken);
    half step1 = _FT_WetDebug.w > 0.5 ? 0.0 : 1.0;
    s.albedo = lerp(s.albedo, dark, s.wet * lerp(0.25, 1.0, _WetPorosity) * step1);
    s.albedo *= 1.0 - edge * _WetEdgeDarken * step1;
}

// ---------------------------------------------------------------------------------------------------------------------
// Step 2: animated flipbook rain streaks projected biplanarly in the character root's frame.
// Forward / SeeThroughHair only. Outline keeps the inexpensive step-1 global darkening above.
void FairyToonApplyWetDetails(inout FairyToonSurface s, float2 uv0)
{
    s.wetRain = 0.0;
    s.wetAlong = 0.0;
    s.wetShine = 0.0;
    // Compute continuous UV gradients before any per-pixel early-out so frac() wraps and frame switches never pop mips.
    float tileMetres = max(_FT_WetRain0.x, 1e-3);
    float3 d = s.positionWS - _FT_WetRootPos.xyz;
    float2 uvF = float2(dot(d, _FT_WetRootRight.xyz), d.y) / tileMetres;
    float2 uvS = float2(dot(d, _FT_WetRootForward.xyz), d.y) / tileMetres;
    float2 tc = float2(0.125, 0.125);
    float2 ddxF = ddx(uvF * tc), ddyF = ddy(uvF * tc);
    float2 ddxS = ddx(uvS * tc), ddyS = ddy(uvS * tc);
    if (s.wet <= 0.0 || _FT_WetRain1.w < 0.5 || _FT_WetDebug.z > 0.5) return;

    float soakFresh = saturate(_FT_Wet0.y) * saturate(1.0 - _FT_Wet0.w / 8.0);
    float aboveWater = saturate((s.positionWS.y - _FT_Wet0.z) / 0.003);
    float intensity = max(_FT_Wet1.x, soakFresh) * aboveWater * saturate(_WetRainAmount);
    if (intensity <= 0.0) return;

    float3 right = _FT_WetRootRight.xyz;
    float3 forward = _FT_WetRootForward.xyz;
    float dF = dot(s.N, forward);
    float dS = dot(s.N, right);
    float wF = pow(abs(dF), 4.0);
    float wS = pow(abs(dS), 4.0);
    float wSum = wF + wS;
    if (wSum > 1e-6) { wF /= wSum; wS /= wSum; } else { wF = 0.5; wS = 0.5; }
    float coverage = saturate((abs(dF) + abs(dS)) * 1.5);

    // 8x8 flipbook, InvertX = 0, InvertY = 1 (matching ShaderGraph Flipbook node).
    float tile = fmod(floor(_Time.y * max(_FT_WetRain0.y, 0.0)), 64.0);
    float base = floor((tile + 0.5) * tc.x);
    float ty = abs(8.0 - (base + 1.0));
    float tx = tile - 8.0 * base;
    float2 tileOffset = float2(tx, ty);

    float2 flipF = (frac(uvF) + tileOffset) * tc;
    float2 flipS = (frac(uvS) + tileOffset) * tc;
    float mRawF = SAMPLE_TEXTURE2D_GRAD(_FT_WetRainMask, sampler_ft_trilinear_repeat, flipF, ddxF, ddyF).r;
    float mRawS = SAMPLE_TEXTURE2D_GRAD(_FT_WetRainMask, sampler_ft_trilinear_repeat, flipS, ddxS, ddyS).r;

    float waterLevel = max(_FT_WetRain0.w, 0.0);
    float outMax = 1.0 + saturate(waterLevel - 0.1) * 50.0;
    float levelScale = saturate(waterLevel * 10.0);
    float mF = levelScale * saturate(mRawF * mRawF * outMax);
    float mS = levelScale * saturate(mRawS * mRawS * outMax);

    float maskF = mF * wF * coverage * intensity;
    float maskS = mS * wS * coverage * intensity;
    float mask = saturate(maskF + maskS);

    float3 nF = UnpackNormal(SAMPLE_TEXTURE2D_GRAD(_FT_WetRainNormal, sampler_ft_trilinear_repeat, flipF, ddxF, ddyF));
    float3 nS = UnpackNormal(SAMPLE_TEXTURE2D_GRAD(_FT_WetRainNormal, sampler_ft_trilinear_repeat, flipS, ddxS, ddyS));
    float3 up = float3(0.0, 1.0, 0.0);
    float3 nDelta = (nF.x * right + nF.y * up) * maskF + (nS.x * forward + nS.y * up) * maskS;
    s.N = SafeNormalize(s.N + nDelta * (_FT_WetRain1.x * saturate(_FT_WetRain1.y)));

    half darken = saturate(_FT_WetRain0.z);
    s.albedo *= 1.0 - mask * darken;
    #if defined(_SURFACE_TYPE_TRANSPARENT)
        s.alpha = lerp(s.alpha, 1.0, mask * darken * saturate(s.alpha * 8.0));
    #endif

    s.wetRain = mask;
    s.wetShine = mask * saturate(_FT_WetRain1.z);
    float3 along = float3(0.0, -1.0, 0.0) - s.N * (-s.N.y);
    s.wetAlong = dot(along, along) > 1e-6 ? normalize(along) : 0.0;
}

float FairyToonWetFresnel(float cosine)
{
    float grazing = 1.0 - saturate(cosine);
    return 0.02 + 0.98 * grazing * grazing * grazing * grazing * grazing;
}

// Anisotropic GGX, no 1/pi, correlated Smith visibility, the existing D*vis <= 20 clamp. G: the long (stretched) axis.
float FairyToonWetGGX(float3 N, float3 G, float3 V, float3 L, float acrossRoughness, float alongRoughness)
{
    G = G - N * dot(G, N);
    G = dot(G, G) > 1e-6 ? normalize(G) : SafeNormalize(cross(N, float3(1, 0, 0)));
    float3 T = SafeNormalize(cross(G, N));
    float3 H = SafeNormalize(V + L);
    float NoL = saturate(dot(N, L)), NoV = max(saturate(dot(N, V)), 0.0001);
    float NoH = saturate(dot(N, H));
    float ax = max(acrossRoughness, 0.0025), ay = max(alongRoughness, 0.0025);
    float3 scaledH = float3(dot(T, H) / ax, dot(G, H) / ay, NoH);
    float d = max(dot(scaledH, scaledH), 1e-6);
    float D = 1.0 / max(ax * ay * d * d, 1e-12);
    float lambdaV = length(float3(ax * dot(T, V), ay * dot(G, V), NoV));
    float lambdaL = length(float3(ax * dot(T, L), ay * dot(G, L), NoL));
    float vis = 0.5 / max(NoL * lambdaV + NoV * lambdaL, 1e-5);
    return min(max(D * vis - 6e-5, 0.0), 20.0) * FairyToonWetFresnel(dot(L, H)) * NoL;
}

// Water film glint and probe reflection on top of the material's own specular.
// _WetSpecular remains a lilToon-only multiplier; Endfield uses _WetFilm directly.
half3 FairyToonWetSpecular(FairyToonSurface s, half characterShadow, float2 uv0)
{
    if (s.wet <= 0.0 || _WetFilm <= 0.0 || _FT_WetDebug.x > 0.5) return 0.0;
    float strength = _WetFilm;
    #if !defined(_FT_ENDFIELD)
        strength *= _WetSpecular;
    #endif
    if (strength <= 0.0 || s.wetShine <= 0.0) return 0.0;
    float3 N = s.N;
    float3 G = dot(s.wetAlong, s.wetAlong) > 0.5 ? s.wetAlong : float3(0.0, -1.0, 0.0);
    float acrossRoughness = lerp(0.03, 0.002, saturate(_WetSmoothness)); // _WetSmoothness: Glint Sharpness
    float alongRoughness = lerp(acrossRoughness, 0.12, saturate(_WetFilmStretch));
    Light light = GetMainLight(TransformWorldToShadowCoord(s.positionWS), s.positionWS, half4(1, 1, 1, 1));
    float attenuation = light.distanceAttenuation * light.shadowAttenuation * characterShadow;
    #if defined(_LIGHT_LAYERS)
        if (!IsMatchingLightLayer(light.layerMask, GetMeshRenderingLayer())) attenuation = 0.0;
    #endif
    float glint = FairyToonWetGGX(N, G, s.V, light.direction, acrossRoughness, alongRoughness) * s.wetShine;
    half3 environment = GlossyEnvironmentReflection(reflect(-s.V, N), s.positionWS, 0.05, 1.0, s.screenUV);
    // Fade towards the silhouette: at grazing view the Smith / Fresnel terms grow until the clamp.
    float grazingFade = smoothstep(0.08, 0.35, saturate(dot(N, s.V)));
    return grazingFade * strength * (glint * light.color * attenuation
        + environment * (0.08 * s.wetShine));
}
#endif
