"""Render Unity's main camera (or a given camera) to a 1280x720 PNG via execute_code.

Usage: python unity_shot.py <out-name> [camera-name]
Writes <scratchpad>/<out-name>.png
"""
import json
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
name = sys.argv[1]
camera = sys.argv[2] if len(sys.argv) > 2 else ""
out = os.path.join(HERE, "shots", name + ".png").replace("\\", "/")

code = r'''
var camName = "%CAM%";
Camera cam = string.IsNullOrEmpty(camName) ? Camera.main : GameObject.Find(camName)?.GetComponent<Camera>();
if (cam == null) return "no camera";
int w = 1280, h = 720;
var rt = new RenderTexture(w, h, 24, RenderTextureFormat.ARGB32);
var prev = cam.targetTexture;
cam.targetTexture = rt;
cam.Render();
var prevActive = RenderTexture.active;
RenderTexture.active = rt;
var tex = new Texture2D(w, h, TextureFormat.RGB24, false);
tex.ReadPixels(new Rect(0, 0, w, h), 0, 0);
tex.Apply();
cam.targetTexture = prev;
RenderTexture.active = prevActive;
System.IO.File.WriteAllBytes("%OUT%", tex.EncodeToPNG());
UnityEngine.Object.DestroyImmediate(tex);
rt.Release();
return cam.name + " pos=" + cam.transform.position + " fwd=" + cam.transform.forward;
'''.replace("%CAM%", camera).replace("%OUT%", out)

args = json.dumps({"action": "execute", "code": code})
subprocess.run([sys.executable, os.path.join(HERE, "unity_mcp.py"), "call", "execute_code", args])
print("FILE:", out)
