# composites an RGBA png over a flat background (to look at alpha textures): blender -b --python preview.py -- in.png out.png [scale]
import bpy, sys, numpy as np
a = sys.argv[sys.argv.index("--") + 1:]
img = bpy.data.images.load(a[0]); img.colorspace_settings.name = 'Non-Color'
w, h = img.size
px = np.zeros(w * h * 4, np.float32); img.pixels.foreach_get(px); px = px.reshape(h, w, 4)
bg = np.array([0.62, 0.72, 0.85], np.float32)
out = np.ones((h, w, 4), np.float32)
out[..., :3] = px[..., :3] * px[..., 3:4] + bg * (1 - px[..., 3:4])
o = bpy.data.images.new("o", w, h); o.colorspace_settings.name = 'Non-Color'; o.pixels.foreach_set(out.ravel())
o.filepath_raw = a[1]; o.file_format = 'PNG'; o.save()
