export type Framebuffer = readonly [width: number, height: number];
export type Vec2 = readonly [number, number];
export type Vec3 = readonly [number, number, number];
export type Camera = {azimuth: number; elevation: number; distance: number; pivot: Vec3};
export type Version = 'v8' | 'v9';
export type Terrain = {
  preset: string; seed: number; grid: number; size: number;
  relief: number; scale: number; detail: number;
};
export type RenderControls = {
  mode: 'adaptive' | 'mesh';
  density: number; footprint: number; tileRadius: number; fastNormals: boolean;
  adaptive: boolean; pixelError: number; cull: boolean; waterFirst: boolean; wire: boolean;
  shadows: boolean; reflection: boolean; cacheReflection: boolean; water: boolean;
  waterSplats: boolean; waterResolve: boolean; waterDensity: number; waterError: number;
  waveAmplitude: number; underwater: boolean; caustics: boolean; waveShadows: boolean;
  inspectLight: boolean; lightRays: number; waterTint: boolean; causticStrength: number;
  refractionAmount: number; waterline: number; quality: number;
};
export type Scene = {
  name: string; exportVersion: Version; terrain: Terrain; camera: Camera;
  waveSeconds: number; probes: readonly Vec2[];
  triangleComparison?: boolean; renderOverrides?: Partial<RenderControls>;
};
export type Payload = {
  format: string;
  settings: Terrain | Omit<Terrain, 'size'>;
  coordinateSystem?: string;
  renderer?: string;
  origin: Vec2;
  worldSize: number;
  patchSize: number;
  waterLevel: number;
  patches: {origin: Vec2; heights: number[]}[];
  collision: {spacing: number; origin: Vec2; heightRows: number[][]};
};
export type TerrainSampler = {
  sampleHeight(x: number, z: number): number;
  sampleNormal(x: number, z: number): Vec3;
};
export type GoldenHooks = {
  frame(milliseconds: number): void;
  setCamera(camera: Camera): void;
  config(): Record<string, number | boolean>;
};
export type FrameStats = {
  terrainRevision: number; worldSize: number; cameraPivot: Vec3; cameraDistance: number;
  lightSpan: number; patchCount: number; coefficientCount: number; count: number;
  mode: number; width: number; height: number; visiblePatches: number;
  reflectionRendered: boolean; groundLit: boolean; sceneComposited: boolean;
  waterSplats: boolean; resolvedWater: boolean; waterCount: number; waterPatches: number;
  waterTriangles: number; caustics: boolean; waveShadows: boolean; inspectLight: boolean;
  lightRays: number; cacheReflection: boolean; glError: number; fps: number | null;
  gpuTimerSupported: boolean; gpuMs: number | null; gpuFps: number | null;
};
export type MeasuredFrame = FrameStats & {
  drawCalls: number; config: ReturnType<GoldenHooks['config']>;
  submitMs?: number; completedMs?: number;
};
export type CaptureMetrics = {
  renderer: string; version: string; samples: number;
  stats: MeasuredFrame[]; orbit: MeasuredFrame[];
  userAgent?: string; egl?: string; pointLimit?: number;
  completedMs?: number[]; orbitCompletedMs?: number[];
};
export type FixtureExpected = {
  sha256: string; patches: number; collisionSamplesPerAxis: number;
  maxSeamHeight: number; maxSeamSlope: number; maxCollisionError: number;
  samples: {x: number; z: number; height: number; normal: number[]}[];
};
