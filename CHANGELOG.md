# Changelog

## 0.7.0

- Stocking wardrobe interaction on `FairyToon` and `FairyToon/TwoPassTransparent` (off by default): `_UseStockingPull` (`_FT_STOCKING_PULL`) applies a world-space pinch with an outward-normal clamp, and `_UseStockingRoll` (`_FT_STOCKING_ROLL`) rolls the stocking down from UV1 or object height, including the bunched ring, clip, and contact shading. Runtime vectors (`_PullOriginWS`, `_PullDeltaWS`, `_RollDownParams`, `_RollFallbackBounds`) stay hidden; the inspector exposes the toggles and `_StockingRollUVMode`. Object Height clip uses the undeformed mesh position on every coverage pass. Outline, SeeThroughMask / FakeShadow / EarlyZ, and MotionVectors follow the same deform and clip. MotionVectors use `_Prev*` history only when `_StockingHistoryValid` is 1; otherwise previous deformation matches the current pose so a static interaction does not write false velocity. The integration must write the flag back to 0 when pull/roll stops, the renderer or material slot changes, or the property block is cleared.
- CharacterMaskPass builds `_FT_CharacterDepth` from `cameraTargetDescriptor` so cameras that render to the backbuffer or an offscreen RT without intermediate attachments no longer fail on imported `backBufferDepth`.

## 0.6.0

- Stocking combat tear on `FairyToon` and `FairyToon/TwoPassTransparent` (off by default): `_UseStockingTear` (`_FT_STOCKING_TEAR`) samples a 2x2 physics atlas and ladder-weave map, cuts holes before sheer/wetness, draws tangent silk ladders, and guards the UV1 crotch. Runtime tear spots/runs stay hidden MaterialPropertyBlock fields.
- Endfield Depth Edge Rim is directional (day follows the light, night follows world up). Light Rim and Fresnel rim keep a dark-cloth floor (`lerp(0.42, diffuseLit, _EFRimAlbedo)`). Removed `_EFHairStrandLines` / `_EFHairStrandFreq`; materials that had Strand Lines above 0 lose that hair stripe modulation.

## 0.5.0

- **Breaking (Wetness):** Replaced FairyToon's procedural limb-bone trails and droplets (`_WetStreakAmount/Scale/Darken/Bump/Flow/Axis`, `_WetDropAmount/Scale`, `_WetGlintAmount`, and `FairyToonWetness.trailAnimator` / `_FT_WetBone*` globals) with animated 8x8 flipbook rain streaks projected biplanarly in the character root frame (`_FT_WetRainMask`, `_FT_WetRainNormal`, `_FT_WetRain0/1`, `_FT_WetRootPos/Right/Forward`, and per-material `_WetRainAmount`). Technique reference: Unity樱花兔 RainDecal tutorial; textures are supplied by the consumer via `FairyToonWetness`.
- Retained step-1 soak/water-volume darkening (`FairyToonApplyWet`, `FairyToonWaterVolume`) and dry haze loss (`_WetHaze`), plus anisotropic GGX film glint and probe reflection (`_WetFilm`, `_WetSmoothness`, `_WetFilmStretch`, `_WetSpecular`).

## 0.4.0

- Sheer denier and two-pass transparent stocking foundation (all new controls default to 0.3.0 output, leaving existing materials unchanged):
  - Extended `_Sheer*` in `FairyToon` and `FairyToon/TwoPassTransparent` with `_SheerMask` (R-channel sheer zone mask to keep thigh bands, waistbands, seams, and gussets opaque), `_SheerNormalStrength` (defaults to 1; blends geometric and mapped normals for flicker-free silhouettes over knit normal maps), `_SheerRimAlpha` (defaults to 0 = preserve base alpha; pulls grazing silhouettes toward opaque while keeping transparent holes clear), and `_SheerUnattenuatedGloss` (defaults to 0; compensates `SrcAlpha` attenuation on Endfield direct/env specular, clearcoat, and fabric sheen across sheer centers).
  - Added `FairyToon/TwoPassTransparent` shader with depth-priming `PrePass` (`SRPDefaultUnlit`, supporting `_PreCull`, `_PreZWrite`, `_PreZTest`, `_PreCutoff`, `_PreOffsetFactor`, `_PreOffsetUnits`) + full `UniversalForward` pass (including `_FT_ENDFIELD`, `_FT_WET`, `_Sheer*`, `_Bump2ndMap`, `MatCap 1/2`, `RimShade`, `RimLight`), mapped automatically from lilToon `TwoPassTransparent` in `FairyToonConverter` and managed by `FairyToonMaterialSetup` (with `ShadowCaster` / `FairyToonCharacterShadow` disabled by default).
  - Added `FairyToonEndfieldSurfaceClass.SheerStocking` and `FairyToonConvertOptions.PreserveUnmaskedMatCap` in `FairyToonEndfieldUpgrader` so transparent sheer/stocking materials preserve unmasked MatCap 1st/2nd and are not crushed by `DarkRimShadeMesh`.

## 0.3.0

- Endfield P0+P1 material punch upgrade (all new controls default to 0, leaving 0.2.3 materials unchanged):
  - Baked AO fallback from `_ShadowBorderMask.r` when `_PBRMap` is unbound (outside face and eye), plus Jimenez 2016 Multi-Bounce Colored AO (`_EFMultiBounceAO`) and 6-tap character-only depth Contact AO (`_EFContactAO`, `_EFContactAORadius`, `_EFContactAOBias`).
  - Screen-space normal Curvature micro-shading (`_EFCurvature`, `_EFCurvatureScale`) outside face/eye/hair.
  - Cloth/metal environment reflection contrast (`_EFEnvContrast`) with view-reflection (`viewR`) high-contrast chrome dome, Schlick metal grazing tint (`_EFMetalGrazingColor`), dark-safe non-metal microfiber Fabric Sheen (`_EFFabricSheen`), and dielectric Clearcoat (`_EFClearcoat`, `_EFClearcoatSmoothness`) isolated from metals (`1 - metallic`) with sub-pixel bevel AA and 82% micro-normal retention.
  - Lowered Endfield GSAA minimum floor from `0.5` to `0.15` so pebbled leather and knit normal maps retain micro-specular crispness.
  - Fixed `_GlitterColor` Gamma-HDR metadata parity across all four shaders (`[FairyToonHDR]`, matching lilToon `[lilHDR]` in Linear color space).
  - `FairyToonTextureTools.PackPBRFromLilToonMaterial` helper for packing lilToon metal/MatCap masks, smoothness, and AO maps into an Endfield `_PBRMap`.
  - Lossless opt-in Endfield 0.3.0 upgrade pipeline in `FairyToonConverter` (`FairyToonConvertOptions.UpgradeToEndfield`, `FairyToonEndfieldUpgrader`, context menu `Assets/FairyToon/Convert lilToon Material to Endfield (copy)`, and converter window controls) with deterministic surface & BrightSilver/SmokedGunmetal classification, automatic `_PBRMap` packing, authored Outline/RimShade/Rim/Glitter preservation, and `FairyToonConvertProfile` precedence.

## 0.2.3

- Camera-aligned character shadows sample only the caster's own atlas tile. The main-light atlas can still cast between characters, and Unity scene shadows are independent.
- `FairyToonCharacter` uses the shader user value of its mesh renderers for the atlas owner while enabled and restores the previous value on disable.

## 0.2.2

- Main Color 2nd/3rd Reset UV matches the ten writes in lilToon 2.4.1. Texture tiling, offset and Scroll/Rotate survive the reset. Animation preview callbacks and grouped Undo still apply.

## 0.2.1

- Transparent hair converted to Cutout moves out of the transparent queue. Reset UV on Main 2nd/3rd respects animation preview and groups asset edits into one Undo. The first TwoPass Fur shell starts with depth writes and alpha to coverage enabled.

- The inspector now follows lilToon's section boxes, HDR swatch, and shared en/ja/zh-Hans labels where the shader has the property.
- Keyword sync is per material for the write that just happened. Paste and Reset use one undo group and ignore a texture scale when that texture property is absent. From Shader keeps render queue -1. Dissolve edits keep the other vector components. Decal uses Mirror Mode and Copy Mode.
- Inspector layout follows lilToon 2.4.1 where the shader has the property: version and help foldouts, rendering mode under search, feature toggles inside the section, nested shadow and rendering boxes, MatCap order, and blend-mode labels. Sections the shader does not implement stay absent. FairyToon-only sections stay.
- Inspector only. Advanced / Preset / Shader Setting replace Simple / Advanced. Search matches the drawn label and tooltip, not only the property name. Main Color 1st is a label and gear; Color Adjust shows the mask, then hue / saturation / value / gamma, with a reset. Alpha Mask puts its gear on the Mode row, including on Refraction, and shows only a warning on Opaque. Scalar reads follow ShaderLab: legacy `Int` is a float, `Integer` is a real int. Paste and Reset do nothing when the values already match. Keyword sync runs when a property write hits the asset, including animation mode with no callback, and is skipped only when `applyPropertyCallback` returns true. Texture scale still copies to the first target and can be undone. Rendering uses Unity's queue, instancing, and double-sided GI controls. Language can follow the editor. No shader or material-default change.

## 0.2.0 (2026-11-17)

- Endfield: **Exposure** on `FairyToonCharacter` (default 1) scales the normalised main light without changing the sun / shade state, plus **Follow Light Intensity** and **Reference Luminance** so a dim light gives a dim key. Global `_FT_EFExposure`.
- Endfield: **ambient cap** on `FairyToonCharacter` (off by default): Ambient Max Luminance, Ambient Saturation and Light Ceiling, so a strongly coloured scene probe cannot wash a character out. Global `_FT_EFAmbientCap`.
- Defaults and materials without `FairyToonCharacter` render as in 0.1.0. No material, keyword or sampler change.

## 0.1.0

- As developed in LiminalNW (`Packages/com.nw.fairytoon`, LiminalNW 106c8bd). That history stays in LiminalNW; this repository starts from it.
