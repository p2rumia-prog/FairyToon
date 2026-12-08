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
    #if defined(_FT_EF_EYE)
        s.wet = 0.0;
        return;
    #endif
    half edge;
    s.wet = FairyToonWetMask(s.positionWS, s.origN, uv0, edge);
    #if defined(_FT_EF_FACE)
        half eyeMask = SAMPLE_TEXTURE2D(_EFEyeMask, sampler_MainTex, s.uvMain).r;
        s.wet *= 1.0 - eyeMask;
        edge *= 1.0 - eyeMask;
    #endif
    if (s.wet <= 0.0) return;
    half gray = FairyToonGray(s.albedo);
    half3 dark = saturate(lerp(gray, s.albedo, _WetSaturation)) * (1.0 - _WetDarken);
    half step1 = _FT_WetDebug.w > 0.5 ? 0.0 : 1.0;
    s.albedo = lerp(s.albedo, dark, s.wet * lerp(0.25, 1.0, _WetPorosity) * step1);
    s.albedo *= 1.0 - edge * _WetEdgeDarken * step1;
}

// ---------------------------------------------------------------------------------------------------------------------
// Step 2: animated flipbook rain streaks rigidly anchored to skinned mesh UV0 (zero world-space swimming/floating
// during skeletal animation or camera orbit), aligned to world gravity via discrete 90-degree cardinal UV snapping.
// Forward / SeeThroughHair only. Outline keeps the inexpensive step-1 global darkening above.
void FairyToonApplyWetDetails(inout FairyToonSurface s, float2 uv0)
{
    s.wetRain = 0.0;
    s.wetFilm = 0.0;
    s.wetRainNormal = s.N;
    s.wetAlong = 0.0;
    s.wetShine = 0.0;
    #if defined(_FT_EF_EYE)
        return;
    #endif
    // Compute continuous UV0 and world-position derivatives BEFORE any per-pixel early-out so frac() wraps,
    // cardinal orientation checks, and flipbook frame switches never pop mips.
    // Standard humanoid outfit UV0 atlases pack ~1.5-2.0 m of cloth across [0, 1], so 0.72 / tileMetres gives
    // crisp vertical rivulets readable from both close-up and medium full-body shots with zero world-space swimming.
    float tileMetres = max(_FT_WetRain0.x, 1e-3);
    float uvScale = 0.72 / tileMetres;
    float2 baseUV = uv0 * uvScale;
    float2 tc = float2(0.125, 0.125);
    float3 dpx = ddx(s.positionWS), dpy = ddy(s.positionWS);
    float2 duvx = ddx(uv0), duvy = ddy(uv0);
    // Cardinal-axis derivatives (pre-branch) for clean isotropic-ish mip selection on UV0.
    float2 ddxUV = ddx(baseUV * tc) * 0.75, ddyUV = ddy(baseUV * tc) * 0.75;
    if (s.wet <= 0.0 || _FT_WetRain1.w < 0.5 || _FT_WetDebug.z > 0.5) return;

    float soakFresh = saturate(_FT_Wet0.y) * saturate(1.0 - _FT_Wet0.w / 8.0);
    float aboveWater = saturate((s.positionWS.y - _FT_Wet0.z) / 0.003);
    float rawIntensity = max(_FT_Wet1.x, soakFresh) * aboveWater * saturate(_WetRainAmount);
    #if defined(_FT_EF_FACE)
        rawIntensity *= 1.0 - SAMPLE_TEXTURE2D(_EFEyeMask, sampler_MainTex, s.uvMain).r;
    #endif
    if (rawIntensity <= 0.0) return;
    float intensity = pow(rawIntensity, 0.85);

    // Project world up (+Y) into UV0 space and snap to the nearest of the 4 cardinal UV axes so flowing streaks
    // run downward with gravity on rotated/inverted UV islands without ever sliding during animation.
    float3 worldUp = float3(0.0, 1.0, 0.0);
    float a11 = dot(dpx, dpx), a12 = dot(dpx, dpy), a22 = dot(dpy, dpy);
    float det = a11 * a22 - a12 * a12;
    float2 rainUV = baseUV;
    float2 ddxSample = ddxUV;
    float2 ddySample = ddyUV;
    if (det > 1e-18)
    {
        float sa = (dot(worldUp, dpx) * a22 - dot(worldUp, dpy) * a12) / det;
        float sb = (a11 * dot(worldUp, dpy) - a12 * dot(worldUp, dpx)) / det;
        float2 uvUp = sa * duvx + sb * duvy;
        bool swapAxes = abs(uvUp.x) > abs(uvUp.y) * 1.15;
        if (swapAxes)
        {
            rainUV = baseUV.yx;
            ddxSample = ddxUV.yx;
            ddySample = ddyUV.yx;
            if (uvUp.x < 0.0) { rainUV.y = -rainUV.y; ddxSample.y = -ddxSample.y; ddySample.y = -ddySample.y; }
        }
        else if (uvUp.y < 0.0)
        {
            rainUV.y = -rainUV.y;
            ddxSample.y = -ddxSample.y;
            ddySample.y = -ddySample.y;
        }
    }

    // Vertical and upward-facing geometric surfaces receive rain; undersides fade out smoothly.
    float coverage = smoothstep(-0.35, 0.15, s.origN.y);

    // 8x8 flipbook, InvertX = 0, InvertY = 1 (matching ShaderGraph Flipbook node).
    float tile = fmod(floor(_Time.y * max(_FT_WetRain0.y, 0.0)), 64.0);
    float base = floor((tile + 0.5) * tc.x);
    float ty = abs(8.0 - (base + 1.0));
    float tx = tile - 8.0 * base;
    float2 tileOffset = float2(tx, ty);

    // Inset UV inside each 512x512 cell so bilinear/trilinear sampling never bleeds across neighbor frames.
    float2 cellUV = lerp(0.002, 0.998, frac(rainUV));
    float2 flipUV = (cellUV + tileOffset) * tc;
    float mRaw = SAMPLE_TEXTURE2D_GRAD(_FT_WetRainMask, sampler_ft_trilinear_repeat, flipUV, ddxSample, ddySample).r;

    float waterLevel = max(_FT_WetRain0.w, 0.0);
    float outMax = 1.0 + saturate(waterLevel - 0.1) * 50.0;
    float levelScale = saturate(waterLevel * 10.0);
    float m = levelScale * saturate(mRaw * mRaw * outMax);
    float mask = saturate(m * coverage * intensity);

    // Build a clean gravity-aligned tangent frame on the actual mesh surface for outward-bulging 3D water beads.
    float3 upTan = worldUp - s.origN * s.origN.y;
    float upLen2 = dot(upTan, upTan);
    float3 rainB = upLen2 > 1e-5 ? upTan * rsqrt(upLen2) : SafeNormalize(cross(s.origN, float3(1.0, 0.0, 0.0)));
    float3 rainT = SafeNormalize(cross(rainB, s.origN));

    float3 nRain = UnpackNormal(SAMPLE_TEXTURE2D_GRAD(_FT_WetRainNormal, sampler_ft_trilinear_repeat, flipUV, ddxSample, ddySample));
    float3 nDelta = (nRain.x * rainT + nRain.y * rainB) * (coverage * intensity);
    float normalStrength = _FT_WetRain1.x;
    float normalOpacity = saturate(_FT_WetRain1.y);
    s.wetRainNormal = SafeNormalize(s.N + nDelta * normalStrength);
    // Keep Endfield diffuse s.N smooth (crisp directional 3D water relief on bright cloth); s.wetRainNormal owns glossy optics.
    s.N = SafeNormalize(s.N + nDelta * (normalStrength * normalOpacity * 0.55));

    // Transparent liquid optics: crystal-clear droplet interior + crisp refractive lower-meniscus crescent (zero mud/specks).
    half darken = saturate(_FT_WetRain0.z);
    #if defined(_FT_EF_HAIR)
        darken = 0.0;
    #elif defined(_FT_EF_SKIN) || defined(_FT_EF_FACE)
        darken *= 0.20;
    #endif
    half domeSlope = saturate(length(s.wetRainNormal - s.N) * 1.5);
    half meniscusRim = domeSlope * smoothstep(0.04, -0.45, s.wetRainNormal.y - s.N.y);
    half totalDarken = saturate(mask * darken * (0.26 + 1.55 * meniscusRim));
    half3 wetTint = s.albedo * (1.0 - totalDarken);
    half wetLuma = FairyToonGray(wetTint);
    s.albedo = max(lerp(wetLuma.xxx, wetTint, 1.0 + totalDarken * 0.55), 0.0);
    #if defined(_SURFACE_TYPE_TRANSPARENT)
        s.alpha = lerp(s.alpha, 1.0, mask * darken * saturate(s.alpha * 8.0));
    #endif

    s.wetRain = mask;
    #if defined(_FT_EF_HAIR) || defined(_FT_EF_FACE)
        s.wetFilm = coverage * intensity * saturate(_FT_WetRain1.z) * 0.35;
    #else
        s.wetFilm = coverage * intensity * saturate(_FT_WetRain1.z);
    #endif
    #if defined(_FT_EF_HAIR)
        // Hair keeps wet-strand clearcoat (wetFilm) with zero discrete droplet spots on pale silver strands.
        s.wetShine = 0.0;
    #else
        // Preserve continuous flowing rivulets & plump 3D droplet domes without sub-pixel noise floor.
        s.wetShine = smoothstep(0.08, 0.40, mask) * saturate(_FT_WetRain1.z);
    #endif
    float3 along = float3(0.0, -1.0, 0.0) - s.origN * (-s.origN.y);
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

// Glossy 3D water bead/streak specular, real-scene world sky/probe reflection, and dark-safe wet-garment clearcoat.
// Strictly world-space light directions (zero camera-welded highlights) and zero pitch-black self-glow floor.
// _WetSpecular remains a lilToon-only multiplier; Endfield uses _WetFilm directly.
half3 FairyToonWetSpecular(FairyToonSurface s, half characterShadow, float2 uv0)
{
    #if defined(_FT_EF_EYE)
        return 0.0;
    #endif
    if (s.wet <= 0.0 || _WetFilm <= 0.0 || _FT_WetDebug.x > 0.5) return 0.0;
    float strength = _WetFilm;
    #if !defined(_FT_ENDFIELD)
        strength *= _WetSpecular;
    #endif
    if (strength <= 0.0 || (s.wetShine <= 0.0 && s.wetFilm <= 0.0)) return 0.0;
    float3 N = SafeNormalize(lerp(s.N, s.wetRainNormal, saturate(s.wetRain * 3.0)));
    float3 G = dot(s.wetAlong, s.wetAlong) > 0.5 ? s.wetAlong : float3(0.0, -1.0, 0.0);
    // Crisp glassy water roughness so plump 3D droplet domes & wavy streams sparkle cleanly on dark AND bright fabric.
    float acrossRoughness = lerp(0.11, 0.052, saturate(_WetSmoothness));
    float alongRoughness = lerp(acrossRoughness, 0.13, saturate(_WetFilmStretch) * 0.50);
    Light light = GetMainLight(TransformWorldToShadowCoord(s.positionWS), s.positionWS, half4(1, 1, 1, 1));
    float attenuation = light.distanceAttenuation * light.shadowAttenuation * characterShadow;
    #if defined(_LIGHT_LAYERS)
        if (!IsMatchingLightLayer(light.layerMask, GetMeshRenderingLayer())) attenuation = 0.0;
    #endif
    float sunGlint = FairyToonWetGGX(N, G, s.V, light.direction, acrossRoughness, alongRoughness);
    // Pure world-space sky zenith + world cross-sky bounce (NEVER derived from s.V -> zero camera-locked glow!).
    float3 skyZenith = float3(0.0, 1.0, 0.0);
    float3 skyCrossA = SafeNormalize(float3(-light.direction.z, 0.72, light.direction.x));
    float3 skyCrossB = SafeNormalize(float3(light.direction.z, 0.65, -light.direction.x));
    float skyGlint = FairyToonWetGGX(N, G, s.V, skyZenith, acrossRoughness * 1.15, alongRoughness * 1.15);
    float crossGlint = FairyToonWetGGX(N, G, s.V, skyCrossA, acrossRoughness * 1.25, alongRoughness * 1.25)
                     + FairyToonWetGGX(N, G, s.V, skyCrossB, acrossRoughness * 1.30, alongRoughness * 1.30) * 0.70;

    float3 R = reflect(-s.V, N);
    half3 environment = GlossyEnvironmentReflection(R, s.positionWS, 0.03, 1.0, s.screenUV);
    half3 shSky = max(SampleSH(float3(0.0, 1.0, 0.0)), 0.0);
    half3 skyEnv = max(environment, shSky);

    // Pure directional sky mirror on upper curved droplet domes (zero flat white fill on droplet interiors).
    half skyUpper = smoothstep(0.08, 0.62, R.y);
    float waterNoV = saturate(dot(N, s.V));
    float waterGrazing = 1.0 - waterNoV;
    float waterFresnel = 0.04 + 0.96 * waterGrazing * waterGrazing * waterGrazing * waterGrazing;
    float domeSlope = saturate(length(N - s.origN) * 1.9);

    // Guard only extreme geometric silhouettes (origN), preserving curved 3D droplet rim highlights on N.
    float silhouetteFade = smoothstep(0.02, 0.16, saturate(dot(s.origN, s.V)));

    // Transparent 3D glass water bead optics: zero milky chalk floor on flat centers, razor-bright Fresnel/slope rims.
    half domeRim = smoothstep(0.12, 0.56, domeSlope);
    half3 streakDirect = sunGlint * light.color * attenuation * 2.65
                       + (skyGlint * 2.15 + crossGlint * 1.25) * skyEnv;
    half3 streakEnv = skyEnv * (skyUpper * 2.80) * (waterFresnel * domeRim * 1.75);
    half3 streakCol = (streakDirect + streakEnv) * s.wetShine;

    // Whole-garment slick wet-coat glaze across rain-exposed folds (strictly world-lit, dark-safe).
    float3 baseR = reflect(-s.V, s.N);
    half baseSky = smoothstep(-0.04, 0.62, baseR.y);
    float baseGrazing = 1.0 - saturate(dot(s.N, s.V));
    float filmFresnel = 0.04 + 0.70 * baseGrazing * baseGrazing * baseGrazing * baseGrazing;
    float filmGlint = FairyToonWetGGX(s.N, G, s.V, skyZenith, 0.22, 0.28);
    float filmSun = FairyToonWetGGX(s.N, G, s.V, light.direction, 0.18, 0.24);
    half3 filmCol = (skyEnv * (baseSky * filmFresnel * 0.72 + filmGlint * 0.45)
                  + light.color * attenuation * (filmSun * 0.55)) * s.wetFilm;

    return silhouetteFade * strength * (streakCol + filmCol);
}
#endif
