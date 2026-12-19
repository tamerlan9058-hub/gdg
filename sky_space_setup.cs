// Шаг 1 снимка космоса: камера SkyCubeCam высоко над спавном, и PlanetSky следит за ней (поле
// m_Camera), чтобы за пару кадров пересчитать небо как из космоса. Шаг 2 — sky_cube.cs с MODE=space
// и CAMERA=SkyCubeCam, он же возвращает PlanetSky прежнюю камеру.
PlanetFPS.PlanetTerrain home = null;
foreach (var p in UnityEngine.Object.FindObjectsByType<PlanetFPS.PlanetTerrain>(FindObjectsSortMode.None))
    if (p.name.StartsWith("Planet 3")) home = p;
var player = GameObject.Find("Player").transform.position;
Vector3 radial = (player - home.transform.position).normalized;
var go = GameObject.Find("SkyCubeCam") ?? new GameObject("SkyCubeCam");
var cam = go.GetComponent<Camera>();
if (cam == null) cam = go.AddComponent<Camera>();
cam.CopyFrom(Camera.main);
cam.enabled = false;
cam.cullingMask = 0;
go.transform.position = player + radial * HEIGHT;
go.transform.rotation = Quaternion.LookRotation(Vector3.ProjectOnPlane(Vector3.forward, radial), radial);
var sky = UnityEngine.Object.FindFirstObjectByType<PlanetFPS.PlanetSky>();
var field = typeof(PlanetFPS.PlanetSky).GetField("m_Camera", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance);
field.SetValue(sky, cam);
return "space camera at " + HEIGHT + " m, PlanetSky follows it";
