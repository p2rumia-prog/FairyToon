// FairyToon stocking combat tear: physics-simulated 2x2 knitted tear atlas (strictly 0-deg weft/warp),
// elastic UV warp flow bending runs around holes, 2-tap 3D micro-relief normal perturbation,
// directional soft contact shadow AO, and fine horizontal-weft silk ladder weave. Original implementation.
// Strict order: Step 1 clip runs before _Sheer* and _FT_WET (and identically in TwoPass PrePass)
// so torn openings never write depth, never resurrect at grazing angles, and never host floating rain.
#ifndef FAIRYTOON_STOCKING_TEAR_INCLUDED
#define FAIRYTOON_STOCKING_TEAR_INCLUDED

float2 FairyToonStockingTearUV(FairyToonLayerContext c)
{
    return _StockingTearUVMode > 0.5 ? c.uv1 : c.uv0;
}

void FairyToonGetTearData(int index, out float4 spot, out float4 run)
{
    const float4 spots[8] = {
        _TearSpot0, _TearSpot1, _TearSpot2, _TearSpot3,
        _TearSpot4, _TearSpot5, _TearSpot6, _TearSpot7
    };
    const float4 runs[8] = {
        _TearRun0, _TearRun1, _TearRun2, _TearRun3,
        _TearRun4, _TearRun5, _TearRun6, _TearRun7
    };
    spot = spots[index];
    run = runs[index];
}

// Computes UV offset from tear center to fragment, respecting the dual-UV1 left/right leg partition
// (right leg u in [0, 0.5), left leg u in [0.5, 1.0]) and wrapping cleanly across each leg's back seam.
// Above the crotch (v >= 0.67), the pelvis/waist panty brief is stitched continuously across u = 0.5.
bool FairyToonTearDeltaUV(float2 uv, float2 spotUV, out float2 delta)
{
    delta = uv - spotUV;
    if (_StockingTearUVMode > 0.5)
    {
        bool uvLeft = uv.x >= 0.5;
        bool spotLeft = spotUV.x >= 0.5;
        if (uvLeft != spotLeft)
        {
            bool inPelvisBrief = uv.y >= 0.67 && spotUV.y >= 0.67;
            if (!inPelvisBrief && abs(spotUV.x - 0.5) >= 0.035)
                return false;
        }
        else
        {
            if (delta.x > 0.25) delta.x -= 0.5;
            else if (delta.x < -0.25) delta.x += 0.5;
        }
    }
    return true;
}

// Decodes stamp half-extents (rx, ry) and 2x2 atlas tile index (0..3) + deterministic weave seed.
// Strictly 0-degree horizontal weft / vertical warp aligned (zero unphysical diagonal rotation!).
void FairyToonDecodeTearStamp(float4 spot, float4 run, out float2 halfExtent, out int tileIdx, out float seed)
{
    float rx = max(spot.z, 0.0);
    // spot.w stores vertical stamp half-extent ry directly; fallback to 0.90*rx if unset or negative.
    float ry = spot.w > 0.002 ? spot.w : rx * 0.90;
    halfExtent = float2(rx, ry);

    float rawMeta = abs(run.w);
    int code = (int)floor(rawMeta + 1e-4);
    tileIdx = code & 3;
    seed = frac(rawMeta);
}

float2 FairyToonAtlasTileUV(float2 localXY, int tileIdx)
{
    float tileCol = (float)(tileIdx & 1);
    float tileRow = (float)((tileIdx >> 1) & 1); // 0 = top row (v in 0.5..1.0), 1 = bottom row (v in 0.0..0.5)
    float2 inner = clamp(localXY * 0.5 + 0.5, 0.005, 0.995);
    return float2((inner.x + tileCol) * 0.5, (inner.y + (1.0 - tileRow)) * 0.5);
}

// Depth / PrePass / Shadow / Motion clip path: evaluates Step 1 pure hole cutout only.
// Threshold 0.12 clips 100% open torn voids while preserving gossamer stretched horizontal weft webs (cov 0.18..0.72).
void FairyToonStockingTearClipOnly(FairyToonLayerContext c)
{
    float2 uv = FairyToonStockingTearUV(c);
    float2 ddxTear = ddx(uv);
    float2 ddyTear = ddy(uv);

    UNITY_BRANCH if (_TearCount < 0.5)
        return;

    int count = min((int)round(_TearCount), 8);
    float minCov = 1.0;
    [loop] for (int tearClipIndex = 0; tearClipIndex < count; tearClipIndex++)
    {
        float4 spot, run;
        FairyToonGetTearData(tearClipIndex, spot, run);
        float2 halfExtent;
        int tileIdx;
        float unusedSeed;
        FairyToonDecodeTearStamp(spot, run, halfExtent, tileIdx, unusedSeed);
        if (halfExtent.x <= 1e-4)
            continue;

        float2 delta;
        if (!FairyToonTearDeltaUV(uv, spot.xy, delta))
            continue;

        float2 localXY = delta / halfExtent;
        if (abs(localXY.x) < 1.0 && abs(localXY.y) < 1.0)
        {
            float2 atlasUV = FairyToonAtlasTileUV(localXY, tileIdx);
            float2 invScale = 0.25 / max(halfExtent, float2(1e-4, 1e-4));
            float cov = SAMPLE_TEXTURE2D_GRAD(_StockingTearAtlasTex, sampler_ft_linear_clamp,
                atlasUV, ddxTear * invScale * 0.65, ddyTear * invScale * 0.65).r;
            minCov = min(minCov, cov);
        }
    }
    // Restrict UV1 pantyhose tears cleanly below the upper-thigh crotch/brief boundary (v >= 0.59)
    // so neither open cutouts nor upward vertical runs ever rip into the crotch/panty brief zone.
    float crotchGuard = _StockingTearUVMode > 0.5 ? smoothstep(0.635, 0.585, uv.y) : 1.0;
    minCov = lerp(1.0, minCov, crotchGuard);
    clip(minCov - 0.12);
}

struct FairyToonStockingTearResult
{
    half active;
    half yarnCov;        // 0.12..1.0 physical yarn coverage (1 = intact, 0.22..0.85 = stretched silk bridge / peeling filament)
    half bunchMask;      // 0..1 elastic recoil fabric bunching density along lips, peeling crescents & creases
    half contactAO;      // 0.60..1.0 soft directional 3D contact shadow hugging torn lips & bridge undersides
    half runMask;        // 0..1 silk ladder run corridor strength (attenuates gloss & thins alpha)
    half runCovMult;     // 0.08..0.98 crisp warp-rib + horizontal-weft silk ladder translucency multiplier
    half runBorder;      // 0..1 crisp bunched doubled-stitch vertical ladder border & taut weft rung contrast boost
    half weftGlint;      // 0..1 crisp horizontal weft micro-rung sheen inside dropped-stitch lanes
};

// Forward pass full evaluation:
// Step 0: Elastic UV warp flow bending surrounding silk ladder weave around every hole
// Step 1: Physics-baked 2x2 tear atlas coverage + hard clip(minCov - 0.12) strictly before _Sheer* & _FT_WET
// Step 2: 2-tap smooth 3D micro-relief normal perturbation (zero 2x2 quad artifacts) + directional contact AO
// Step 3: Confined fine horizontal-weft silk ladder weave sampled in elastically warped UV
FairyToonStockingTearResult FairyToonEvaluateStockingTear(
    FairyToonLayerContext c,
    float3 positionWS,
    out float3 outNormalDeltaWS)
{
    FairyToonStockingTearResult res = (FairyToonStockingTearResult)0;
    res.active = 0.0;
    res.yarnCov = 1.0;
    res.bunchMask = 0.0;
    res.contactAO = 1.0;
    res.runMask = 0.0;
    res.runCovMult = 1.0;
    res.runBorder = 0.0;
    res.weftGlint = 0.0;
    outNormalDeltaWS = float3(0.0, 0.0, 0.0);

    // Compute all screen-space derivatives BEFORE any dynamic branch (zero mip pop, UV0 & UV1 safe).
    float2 uv = FairyToonStockingTearUV(c);
    float2 ddxTear = ddx(uv);
    float2 ddyTear = ddy(uv);
    float3 dpx = ddx(positionWS);
    float3 dpy = ddy(positionWS);
    // In dual-UV1 mode each leg occupies half the U span (0.5), so double U weave tiling vs single-UV0.
    // Restored V10.2 razor-crisp 1024x1024 silk ladder weave (12 crisp tracks + 74 sharp horizontal weft rungs):
    // 0.45 gradient scale prevents curved thigh grazing angles from softening into blurry mips!
    float2 weaveScale = _StockingTearUVMode > 0.5 ? float2(7.8, 6.4) : float2(3.9, 6.4);
    float2 ddxWeave = ddxTear * weaveScale * 0.45;
    float2 ddyWeave = ddyTear * weaveScale * 0.45;

    // One return. FXC reports this function's result as uninitialized at an early return.
    UNITY_BRANCH if (_TearCount >= 0.5)
    {
    res.active = 1.0;
    int count = min((int)round(_TearCount), 8);

    // Step 0: Widest-Point Tangent Funnel UV Flow (V10.3):
    // - At the tear's widest horizontal midline (|localXY.y| <= 0.25), uvFlow.x matches delta.x 1:1
    //   so the ladder corridor's left & right outer edges lock TANGENT directly onto the tear's
    //   exact widest left & right tips (|localXY.x| = 0.64)!
    // - Moving UP above the top arc or DOWN below the bottom arc, uvFlow.x smoothly converges inward
    //   so both the corridor envelope and every internal vertical silk track curve cleanly inward
    //   along the exact tangent streamlines emerging from the tear's widest tips!
    float2 uvFlow = uv;
    [loop] for (int tearFlowIndex = 0; tearFlowIndex < count; tearFlowIndex++)
    {
        float4 spot, run;
        FairyToonGetTearData(tearFlowIndex, spot, run);
        float2 halfExtent;
        int unusedTile;
        float unusedSeed;
        FairyToonDecodeTearStamp(spot, run, halfExtent, unusedTile, unusedSeed);
        if (halfExtent.x <= 1e-4)
            continue;

        float2 delta;
        if (!FairyToonTearDeltaUV(uv, spot.xy, delta))
            continue;

        float dirLen0 = delta.y >= 0.0 ? max(run.x, 0.0) : max(run.y, 0.0);
        if (dirLen0 > 0.003)
        {
            // Start inward funnel convergence smoothly right past the widest horizontal belly of the tear!
            float absDvMid = max(abs(delta.y) - halfExtent.y * 0.22, 0.0);
            float midFrac = saturate(absDvMid / max(dirLen0 + halfExtent.y * 0.30, 1e-4));
            float inCorridorX = 1.0 - smoothstep(halfExtent.x * 0.66, halfExtent.x * 1.15, abs(delta.x));
            float awayEnv = pow(midFrac, 0.92) * (1.0 - smoothstep(0.92, 1.18, absDvMid / max(dirLen0 + halfExtent.y * 0.30, 1e-4)));
            // Converge internal ladder streamlines smoothly inward above & below the widest tear tips!
            uvFlow.x += delta.x * (0.58 * awayEnv * inCorridorX);
        }
    }

    // Step 1: Evaluate all 2K CYCR tear stamps + Layer-2 Stress-Unzip Junction + Widest-Tip-Aligned run corridors!
    float minCov = 1.0;
    float maxBunch = 0.0;
    float minAO = 1.0;
    float maxRun = 0.0;
    float bestRunFrac = 1.0;
    float maxJunction = 0.0;
    float maxStressVeil = 0.0;
    float2 gradHeightUV = float2(0.0, 0.0);
    float bestHeightWeight = 0.0;
    float weaveSeedShift = 0.0;

    [loop] for (int tearStampIndex = 0; tearStampIndex < count; tearStampIndex++)
    {
        float4 spot, run;
        FairyToonGetTearData(tearStampIndex, spot, run);
        float2 halfExtent;
        int tileIdx;
        float seed;
        FairyToonDecodeTearStamp(spot, run, halfExtent, tileIdx, seed);
        if (halfExtent.x <= 1e-4)
            continue;

        float2 delta;
        if (!FairyToonTearDeltaUV(uv, spot.xy, delta))
            continue;

        // 1A. Physics-baked 2K CYCR 2x2 atlas stamp evaluation (strictly 0-deg axis-aligned)
        float2 localXY = delta / halfExtent;
        if (abs(localXY.x) < 1.0 && abs(localXY.y) < 1.0)
        {
            float2 atlasUV = FairyToonAtlasTileUV(localXY, tileIdx);
            float2 invScale = 0.25 / max(halfExtent, float2(1e-4, 1e-4));
            float2 gx = ddxTear * invScale * 0.65;
            float2 gy = ddyTear * invScale * 0.65;

            float4 samp = SAMPLE_TEXTURE2D_GRAD(_StockingTearAtlasTex, sampler_ft_linear_clamp, atlasUV, gx, gy);
            minCov = min(minCov, samp.r);
            maxBunch = max(maxBunch, samp.g);
            minAO = min(minAO, samp.b);

            // Smooth 2-tap finite-difference normal gradient on baked 2048x2048 3D heightfield (A channel)
            float hWeight = max(samp.g, (1.0 - samp.r) * 0.65);
            if (hWeight > 0.04)
            {
                const float eps = 1.0 / 2048.0;
                float2 tileMin = float2((float)(tileIdx & 1) * 0.5 + 0.005, (float)(1 - ((tileIdx >> 1) & 1)) * 0.5 + 0.005);
                float2 tileMax = tileMin + float2(0.490, 0.490);
                float hR = SAMPLE_TEXTURE2D_GRAD(_StockingTearAtlasTex, sampler_ft_linear_clamp,
                    clamp(atlasUV + float2(eps, 0.0), tileMin, tileMax), gx, gy).a;
                float hU = SAMPLE_TEXTURE2D_GRAD(_StockingTearAtlasTex, sampler_ft_linear_clamp,
                    clamp(atlasUV + float2(0.0, eps), tileMin, tileMax), gx, gy).a;
                float2 dh = float2(hR - samp.a, hU - samp.a) / eps;
                if (hWeight > bestHeightWeight)
                {
                    bestHeightWeight = hWeight;
                    gradHeightUV = dh * (0.25 / max(halfExtent, float2(0.008, 0.008)));
                }
            }
        }

        // Layer-2 Stress-Unzip Junction band hugging the top & bottom arcs of each tear (0..25mm transition!)
        if (abs(localXY.x) < 1.05 && abs(localXY.y) < 1.65)
        {
            float absLX = abs(localXY.x);
            float absLY = abs(localXY.y);
            float poleBand = smoothstep(0.24, 0.56, absLY) * (1.0 - smoothstep(0.68, 1.32, absLY));
            float poleWidth = 1.0 - smoothstep(0.44, 0.78, absLX);
            maxJunction = max(maxJunction, poleBand * poleWidth);

            float veilY = exp(-pow(max(absLY - 0.52, 0.0) / 0.58, 2.0));
            float veilX = 1.0 - smoothstep(0.48, 0.88, absLX);
            maxStressVeil = max(maxStressVeil, veilY * veilX);
        }

        // 1B. Widest-Tip-Aligned Vertical Silk Ladder Corridor evaluated in FUNNEL-WARPED UV (uvFlow)!
        // At the tear's widest midline (delta.y = 0), deltaFlow.x == delta.x, and holeHalfW == halfExtent.x * 0.64
        // (matching the EXACT widest left & right endpoints of every V10 CYCR tear tile: 0.62..0.66!).
        // Above & below the tear, deltaFlow.x naturally bends inward so the corridor outer edge and every internal
        // vertical silk ladder track trace the EXACT same smooth converging curves from the widest tips!
        float upLen = max(run.x, 0.0);
        float downLen = max(run.y, 0.0);
        if (upLen > 0.003 || downLen > 0.003)
        {
            float2 deltaFlow;
            if (FairyToonTearDeltaUV(uvFlow, spot.xy, deltaFlow))
            {
                float dv = delta.y;
                float dirLen = dv >= 0.0 ? upLen : downLen;
                float absDv = abs(dv);
                // Match exact widest tear opening half-width (0.64 * halfExtent.x) with generous cap so tips NEVER poke outside!
                float maxCorridorCap = _StockingTearUVMode > 0.5 ? 0.044 : 0.088;
                float holeHalfW = min(halfExtent.x * 0.64, maxCorridorCap);

                // Measure run progression starting cleanly from the tear's top/bottom pole lip!
                float lipOffset = halfExtent.y * 0.42;
                float absDvFromLip = max(absDv - lipOffset, 0.0);
                if (dirLen > 0.003 && absDvFromLip <= dirLen * 1.15 && abs(deltaFlow.x) <= holeHalfW * 1.18)
                {
                    float runFrac = saturate(absDvFromLip / max(dirLen, 1e-4));
                    // Gentle extra taper near the far tail while keeping the widest tear tips 100% embraced at runFrac == 0!
                    float corridorHW = holeHalfW * (1.00 - 0.18 * pow(runFrac, 1.15));
                    float reachSample = SAMPLE_TEXTURE2D_GRAD(_StockingTearNoiseTex, sampler_ft_linear_repeat,
                        uvFlow * (weaveScale * 0.72) + float2(seed * 1.73, 0.0), ddxWeave, ddyWeave).a;
                    float laneReach = 0.45 + 0.68 * reachSample;
                    float vEnv = 1.0 - smoothstep(0.24 * laneReach, 1.02 * laneReach, runFrac);
                    // Stay full (1.0) cleanly across the tear width and roll off right at the exact widest tips (0.80..1.03)!
                    float xEnv = 1.0 - smoothstep(corridorHW * 0.78, corridorHW * (1.02 + 0.06 * reachSample), abs(deltaFlow.x));
                    float cMask = vEnv * xEnv;
                    if (cMask > maxRun)
                    {
                        maxRun = cMask;
                        bestRunFrac = runFrac;
                        weaveSeedShift = seed;
                    }
                }
            }
        }
    }

    // Step 1 Clip: Enforce UV1 crotch/brief protection (zero tearing above upper-thigh brief seam v >= 0.59)
    // and hard discard pure torn openings strictly before _Sheer* and _FT_WET!
    float crotchGuard = _StockingTearUVMode > 0.5 ? smoothstep(0.635, 0.585, uv.y) : 1.0;
    minCov = lerp(1.0, minCov, crotchGuard);
    maxBunch *= crotchGuard;
    minAO = lerp(1.0, minAO, crotchGuard);
    maxRun *= crotchGuard;
    maxJunction *= crotchGuard;
    maxStressVeil *= crotchGuard;
    gradHeightUV *= crotchGuard;
    // Caller clips yarnCov. clip() inside this function makes FXC report the returned struct as uninitialized.

    // Step 2: Layer-2 Stress-Unzip Junction + Layer-3 Razor-Crisp Vertical Silk Ladders!
    float intactGate = smoothstep(0.36, 0.86, minCov);
    float effRun = maxRun * intactGate;
    float2 runGradUV = float2(0.0, 0.0);
    if (effRun > 0.002)
    {
        float2 wUV = uvFlow * weaveScale + float2(weaveSeedShift * 0.61, 0.0);
        float4 wSamp = SAMPLE_TEXTURE2D_GRAD(_StockingTearNoiseTex, sampler_ft_linear_repeat, wUV, ddxWeave, ddyWeave);
        float intactRib = wSamp.r;
        float weftAlpha = wSamp.g;
        float borderRidge = wSamp.b;
        float dropped = 1.0 - intactRib;

        // 2A. LIP-UNZIPPING JUNCTION: Break open the closed outer rim wherever a dropped stitch track exits the tear!
        float lipUnzip = maxJunction * dropped * (1.0 - weftAlpha * 0.82);
        maxBunch *= (1.0 - lipUnzip * 0.80);
        minCov = lerp(minCov, max(minCov * 0.34, 0.16), lipUnzip * smoothstep(0.42, 0.96, minCov) * 0.72);

        // 2B. 3-STAGE OPACITY & CONTRAST BRIDGE (Hole Mouth -> Mid-Run -> Tapered Silk Tail):
        float distEase = smoothstep(0.06, 0.68, bestRunFrac);
        float gapFloor = lerp(0.11, 0.38, distEase);
        float weftContrast = lerp(0.80, 0.48, distEase);
        float ribBase = lerp(0.98, 0.80, maxStressVeil * (1.0 - distEase));
        res.runCovMult = (half)clamp(intactRib * ribBase + dropped * (gapFloor + weftContrast * weftAlpha), 0.10, 0.98);
        res.runMask = (half)saturate(effRun);

        float mouthWeftWeight = lerp(0.88, 0.38, distEase);
        float borderWeight = lerp(0.96, 0.62, distEase);
        res.runBorder = (half)saturate(effRun * max(borderRidge * borderWeight, dropped * weftAlpha * mouthWeftWeight));
        res.weftGlint = (half)saturate(effRun * dropped * weftAlpha * lerp(1.0, 0.55, distEase));

        // 2-tap crisp 3D micro-relief across horizontal weft rungs & bunched vertical ladder borders!
        const float wEps = 1.0 / 1024.0;
        float4 wR = SAMPLE_TEXTURE2D_GRAD(_StockingTearNoiseTex, sampler_ft_linear_repeat, wUV + float2(wEps, 0.0), ddxWeave, ddyWeave);
        float4 wU = SAMPLE_TEXTURE2D_GRAD(_StockingTearNoiseTex, sampler_ft_linear_repeat, wUV + float2(0.0, wEps), ddxWeave, ddyWeave);
        float hC = max(borderRidge * 0.85, dropped * weftAlpha);
        float hR = max(wR.b * 0.85, (1.0 - wR.r) * wR.g);
        float hU = max(wU.b * 0.85, (1.0 - wU.r) * wU.g);
        runGradUV = float2(hR - hC, hU - hC) * (effRun * lerp(120.0, 75.0, distEase));
    }
    else if (maxStressVeil > 0.01)
    {
        res.runCovMult = (half)(1.0 - maxStressVeil * 0.14 * intactGate);
        res.runMask = (half)saturate(maxStressVeil * 0.45 * intactGate);
    }

    // Step 3: Project combined 3D height gradient into world-space normal perturbation via screen-space Jacobian!
    float2 totalGradUV = gradHeightUV * 0.011 + runGradUV * 0.0065;
    float gradMag2 = dot(totalGradUV, totalGradUV);
    if (gradMag2 > 1e-8)
    {
        float det = ddxTear.x * ddyTear.y - ddxTear.y * ddyTear.x;
        if (abs(det) > 1e-12)
        {
            float invDet = 1.0 / det;
            float3 dpdu = (dpx * ddyTear.y - dpy * ddxTear.y) * invDet;
            float3 dpdv = (dpy * ddxTear.x - dpx * ddyTear.x) * invDet;
            float uLen = rsqrt(max(dot(dpdu, dpdu), 1e-8));
            float vLen = rsqrt(max(dot(dpdv, dpdv), 1e-8));
            float3 tU = dpdu * uLen;
            float3 tV = dpdv * vLen;
            float3 rawDelta = -(tU * clamp(totalGradUV.x, -0.55, 0.55) + tV * clamp(totalGradUV.y, -0.55, 0.55));
            outNormalDeltaWS = rawDelta;
        }
    }

    res.yarnCov = (half)saturate(minCov);
    res.bunchMask = (half)saturate(maxBunch);
    res.contactAO = (half)clamp(minAO, 0.50, 1.0);
    }
    return res;
}

#endif
