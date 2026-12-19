// Снимок Unity с точки над игроком: HEIGHT м вверх по вертикали планеты, взгляд по азимуту
// AZIMUTH° от направления на солнце (по часовой, если смотреть сверху), PITCH° вниз.
// Пишет tools/shots/NAME.png 1280×720. Подставляйте HEIGHT/AZIMUTH/PITCH/NAME через replace.
var cam = Camera.main;
PlanetFPS.PlanetTerrain home = null;
foreach (var p in UnityEngine.Object.FindObjectsByType<PlanetFPS.PlanetTerrain>(FindObjectsSortMode.None))
    if (p.name.StartsWith("Planet 3")) home = p;
var player = GameObject.Find("Player").transform.position;
Vector3 up = (player - home.transform.position).normalized;
Vector3 sun = -RenderSettings.sun.transform.forward;
Vector3 sunFlat = Vector3.ProjectOnPlane(sun, up).normalized;
Vector3 flat = Quaternion.AngleAxis(AZIMUTH, up) * sunFlat;
Vector3 dir = Quaternion.AngleAxis(PITCH, Vector3.Cross(up, flat)) * flat;

var go = new GameObject("ViewShot");
var shot = go.AddComponent<Camera>();
shot.CopyFrom(cam);
shot.transform.position = player + up * HEIGHT;
shot.transform.rotation = Quaternion.LookRotation(dir, up);
int w = 1280, h = 720;
var rt = new RenderTexture(w, h, 24, RenderTextureFormat.ARGB32);
shot.targetTexture = rt;
shot.Render();
RenderTexture.active = rt;
var tex = new Texture2D(w, h, TextureFormat.RGB24, false);
tex.ReadPixels(new Rect(0, 0, w, h), 0, 0);
tex.Apply();
RenderTexture.active = null;
shot.targetTexture = null;
rt.Release();
UnityEngine.Object.DestroyImmediate(go);
System.IO.File.WriteAllBytes("C:/Users/BMO/Documents/RobloxProjects/Cosmos/tools/shots/NAME.png", tex.EncodeToPNG());
UnityEngine.Object.DestroyImmediate(tex);
return "sun elevation " + Mathf.Asin(Vector3.Dot(sun, up)) * Mathf.Rad2Deg;
