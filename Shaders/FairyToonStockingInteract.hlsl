// FairyToon stocking wardrobe interaction:
// - _FT_STOCKING_PULL: soft-pinch 3D cone pull with strict outward-normal zero-skin-penetration clamp,
//   analytical cone-slope normal convergence for silk sheen, and per-pixel radial dynamic sheer thinning.
// - _FT_STOCKING_ROLL: dual-UV1 (or fallback object-height) real roll-down with pelvis synchronization
//   above crotchSplitV, independent left/right leg half-roll below crotchSplitV, Step 1 zero-ghost clip
//   synchronized across TwoPass PrePass & Forward, 3D half-torus vertex bunch extrusion (+1.5..4.5 mm),
//   per-pixel concentric silk pleat normals, and multi-ply opaque nylon density.
// Clean-room original implementation. Zero ALU/texture cost at rest via UNITY_BRANCH early-out.
#ifndef FAIRYTOON_STOCKING_INTERACT_INCLUDED
#define FAIRYTOON_STOCKING_INTERACT_INCLUDED

float3 FairyToonSafeNormInteract(float3 v, float3 fallback)
{
    float lenSq = dot(v, v);
    return lenSq > 1e-10 ? v * rsqrt(lenSq) : fallback;
}

bool FairyToonStockingHistoryValid()
{
    return _StockingHistoryValid > 0.5;
}

// ---------------------------------------------------------------------------------------------------------------------
// Interaction A: Elastic Soft-Pinch Pull (_FT_STOCKING_PULL)

#if defined(_FT_STOCKING_PULL)

void FairyToonApplyStockingPullVertexParams(
    inout float3 positionWS,
    inout float3 normalWS,
    inout float3 tangentWS,
    float4 originWS,
    float4 deltaWS)
{
    float radius = originWS.w;
    float stretch01 = saturate(deltaWS.w);
    UNITY_BRANCH if (radius <= 1e-4 || stretch01 <= 1e-4)
        return;

    float3 origin = originWS.xyz;
    float3 rawDelta = deltaWS.xyz;
    float3 toVert = positionWS - origin;
    float dist = length(toVert);
    if (dist >= radius)
        return;

    float3 nOut = FairyToonSafeNormInteract(normalWS, float3(0.0, 1.0, 0.0));

    // Smooth C1 cone profile: s = 1 at grab center, 0 at dist == radius.
    float s = saturate(1.0 - dist / max(radius, 1e-4));
    float u = s * s * (3.0 - 2.0 * s);
    float w = pow(max(u, 0.0), 1.8);

    // Zero-skin-penetration iron law: clamp inward normal projection so vertices NEVER press beneath skin,
    // and add a subtle convex curvature lift when tangential shear slides across a curved thigh/calf.
    float normalProj = dot(rawDelta, nOut);
    float3 safeDelta = rawDelta - nOut * min(normalProj, 0.0);
    float3 tangentialPart = safeDelta - nOut * max(normalProj, 0.0);
    float tangentialLen = length(tangentialPart);
    safeDelta += nOut * (tangentialLen * 0.18 + 0.0004 * stretch01);

    positionWS += safeDelta * w;

    // Analytical cone-flank normal tilt so vertical silk MatCap & Clearcoat highlights converge to the pinch tip.
    if (dist > 1e-4 && s > 1e-3 && s < 0.999)
    {
        float3 radialDir = toVert / dist;
        float3 tangentOut = radialDir - nOut * dot(radialDir, nOut);
        float tLenSq = dot(tangentOut, tangentOut);
        if (tLenSq > 1e-8)
        {
            tangentOut *= rsqrt(tLenSq);
            float pullOutMag = max(dot(safeDelta, nOut), length(safeDelta) * 0.55);
            // -dw/ddist = 1.8 * u^0.8 * (6 * s * (1 - s) / radius)
            float slope = pullOutMag * 1.8 * pow(max(u, 1e-4), 0.8) * (6.0 * s * (1.0 - s) / max(radius, 1e-3));
            normalWS = FairyToonSafeNormInteract(nOut + tangentOut * clamp(slope, 0.0, 1.35), nOut);
            // Re-orthogonalize tangentWS against tilted normalWS so UV1 hex-knit normal maps stay orthonormal.
            float3 orthoT = tangentWS - normalWS * dot(tangentWS, normalWS);
            if (dot(orthoT, orthoT) > 1e-8)
                tangentWS = orthoT * rsqrt(dot(orthoT, orthoT));
        }
    }
}

void FairyToonApplyStockingPullVertex(
    inout float3 positionWS,
    inout float3 normalWS,
    inout float3 tangentWS)
{
    FairyToonApplyStockingPullVertexParams(positionWS, normalWS, tangentWS, _PullOriginWS, _PullDeltaWS);
}

void FairyToonApplyStockingPullPositionOnly(inout float3 positionWS, float3 normalWS)
{
    float3 dummyT = float3(1.0, 0.0, 0.0);
    float3 nWS = normalWS;
    FairyToonApplyStockingPullVertex(positionWS, nWS, dummyT);
}

void FairyToonApplyStockingPullPositionOnlyPrev(inout float3 positionWS, float3 normalWS)
{
    float3 dummyT = float3(1.0, 0.0, 0.0);
    float3 nWS = normalWS;
    float4 originWS = FairyToonStockingHistoryValid() ? _PrevPullOriginWS : _PullOriginWS;
    float4 deltaWS = FairyToonStockingHistoryValid() ? _PrevPullDeltaWS : _PullDeltaWS;
    FairyToonApplyStockingPullVertexParams(positionWS, nWS, dummyT, originWS, deltaWS);
}

// Evaluates per-pixel stretch thinning factor in [0, 1] by measuring perpendicular distance from displaced
// fragment positionWS to the pulled cone axis segment [origin, origin + delta] (recovering exact radial r
// without requiring any extra VS-to-PS interpolator register!).
half FairyToonEvaluateStockingPullThinning(float3 positionWS)
{
    half thinning = 0.0;
    float radius = _PullOriginWS.w;
    float stretch01 = saturate(_PullDeltaWS.w);
    UNITY_BRANCH if (radius > 1e-4 && stretch01 > 1e-4)
    {
        float3 origin = _PullOriginWS.xyz;
        float3 delta = _PullDeltaWS.xyz;
        float3 rel = positionWS - origin;
        float deltaLenSq = dot(delta, delta);
        float t = deltaLenSq > 1e-8 ? saturate(dot(rel, delta) / deltaLenSq) : 0.0;
        float radialDist = length(rel - delta * t);
        if (radialDist < radius)
        {
            float u = smoothstep(radius, 0.0, radialDist);
            float w = pow(max(u, 0.0), 1.45);
            thinning = (half)saturate(w * stretch01);
        }
    }
    return thinning;
}

#endif // _FT_STOCKING_PULL

// ---------------------------------------------------------------------------------------------------------------------
// Interaction B: Waistband -> Ankle Real Roll-Down & 3D Pleated Bunch Ring (_FT_STOCKING_ROLL)

#if defined(_FT_STOCKING_ROLL)

bool FairyToonIsStockingRollActive()
{
    return _RollDownParams.x < 1.02 || _RollDownParams.y < 1.02;
}

bool FairyToonIsStockingRollActiveParams(float4 rollDownParams)
{
    return rollDownParams.x < 1.02 || rollDownParams.y < 1.02;
}

float2 FairyToonResolveStockingRollUVParams(float2 uv1, float3 positionOS, float4 fallbackBounds, float uvMode)
{
    if (uvMode > 0.5)
        return uv1;

    float minY = fallbackBounds.x;
    float maxY = max(fallbackBounds.y, minY + 0.05);
    float splitX = fallbackBounds.z;
    float v = saturate((positionOS.y - minY) / (maxY - minY));
    // Mirror UV1 convention: right leg u in [0, 0.5), left leg u in [0.5, 1.0].
    float u = positionOS.x < splitX ? 0.75 : 0.25;
    return float2(u, v);
}

float2 FairyToonResolveStockingRollUV(float2 uv1, float3 positionOS)
{
    return FairyToonResolveStockingRollUVParams(uv1, positionOS, _RollFallbackBounds, _StockingRollUVMode);
}

// Evaluates coordinated pelvis + independent left/right leg roll height, dynamic cuff bandWidth,
// outward torus bulge thickness (meters), and seamless integer-periodic circumferential rim wave.
void FairyToonComputeStockingRollProfileParams(
    float2 rollUV,
    float4 rollDownParams,
    float uvMode,
    out float effectiveRollV,
    out float rimWave,
    out float bandWidth,
    out float bunchThickness,
    out float rampIn,
    out float rolledAmount,
    out float legPhase)
{
    float rollLeftV = rollDownParams.x;
    float rollRightV = rollDownParams.y;
    float crotchSplitV = clamp(rollDownParams.z, 0.35, 0.92);
    float maxBunchMeters = max(rollDownParams.w, 0.0);

    float pelvisRollV = min(rollLeftV, rollRightV);
    bool isLeft = rollUV.x >= 0.5;
    float rawLegV = isLeft ? rollLeftV : rollRightV;

    // Above crotchSplitV, the pantyhose brief rolls down as a single connected waist/hip band;
    // once past crotchSplitV, left and right legs roll independently while clamping at crotchSplitV
    // so zero floating islands or step discontinuities can ever form at the crotch split!
    effectiveRollV = (pelvisRollV < crotchSplitV) ? min(rawLegV, crotchSplitV) : pelvisRollV;

    rampIn = smoothstep(1.01, 0.975, effectiveRollV);
    rolledAmount = saturate(1.0 - effectiveRollV);

    // Seamless 2*PI integer-periodic phase around each leg's [0, 0.5] / [0.5, 1.0] UV1 cylinder.
    float legU = uvMode > 0.5 ? frac(rollUV.x * 2.0) : rollUV.x;
    legPhase = legU * 6.2831853;

    rimWave = (0.00042 * sin(legPhase * 4.0 + 0.6) + 0.00024 * cos(legPhase * 7.0 - 0.9)) * rampIn;
    float gatherGrow = smoothstep(0.02, 0.84, rolledAmount);
    bandWidth = lerp(0.022, 0.048, gatherGrow) * rampIn;
    bunchThickness = maxBunchMeters * lerp(0.45, 1.00, gatherGrow) * rampIn;
}

void FairyToonComputeStockingRollProfile(
    float2 rollUV,
    out float effectiveRollV,
    out float rimWave,
    out float bandWidth,
    out float bunchThickness,
    out float rampIn,
    out float rolledAmount,
    out float legPhase)
{
    FairyToonComputeStockingRollProfileParams(
        rollUV, _RollDownParams, _StockingRollUVMode, effectiveRollV, rimWave, bandWidth, bunchThickness, rampIn, rolledAmount, legPhase);
}

void FairyToonApplyStockingRollVertex(
    inout float3 positionWS,
    inout float3 normalWS,
    inout float3 tangentWS,
    float2 uv1,
    float3 positionOS)
{
    UNITY_BRANCH if (!FairyToonIsStockingRollActive())
        return;

    float2 rollUV = FairyToonResolveStockingRollUV(uv1, positionOS);
    float effectiveRollV, rimWave, bandWidth, bunchThickness, rampIn, rolledAmount, legPhase;
    FairyToonComputeStockingRollProfile(
        rollUV, effectiveRollV, rimWave, bandWidth, bunchThickness, rampIn, rolledAmount, legPhase);

    if (bandWidth <= 1e-5 || bunchThickness <= 1e-6)
        return;

    float topEdge = effectiveRollV + rimWave;
    float distBelow = topEdge - rollUV.y;
    if (distBelow <= 0.0 || distBelow >= bandWidth)
        return;

    float t = saturate(distBelow / bandWidth);
    float arch = sin(3.14159265 * t);
    float torusProfile = pow(max(arch, 0.0), 0.74);
    float foldFreq = lerp(3.2, 5.4, smoothstep(0.05, 0.85, rolledAmount));
    float pleat = 0.88 + 0.12 * sin(t * foldFreq * 6.2831853 + sin(legPhase * 2.0) * 0.55);

    float3 nOut = FairyToonSafeNormInteract(normalWS, float3(0.0, 1.0, 0.0));
    positionWS += nOut * (bunchThickness * torusProfile * pleat);
}

void FairyToonApplyStockingRollPositionOnly(
    inout float3 positionWS,
    float3 normalWS,
    float2 uv1,
    float3 positionOS)
{
    float3 nWS = normalWS;
    float3 dummyT = float3(1.0, 0.0, 0.0);
    FairyToonApplyStockingRollVertex(positionWS, nWS, dummyT, uv1, positionOS);
}

void FairyToonApplyStockingRollPositionOnlyPrev(
    inout float3 positionWS,
    float3 normalWS,
    float2 uv1,
    float3 positionOS)
{
    float historyMode = FairyToonStockingHistoryValid() ? _PrevStockingRollUVMode : _StockingRollUVMode;
    float4 historyBounds = FairyToonStockingHistoryValid() ? _PrevRollFallbackBounds : _RollFallbackBounds;
    float4 historyRoll = FairyToonStockingHistoryValid() ? _PrevRollDownParams : _RollDownParams;
    UNITY_BRANCH if (!FairyToonIsStockingRollActiveParams(historyRoll))
        return;

    float2 rollUV = FairyToonResolveStockingRollUVParams(uv1, positionOS, historyBounds, historyMode);
    float effectiveRollV, rimWave, bandWidth, bunchThickness, rampIn, rolledAmount, legPhase;
    FairyToonComputeStockingRollProfileParams(
        rollUV, historyRoll, historyMode, effectiveRollV, rimWave, bandWidth, bunchThickness, rampIn, rolledAmount, legPhase);

    if (bandWidth <= 1e-5 || bunchThickness <= 1e-6)
        return;

    float topEdge = effectiveRollV + rimWave;
    float distBelow = topEdge - rollUV.y;
    if (distBelow <= 0.0 || distBelow >= bandWidth)
        return;

    float t = saturate(distBelow / bandWidth);
    float arch = sin(3.14159265 * t);
    float torusProfile = pow(max(arch, 0.0), 0.74);
    float foldFreq = lerp(3.2, 5.4, smoothstep(0.05, 0.85, rolledAmount));
    float pleat = 0.88 + 0.12 * sin(t * foldFreq * 6.2831853 + sin(legPhase * 2.0) * 0.55);

    float3 nOut = FairyToonSafeNormInteract(normalWS, float3(0.0, 1.0, 0.0));
    positionWS += nOut * (bunchThickness * torusProfile * pleat);
}

// PrePass / Depth / Shadow / Motion Step 1 clip: discards bare waist/hip/thigh above the rolled cuff
// so rolled-off regions never write depth, never resurrect at grazing angles, and never catch rain.
void FairyToonStockingRollClipOnly(FairyToonLayerContext c)
{
    UNITY_BRANCH if (!FairyToonIsStockingRollActive())
        return;

    float2 rollUV = FairyToonResolveStockingRollUV(c.uv1, c.stockingPositionOS);
    float effectiveRollV, rimWave, bandWidth, bunchThickness, rampIn, rolledAmount, legPhase;
    FairyToonComputeStockingRollProfile(
        rollUV, effectiveRollV, rimWave, bandWidth, bunchThickness, rampIn, rolledAmount, legPhase);

    clip((effectiveRollV + rimWave) - rollUV.y);
}

struct FairyToonStockingRollResult
{
    half active;
    half bunchMask;     // 0..1 rolled multi-ply nylon thickness mask (suppresses _SheerMask -> 0, alpha -> 1)
    half contactAO;     // 0.68..1.0 concentric pleat valley AO + lower-cuff shadow on taut leg below
    half sheenCrown;    // 0..1 silk fold ridge highlight lift
    half edgeClip;      // topEdge - rollV; caller clips. 1 when roll is inactive.
};

FairyToonStockingRollResult FairyToonEvaluateStockingRoll(
    FairyToonLayerContext c,
    float3 positionWS,
    out float3 outNormalDeltaWS)
{
    FairyToonStockingRollResult res = (FairyToonStockingRollResult)0;
    res.active = 0.0;
    res.bunchMask = 0.0;
    res.contactAO = 1.0;
    res.sheenCrown = 0.0;
    res.edgeClip = 1.0;
    outNormalDeltaWS = float3(0.0, 0.0, 0.0);

    // Evaluate screen-space derivatives BEFORE any dynamic branch (FXC / D3D12 safe).
    float2 rollUV = FairyToonResolveStockingRollUV(c.uv1, c.stockingPositionOS);
    float2 ddxRoll = ddx(rollUV);
    float2 ddyRoll = ddy(rollUV);
    float3 dpx = ddx(positionWS);
    float3 dpy = ddy(positionWS);

    UNITY_BRANCH if (!FairyToonIsStockingRollActive())
        return res;

    float effectiveRollV, rimWave, bandWidth, bunchThickness, rampIn, rolledAmount, legPhase;
    FairyToonComputeStockingRollProfile(
        rollUV, effectiveRollV, rimWave, bandWidth, bunchThickness, rampIn, rolledAmount, legPhase);

    float topEdge = effectiveRollV + rimWave;
    // Caller clips edgeClip. Keeping clip() out of this function avoids FXC's uninitialized-return warning.
    res.edgeClip = (half)(topEdge - rollUV.y);
    res.active = (half)rampIn;
    if (bandWidth <= 1e-5 || rampIn <= 1e-4)
        return res;

    float distBelow = topEdge - rollUV.y;
    // Soft lower-lip contact shadow just beneath the rolled donut cuff (t in [0.92, 1.24]).
    float tRaw = distBelow / bandWidth;
    if (tRaw > 0.86 && tRaw < 1.34)
    {
        float underShadow = exp(-pow((tRaw - 1.04) / 0.15, 2.0)) * 0.34 * rampIn;
        res.contactAO = (half)(1.0 - underShadow);
    }

    if (tRaw >= 0.0 && tRaw <= 1.0)
    {
        float t = saturate(tRaw);
        float arch = sin(3.14159265 * t);
        float torusProfile = pow(max(arch, 0.0), 0.62);
        res.bunchMask = (half)saturate(torusProfile * 1.35 * rampIn);

        // Multi-fold concentric silk pleat phase with gentle organic circumferential waviness.
        float foldFreq = lerp(3.4, 5.8, smoothstep(0.05, 0.85, rolledAmount));
        float waveJitter = sin(legPhase * 2.0 + 0.4) * 0.55 + cos(legPhase * 3.0 - 0.8) * 0.30;
        float pleatAngle = t * foldFreq * 6.2831853 + waveJitter;
        float pleatSin = sin(pleatAngle);
        float pleatCos = cos(pleatAngle);

        // Crease valley AO between concentric rolled folds + subtle top/bottom tuck darkening.
        float valley = (0.5 - 0.5 * pleatSin) * arch;
        float edgeTuck = pow(1.0 - arch, 2.0) * 0.24;
        float totalAO = 1.0 - saturate((valley * 0.44 + edgeTuck) * rampIn);
        res.contactAO = (half)min((float)res.contactAO, clamp(totalAO, 0.44, 1.0));
        res.sheenCrown = (half)saturate(pow(max(0.5 + 0.5 * pleatSin, 0.0), 1.6) * arch * rampIn);

        // Project half-torus macro curvature + concentric pleat slope along world V-tangent via Jacobian.
        // Note: t increases as rollUV.y decreases (dt/dv < 0), so +dv points toward the top rolled crown.
        float macroGradV = cos(3.14159265 * t) * 0.56 * rampIn;
        float microGradV = -pleatCos * (0.34 * arch * rampIn);
        float gradU = (cos(legPhase * 2.0 + 0.4) * 0.06) * arch * rampIn;
        float gradV = macroGradV + microGradV;

        float det = ddxRoll.x * ddyRoll.y - ddxRoll.y * ddyRoll.x;
        if (abs(det) > 1e-12)
        {
            float invDet = 1.0 / det;
            float3 dpdu = (dpx * ddyRoll.y - dpy * ddxRoll.y) * invDet;
            float3 dpdv = (dpy * ddxRoll.x - dpx * ddyRoll.x) * invDet;
            float3 tU = dpdu * rsqrt(max(dot(dpdu, dpdu), 1e-8));
            float3 tV = dpdv * rsqrt(max(dot(dpdv, dpdv), 1e-8));
            outNormalDeltaWS = tV * clamp(gradV, -0.72, 0.72) + tU * clamp(gradU, -0.25, 0.25);
        }
    }

    return res;
}

#endif // _FT_STOCKING_ROLL

#endif // FAIRYTOON_STOCKING_INTERACT_INCLUDED
