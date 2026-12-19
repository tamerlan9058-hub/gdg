// Цвет неба Unity по направлениям: высота над горизонтом × угол по азимуту от солнца.
// Облака и всё, что ближе неба, на время снимков выключены; камера — над игроком, взгляд узкий.
// Результат — строки "elev az r g b" (sRGB 0..255) в tools/shots/unity_sky.txt.
var cam = Camera.main;
var planets = UnityEngine.Object.FindObjectsByType<PlanetFPS.PlanetTerrain>(FindObjectsSortMode.None);
PlanetFPS.PlanetTerrain home = null;
foreach (var p in planets) if (p.name.StartsWith("Planet 3")) home = p;
Vector3 up = (cam.transform.position - home.transform.position).normalized;
Vector3 sun = -RenderSettings.sun.transform.forward;
Vector3 sunFlat = Vector3.ProjectOnPlane(sun, up).normalized;
Vector3 side = Vector3.Cross(up, sunFlat);

var clouds = UnityEngine.Object.FindObjectsByType<PlanetFPS.PlanetClouds>(FindObjectsSortMode.None);
foreach (var c in clouds) c.enabled = false;

var go = new GameObject("SkySampler");
var sampler = go.AddComponent<Camera>();
sampler.CopyFrom(cam);
sampler.fieldOfView = 4f;
sampler.cullingMask = 0; // только небо
sampler.transform.position = cam.transform.position + up * 30f;
var rt = new RenderTexture(16, 16, 24, RenderTextureFormat.ARGB32);
sampler.targetTexture = rt;
var tex = new Texture2D(16, 16, TextureFormat.RGB24, false);
var sb = new System.Text.StringBuilder();
float[] elevs = { -2, 0, 2, 4, 7, 10, 15, 20, 30, 45, 60, 75, 90 };
float[] azs = { 0, 20, 45, 90, 135, 180 };
foreach (var e in elevs)
{
    foreach (var a in azs)
    {
        Vector3 flat = Quaternion.AngleAxis(a, up) * sunFlat;
        Vector3 dir = Mathf.Cos(e * Mathf.Deg2Rad) * flat + Mathf.Sin(e * Mathf.Deg2Rad) * up;
        sampler.transform.rotation = Quaternion.LookRotation(dir, Mathf.Abs(Vector3.Dot(dir, up)) > 0.99f ? sunFlat : up);
        sampler.Render();
        RenderTexture.active = rt;
        tex.ReadPixels(new Rect(0, 0, 16, 16), 0, 0);
        tex.Apply();
        Color sum = Color.black;
        foreach (var px in tex.GetPixels()) sum += px;
        sum /= 256f;
        sb.AppendLine(e + " " + a + " " + Mathf.RoundToInt(sum.r * 255) + " " + Mathf.RoundToInt(sum.g * 255) + " " + Mathf.RoundToInt(sum.b * 255));
    }
}
RenderTexture.active = null;
sampler.targetTexture = null;
rt.Release();
UnityEngine.Object.DestroyImmediate(go);
foreach (var c in clouds) c.enabled = true;
var sunElev = Mathf.Asin(Vector3.Dot(sun, up)) * Mathf.Rad2Deg;
System.IO.File.WriteAllText("C:/Users/BMO/Documents/RobloxProjects/Cosmos/tools/shots/unity_sky.txt", sb.ToString());
return "sun elevation " + sunElev + "\n" + sb.ToString();
