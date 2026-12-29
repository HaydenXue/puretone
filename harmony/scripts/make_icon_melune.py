import os
from PIL import Image, ImageFilter, ImageDraw

SRC = r"C:\Users\nx572\Doubao\chats\2026-12-25\new-chat-1\puretone-src\puretone-2.9.0-beta.3\android\app\src\main\res\mipmap-xxxhdpi"
DST_DIRS = [
    r"C:\Users\nx572\Doubao\chats\2026-12-25\new-chat-1\melune-harmony\AppScope\resources\base\media",
    r"C:\Users\nx572\Doubao\chats\2026-12-25\new-chat-1\melune-harmony\entry\src\main\resources\base\media",
]
OUT = r"C:\Users\nx572\Doubao\chats\2026-12-25\new-chat-1\melune-harmony\out\icon"
os.makedirs(OUT, exist_ok=True)

S = 1024

comp = Image.open(os.path.join(SRC, "ic_launcher_melune.png")).convert("RGB")
W, H = comp.size

# ---- 1) 量出原图标里白色音符的相对位置，后面按同样比例放前景 ----
px = comp.load()
minx, miny, maxx, maxy = W, H, -1, -1
for y in range(H):
    for x in range(W):
        r, g, b = px[x, y]
        if r > 205 and g > 205 and b > 215:  # 白色音符
            if x < minx: minx = x
            if y < miny: miny = y
            if x > maxx: maxx = x
            if y > maxy: maxy = y
bx0, by0, bx1, by1 = minx / W, miny / H, (maxx + 1) / W, (maxy + 1) / H
print("glyph bbox(rel):", round(bx0, 3), round(by0, 3), round(bx1, 3), round(by1, 3))

# ---- 2) 背景：按原图标四角与中心采样做斜向渐变 + 上方微光，不掺白色音符 ----
tl = px[6, 6]
tr = px[W - 7, 6]
bl = px[6, H - 7]
br = px[W - 7, H - 7]
ct = px[W // 2, int(H * 0.2)]
print("corners:", tl, tr, bl, br, "top-center:", ct)

bg = Image.new("RGB", (S, S))
d = ImageDraw.Draw(bg)
for y in range(S):
    for_ = None
# 逐行画：横向在 tl->tr 与 bl->br 之间插值，纵向 tl行 -> bl行
def lerp(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))

pal = bg.load()
for y in range(S):
    ty = y / (S - 1)
    left = lerp(tl, bl, ty)
    right = lerp(tr, br, ty)
    for x in range(S):
        pal[x, y] = lerp(left, right, x / (S - 1))

# 中上方那一抹亮光
glow = Image.new("L", (S, S), 0)
gd = ImageDraw.Draw(glow)
gd.ellipse((int(S * 0.18), int(-S * 0.14), int(S * 0.72), int(S * 0.42)), fill=90)
glow = glow.filter(ImageFilter.GaussianBlur(radius=110))
bg = Image.composite(Image.new("RGB", (S, S), (110, 140, 226)), bg, glow.point(lambda v: int(v * 0.55)))

# 底部略压暗，贴近原图的厚重感
shade = Image.new("L", (S, S), 0)
sd = ImageDraw.Draw(shade)
sd.rectangle((0, int(S * 0.72), S, S), fill=70)
shade = shade.filter(ImageFilter.GaussianBlur(radius=90))
bg = Image.composite(Image.new("RGB", (S, S), (18, 22, 54)), bg, shade.point(lambda v: int(v * 0.5)))

bg.save(os.path.join(OUT, "background.png"))

# ---- 3) 前景：安卓前景层是透明底白色音符，缩放/平移到与原图同样的相对位置 ----
fg_src = Image.open(os.path.join(SRC, "ic_launcher_melune_foreground.png")).convert("RGBA")
alpha = fg_src.split()[-1]
abox = alpha.getbbox()
print("fg alpha bbox:", abox, "of", fg_src.size)

target_w = (bx1 - bx0) * S
target_h = (by1 - by0) * S
scale = min(target_w / (abox[2] - abox[0]), target_h / (abox[3] - abox[1]))
fg_scaled = fg_src.resize(
    (max(1, round(fg_src.width * scale)), max(1, round(fg_src.height * scale))), Image.LANCZOS
)
# 缩放后 alpha bbox 也跟着缩放
sb = fg_scaled.split()[-1].getbbox()
fg_layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
place_x = round(bx0 * S) - sb[0]
place_y = round(by0 * S) - sb[1]
fg_layer.paste(fg_scaled, (place_x, place_y), fg_scaled)

# 原图标音符外面有一圈很淡的辉光，补一层（只在前景层里，不污染背景）
glow_alpha = fg_layer.split()[-1].filter(ImageFilter.GaussianBlur(radius=26)).point(lambda v: int(v * 0.30))
glow_layer = Image.new("RGBA", (S, S), (255, 255, 255, 0))
glow_layer.putalpha(glow_alpha)
fg_out = Image.new("RGBA", (S, S), (0, 0, 0, 0))
fg_out.alpha_composite(glow_layer)
fg_out.alpha_composite(fg_layer)
fg_out.save(os.path.join(OUT, "foreground.png"))

# ---- 4) 合成 app_icon / startIcon（216×216）----
full = bg.convert("RGBA")
full.alpha_composite(fg_out)
full_216 = full.convert("RGB").resize((216, 216), Image.LANCZOS)

for dpath in DST_DIRS:
    os.makedirs(dpath, exist_ok=True)
    bg.save(os.path.join(dpath, "background.png"))
    fg_out.save(os.path.join(dpath, "foreground.png"))
    full_216.save(os.path.join(dpath, "app_icon.png"))
    full_216.save(os.path.join(dpath, "startIcon.png"))
    print("written ->", dpath)

# ---- 5) 预览 ----
prev = full.convert("RGB").resize((512, 512), Image.LANCZOS)
prev.save(os.path.join(OUT, "preview_square.png"))
mask = Image.new("L", (512, 512), 0)
ImageDraw.Draw(mask).ellipse((0, 0, 511, 511), fill=255)
cir = Image.new("RGB", (512, 512), (10, 11, 20))
cir.paste(prev, (0, 0), mask)
cir.save(os.path.join(OUT, "preview_circle.png"))
print("done")

