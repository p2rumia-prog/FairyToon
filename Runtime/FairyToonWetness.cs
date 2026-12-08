using UnityEngine;

namespace NW.FairyToon
{
    /// <summary>Root-relative soak memory and flipbook rain for one FairyToon character. Polls water; no game-code dependencies.</summary>
    /// <remarks>Uses shader globals: only one enabled wet character may write them at a time.</remarks>
    [ExecuteAlways]
    [DisallowMultipleComponent]
    public sealed class FairyToonWetness : MonoBehaviour
    {
        [Tooltip("Seconds for full wetness to dry.")]
        [Min(0f)] public float dryTime = 90f;
        [Tooltip("Metres of wicking above the water surface.")]
        [Min(0f)] public float wickMargin = 0.04f;
        [Tooltip("Wetness gained per second while submerged.")]
        [Min(0f)] public float soakSpeed = 4f;
        [Tooltip("Fraction of the departure soak height lost before fully dry.")]
        [Range(0f, 1f)] public float lineSink = 0.3f;
        [Tooltip("Softness of the soak line, in metres.")]
        [Min(0.001f)] public float edgeWidth = 0.03f;
        [Tooltip("Rain intensity; game code may set this.")]
        [Range(0f, 1f)] public float rain;
        [Tooltip("Seconds to gain one unit of rain wetness.")]
        [Min(0f)] public float rainSoakTime = 20f;
        [Tooltip("Disable for deterministic captures: the four state properties remain fixed.")]
        public bool simulate = true;
        [Tooltip("Opt in to wetness simulation while editing. Off keeps serialized scene state unchanged.")]
        public bool simulateInEditMode;

        [Header("Rain Streaks (Flipbook)")]
        [Tooltip("8x8 grayscale rain-streak flipbook mask.")]
        public Texture2D rainMask;
        [Tooltip("8x8 tangent-space rain-streak normal flipbook aligned with rainMask.")]
        public Texture2D rainNormal;
        [Min(0.01f)] public float rainTileMetres = 0.33f;
        [Min(0f)] public float rainFps = 20f;
        [Range(0f, 1f)] public float rainDarken = 0.5f;
        [Range(0f, 1f)] public float rainWaterLevel = 0.062f;
        [Min(0f)] public float rainNormalStrength = 5f;
        [Range(0f, 1f)] public float rainNormalOpacity = 0.283f;
        [Range(0f, 1f)] public float rainGloss = 1f;

        [SerializeField] private float soakHeight;
        [SerializeField] private float wetness;
        [SerializeField] private float rainWetness;
        [SerializeField] private float timeSinceLeft;

        private static readonly int Wet0Id = Shader.PropertyToID("_FT_Wet0");
        private static readonly int Wet1Id = Shader.PropertyToID("_FT_Wet1");
        private static readonly int WetRainMaskId = Shader.PropertyToID("_FT_WetRainMask");
        private static readonly int WetRainNormalId = Shader.PropertyToID("_FT_WetRainNormal");
        private static readonly int WetRain0Id = Shader.PropertyToID("_FT_WetRain0");
        private static readonly int WetRain1Id = Shader.PropertyToID("_FT_WetRain1");
        private static readonly int WetRootPosId = Shader.PropertyToID("_FT_WetRootPos");
        private static readonly int WetRootRightId = Shader.PropertyToID("_FT_WetRootRight");
        private static readonly int WetRootForwardId = Shader.PropertyToID("_FT_WetRootForward");

        private bool hasOverride;
        private float overrideY;
        private bool drying;
        private float dryStartHeight, dryStartWetness;
        private double lastUpdateTime;

        public float SoakHeight
        {
            get => soakHeight;
            set { soakHeight = Mathf.Max(0f, Finite(value)); drying = false; }
        }
        public float Wetness
        {
            get => wetness;
            set { wetness = Mathf.Clamp01(Finite(value)); drying = false; }
        }
        public float RainWetness
        {
            get => rainWetness;
            set => rainWetness = Mathf.Clamp01(Finite(value));
        }
        public float TimeSinceLeft
        {
            get => timeSinceLeft;
            set => timeSinceLeft = Mathf.Max(0f, Finite(value));
        }
        public bool HasWaterSurface { get; private set; }
        public float WaterSurfaceY { get; private set; } = -100000f;

        public void SetWaterSurface(float worldY)
        {
            if (float.IsNaN(worldY) || float.IsInfinity(worldY)) { ClearWaterSurface(); return; }
            overrideY = worldY;
            hasOverride = true;
        }

        public void ClearWaterSurface() => hasOverride = false;

        private static float Finite(float value) => float.IsNaN(value) || float.IsInfinity(value) ? 0f : value;

        private void OnEnable()
        {
            lastUpdateTime = Time.realtimeSinceStartupAsDouble;
            drying = false;
            Push();
        }

        private void Update()
        {
            double now = Time.realtimeSinceStartupAsDouble;
            // ExecuteAlways only receives editor Update when the scene updates. Do not force editor updates,
            // and never consume the entire wall-clock gap after the editor was idle or a capture was frozen.
            bool playing = Application.IsPlaying(gameObject);
            float delta = playing ? Mathf.Max(0f, Time.deltaTime)
                : Mathf.Clamp((float)(now - lastUpdateTime), 0f, 0.1f);
            lastUpdateTime = now;
            if (!simulate || (!playing && !simulateInEditMode) || delta <= 0f) return;
            ResolveSurface();
            if (HasWaterSurface && WaterSurfaceY > transform.position.y)
            {
                soakHeight = Mathf.Max(soakHeight, WaterSurfaceY - transform.position.y + Mathf.Max(0f, wickMargin));
                wetness = Mathf.MoveTowards(wetness, 1f, Mathf.Max(0f, soakSpeed) * delta);
                timeSinceLeft = 0f;
                drying = false;
            }
            else
            {
                if (!drying)
                {
                    dryStartHeight = soakHeight;
                    dryStartWetness = wetness;
                    drying = true;
                }
                wetness = Mathf.MoveTowards(wetness, 0f, dryTime > 0f ? delta / dryTime : 1f);
                timeSinceLeft += delta;
                // Anchor at departure, not last frame: linear sinking without exponential/frame-rate drift.
                float dryProgress = dryStartWetness > 0f ? 1f - wetness / dryStartWetness : 1f;
                soakHeight = wetness > 0f ? dryStartHeight * (1f - Mathf.Clamp01(lineSink) * dryProgress) : 0f;
            }

            float target = Mathf.Clamp01(rain);
            float duration = rainWetness < target ? rainSoakTime : dryTime;
            rainWetness = Mathf.MoveTowards(rainWetness, target, duration > 0f ? delta / duration : 1f);
        }

        private void ResolveSurface()
        {
            float surface;
            HasWaterSurface = hasOverride;
            if (hasOverride) surface = overrideY;
            else HasWaterSurface = FairyToonWaterVolume.TryGetSurface(transform.position, out surface);
            WaterSurfaceY = HasWaterSurface ? surface : -100000f;
        }

        /// <summary>Publishes immediately without advancing time, for capture scripts and editor tools.</summary>
        public void Push()
        {
            ResolveSurface();
            Shader.SetGlobalVector(Wet0Id, new Vector4(transform.position.y + soakHeight, wetness, WaterSurfaceY, timeSinceLeft));
            Shader.SetGlobalVector(Wet1Id, new Vector4(rainWetness, Mathf.Max(0.001f, edgeWidth), 0f, 0f));

            bool bound = rainMask != null && rainNormal != null;
            Shader.SetGlobalTexture(WetRainMaskId, rainMask);
            Shader.SetGlobalTexture(WetRainNormalId, rainNormal);
            Shader.SetGlobalVector(WetRain0Id, new Vector4(
                Mathf.Max(0.01f, Finite(rainTileMetres)),
                Mathf.Max(0f, Finite(rainFps)),
                Mathf.Clamp01(Finite(rainDarken)),
                Mathf.Clamp01(Finite(rainWaterLevel))));
            Shader.SetGlobalVector(WetRain1Id, new Vector4(
                Mathf.Max(0f, Finite(rainNormalStrength)),
                Mathf.Clamp01(Finite(rainNormalOpacity)),
                Mathf.Clamp01(Finite(rainGloss)),
                bound ? 1f : 0f));

            Vector3 p = transform.position;
            Vector3 r = transform.right;
            Vector3 f = transform.forward;
            Shader.SetGlobalVector(WetRootPosId, new Vector4(p.x, p.y, p.z, 0f));
            Shader.SetGlobalVector(WetRootRightId, new Vector4(r.x, r.y, r.z, 0f));
            Shader.SetGlobalVector(WetRootForwardId, new Vector4(f.x, f.y, f.z, 0f));
        }

        private void LateUpdate() => Push();

        private void OnDisable()
        {
            Shader.SetGlobalVector(Wet0Id, Vector4.zero);
            Shader.SetGlobalVector(Wet1Id, Vector4.zero);
            Shader.SetGlobalTexture(WetRainMaskId, null);
            Shader.SetGlobalTexture(WetRainNormalId, null);
            Shader.SetGlobalVector(WetRain0Id, Vector4.zero);
            Shader.SetGlobalVector(WetRain1Id, Vector4.zero);
            Shader.SetGlobalVector(WetRootPosId, Vector4.zero);
            Shader.SetGlobalVector(WetRootRightId, Vector4.zero);
            Shader.SetGlobalVector(WetRootForwardId, Vector4.zero);
        }
    }
}
