// Кубическая карта неба Unity в осях стартовой рамки Roblox (src/client/FloatingOrigin): 6 граней
// 1024×1024, FOV 90°. Оси рамки переведены в оси Unity (z -> -z), поэтому снимок «смотрю вдоль D,
// верх U» в Unity — то же, что увидела бы камера Roblox, смотрящая вдоль D с верхом U: зеркала нет.
// MODE: "day" — небо над спавном, "space" — с высоты SPACE_HEIGHT м над планетой.
// Облака выключены (в Roblox свои), на снимок попадает только небо (cullingMask = 0).
// Пишет tools/shots/sky/MODE_<px|nx|py|ny|pz|nz>.png.
string mode = "MODE";
Vector3 R = new Vector3(1f, -0.000665f, -0.000502f).normalized;   // right рамки
Vector3 U = new Vector3(-0.000833f, -0.798289f, -0.602274f).normalized; // up рамки
Vector3 B = new Vector3(0f, -0.602274f, 0.798289f).normalized;      // back рамки

PlanetFPS.PlanetTerrain home = null;
foreach (var p in UnityEngine.Object.FindObjectsByType<PlanetFPS.PlanetTerrain>(FindObjectsSortMode.None))
    if (p.name.StartsWith("Planet 3")) home = p;
var player = GameObject.Find("Player").transform.position;
Vector3 radial = (player - home.transform.position).normalized;
Vector3 eye = player + radial * (mode == "space" ? SPACE_HEIGHT : 2f);

var clouds = UnityEngine.Object.FindObjectsByType<PlanetFPS.PlanetClouds>(FindObjectsSortMode.None);
foreach (var c in clouds) c.enabled = false;
// Без объёмных облаков небо рисует свой плоский слой — его тоже убираем.
var skyMat = RenderSettings.skybox;
float prevCover = skyMat.GetFloat("_CloudCoverage");
skyMat.SetFloat("_CloudCoverage", 0f);
// Шейдер неба берёт камеру из глобальных параметров PlanetSky, а не из камеры снимка.
Vector4 prevCam = Shader.GetGlobalVector("_PlanetSkyCamera");
float prevSpace = Shader.GetGlobalFloat("_PlanetSkySpace");
Vector4 prevUp = Shader.GetGlobalVector("_PlanetSkyUp");
Vector3 rel = eye - home.transform.position; // eye уже с учётом заданной камеры
// В космосе планету не рисуем (радиус 0): её рисует Roblox. Солнечный диск в обоих режимах — тоже
// Roblox (Sky.SunAngularSize), а в космосе солнце со сменой суток окажется не там — убираем и сияние.
Shader.SetGlobalVector("_PlanetSkyCamera", new Vector4(rel.x, rel.y, rel.z, mode == "space" ? 0f : prevCam.w));
Shader.SetGlobalVector("_PlanetSkyUp", new Vector4(radial.x, radial.y, radial.z, 1f));
if (mode == "space") Shader.SetGlobalFloat("_PlanetSkySpace", 1f);
float prevSunSize = skyMat.GetFloat("_SunSize");
float prevSunGlow = skyMat.GetFloat("_SunGlow");
Color prevSunColor = skyMat.GetColor("_SunColor");
skyMat.SetFloat("_SunSize", 0.002f);
if (mode == "space") { skyMat.SetFloat("_SunGlow", 0f); skyMat.SetColor("_SunColor", Color.black); }

string camName = "CAMERA";
var existing = string.IsNullOrEmpty(camName) ? null : GameObject.Find(camName);
var go = existing ?? new GameObject("SkyCube");
var cam = go.GetComponent<Camera>();
if (cam == null) cam = go.AddComponent<Camera>();
if (existing == null) cam.CopyFrom(Camera.main);
else eye = go.transform.position;
cam.fieldOfView = 90f;
cam.aspect = 1f;
cam.cullingMask = 0;
cam.transform.position = eye;
int n = 1024;
var rt = new RenderTexture(n, n, 24, RenderTextureFormat.ARGB32);
cam.targetTexture = rt;
var tex = new Texture2D(n, n, TextureFormat.RGB24, false);
var names = new[] { "px", "nx", "py", "ny", "pz", "nz" };
var dirs = new[] { R, -R, U, -U, B, -B };
// Верх снимка: у боковых граней — вверх рамки; у верхней — к -back, у нижней — к +back.
var ups = new[] { U, U, -B, B, U, U };
for (int i = 0; i < 6; i++)
{
    cam.transform.rotation = Quaternion.LookRotation(dirs[i], ups[i]);
    cam.Render();
    RenderTexture.active = rt;
    tex.ReadPixels(new Rect(0, 0, n, n), 0, 0);
    tex.Apply();
    System.IO.File.WriteAllBytes("C:/Users/BMO/Documents/RobloxProjects/Cosmos/tools/shots/sky/" + mode + "_" + names[i] + ".png", tex.EncodeToPNG());
}
RenderTexture.active = null;
cam.targetTexture = null;
rt.Release();
UnityEngine.Object.DestroyImmediate(go);
UnityEngine.Object.DestroyImmediate(tex);
var skyComp = UnityEngine.Object.FindFirstObjectByType<PlanetFPS.PlanetSky>();
typeof(PlanetFPS.PlanetSky).GetField("m_Camera", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance).SetValue(skyComp, null);
skyMat.SetFloat("_CloudCoverage", prevCover);
skyMat.SetFloat("_SunSize", prevSunSize);
skyMat.SetFloat("_SunGlow", prevSunGlow);
skyMat.SetColor("_SunColor", prevSunColor);
Shader.SetGlobalVector("_PlanetSkyCamera", prevCam);
Shader.SetGlobalFloat("_PlanetSkySpace", prevSpace);
Shader.SetGlobalVector("_PlanetSkyUp", prevUp);
foreach (var c in clouds) c.enabled = true;
Vector3 sun = -RenderSettings.sun.transform.forward;
return mode + " done; sun in frame axes (right, up, back) = (" + Vector3.Dot(sun, R).ToString("F4") + ", " + Vector3.Dot(sun, U).ToString("F4") + ", " + Vector3.Dot(sun, B).ToString("F4") + "), sun elevation " + (Mathf.Asin(Vector3.Dot(sun, radial)) * Mathf.Rad2Deg).ToString("F2");
