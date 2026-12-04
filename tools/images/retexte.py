"""Remplace un texte clair (ou foncé) d'une image par sa traduction.
Usage : python3 retexte.py source.png sortie.png specs.json
specs = [{"box":[x0,y0,x1,y1], "fr":"TEXTE", "align":"left|right|center",
          "angle":"auto"|degrés, "dark":false, "seuil":170, "font":"Inter-Bold",
          "squeeze":0.86, "lignes":false, "interligne":null}]
Dans la boîte, le texte d'origine est repéré par seuil de luminosité, effacé par
diffusion des pixels voisins, puis le français est dessiné avec la même hauteur
de capitales, la même couleur et le même alignement. Un texte incliné est
redressé (angle auto ou donné, sens trigonométrique), traité, puis remis en place.
Avec "lignes": true, le français est renvoyé à la ligne dans la largeur de la boîte."""
import json, sys
import numpy as np
from PIL import Image, ImageDraw, ImageFont, ImageFilter

FONTS = "/usr/share/fonts/opentype/inter/"

def efface(a, m):
    # Diffusion : chaque pixel masqué prend la moyenne de ses voisins connus, couche par couche.
    a = a.astype(np.float32); m = m.copy()
    for _ in range(300):
        if not m.any(): break
        known = ~m; acc = np.zeros_like(a); cnt = np.zeros(m.shape, np.float32)
        for dy, dx in ((-1,0),(1,0),(0,-1),(0,1),(-1,-1),(1,1),(-1,1),(1,-1)):
            k = np.roll(np.roll(known, dy, 0), dx, 1)
            acc += np.roll(np.roll(a, dy, 0), dx, 1) * k[..., None]; cnt += k
        fill = m & (cnt > 0); a[fill] = acc[fill] / cnt[fill][:, None]; m &= ~fill
    return a.astype(np.uint8)

def masque_texte(reg, sp):
    luma = reg[..., :3].astype(int).mean(axis=2)
    if sp.get("relatif"):  # fond en dégradé : texte foncé = nettement sous le fond local (max des voisins)
        fondl = np.array(Image.fromarray(luma.astype(np.uint8)).filter(ImageFilter.MaxFilter(sp.get("voisins", 31)))).astype(int)
        return luma < fondl - sp["relatif"]
    return (luma < sp.get("seuil", 90)) if sp.get("dark") else (luma > sp.get("seuil", 170))

def meilleur_angle(im, box, sp):
    best = (0, -1)
    cx, cy = (box[0] + box[2]) / 2, (box[1] + box[3]) / 2  # sert seulement à estimer l'angle
    for a in np.arange(-20, 20.01, 0.5):
        r = np.array(im.rotate(a, center=(cx, cy), resample=Image.BILINEAR))[box[1]:box[3], box[0]:box[2]]
        p = masque_texte(r, sp).sum(axis=1).astype(float); s = p.var()
        if s > best[1]: best = (a, s)
    return best[0]

def police(sp, taille):
    f = sp.get("font", "Inter-Bold")
    return ImageFont.truetype(f if f.startswith("/") else FONTS + f + ".otf", taille)

def coupe(texte, font, sq, largeur, retrait=0):
    lignes = []
    for para in texte.split("\n"):  # "\n" dans le français = retour à la ligne voulu
        for p in "!?:;»": para = para.replace(" " + p, "\u00a0" + p)  # pas de ponctuation seule en début de ligne
        cur = ""
        for mot in para.split(" "):
            t = (cur + " " + mot).strip()
            if cur and font.getlength(t) * sq > largeur - (retrait if not lignes else 0): lignes.append(cur); cur = mot
            else: cur = t
        lignes.append(cur)
    return lignes

def un_texte(im, sp):
    x0, y0, x1, y1 = sp["box"]
    if sp.get("efface") is False:  # dessin seul, dans une zone déjà effacée par une spec précédente
        return dessine(Image.fromarray(np.array(im)), sp, tuple(sp["couleur"]) + (255,), x0, sp["y"], x0, x1, None, None), None
    reg = np.array(im)[y0:y1, x0:x1]
    txt = masque_texte(reg, sp)
    ys, xs = np.nonzero(txt)
    if len(ys) == 0: raise SystemExit(f"aucun texte dans {sp['box']}")
    couleur = tuple(sp.get("couleur") or (int(c) for c in np.median(reg[txt][:, :3], axis=0))) + (255,)
    mk = np.array(Image.fromarray((txt * 255).astype(np.uint8)).filter(ImageFilter.MaxFilter(sp.get("dilate", 5)))) > 0
    arr = np.array(im); full = np.zeros(arr.shape[:2], bool); full[y0:y1, x0:x1] = mk
    if sp.get("hors_canevas"):  # coins vides du canevas tourné : à remplir, pas à recopier
        full |= arr[..., 3] == 0
    fond = sp.get("fond")
    if isinstance(fond, int):  # papier ligné vide : on recopie la même zone, fond lignes plus bas
        arr[y0:y1, x0:x1, :3][mk] = arr[y0 + fond:y1 + fond, x0:x1, :3][mk]
    elif fond == "interp":  # fond en dégradé sous un texte flou : chaque ligne de la boîte = fondu entre ses deux bords
        g, d = arr[y0:y1, x0 - 3:x0, :3].mean(1), arr[y0:y1, x1:x1 + 3, :3].mean(1)
        ok_g, ok_d = arr[y0:y1, x0 - 3:x0, 3].min(1) > 0, arr[y0:y1, x1:x1 + 3, 3].min(1) > 0
        g[~ok_g] = d[~ok_g]; d[~ok_d] = g[~ok_d]  # bord hors du canevas tourné : on prend l'autre
        t = np.linspace(0, 1, x1 - x0)[None, :, None]
        arr[y0:y1, x0:x1, :3] = (g[:, None] * (1 - t) + d[:, None] * t).astype(np.uint8)
    elif fond:  # aplat de couleur [r, g, b]
        arr[y0:y1, x0:x1, :3][mk] = fond
    else:
        arr[..., :3] = efface(arr[..., :3], full)
    tx0, tx1, ty0, ty1 = xs.min() + x0, xs.max() + x0, ys.min() + y0, ys.max() + y0
    sp["cap_mesure"] = int(ty1 - ty0 + 1)
    if sp.get("fr") is None: return Image.fromarray(arr), full  # effacement seul
    return dessine(Image.fromarray(arr), sp, couleur, tx0, sp.get("y", ty0), x0, x1, tx1, ty1 - ty0 + 1), full

def dessine(out, sp, couleur, tx0, ty0, x0, x1, tx1, haut):
    sq = sp.get("squeeze", 0.86)
    cap = sp.get("cap") or haut
    f = police(sp, 10); hc = f.getbbox("H")[3] - f.getbbox("H")[1]
    f = police(sp, max(6, round(10 * cap / hc)))
    al = sp.get("align", "left")
    if sp.get("lignes"):
        il = sp.get("interligne", round(cap * 1.75)); r = sp.get("retrait", 0); y = ty0
        for i, ligne in enumerate(coupe(sp["fr"], f, sq, x1 - tx0, r)):
            colle(out, ligne, f, sq, couleur, tx0 + (r if i == 0 else 0) if al == "left" else None, y, sp, x0, x1)
            y += il
        return out
    colle(out, sp["fr"], f, sq, couleur, {"left": tx0, "right": -(tx1 or x1), "center": None}[al], ty0, sp, x0, x1,
          centre=sp.get("cx") or ((tx0 + tx1) / 2 if tx1 is not None else None))
    return out

def colle(out, texte, f, sq, couleur, ancre, ytop, sp, x0, x1, centre=None):
    bb = f.getbbox(texte); w, h = bb[2] - bb[0], bb[3] - bb[1]
    layer = Image.new("RGBA", (w + 6, h + 6), (0, 0, 0, 0)); d = ImageDraw.Draw(layer)
    if sp.get("ombre"):  # ombre portée sombre, comme le texte d'origine
        for o in (1, 2): d.text((2 + o - bb[0], 2 + o - bb[1]), texte, font=f, fill=tuple(sp["ombre"]) + (255,))
    if sp.get("contour"):  # liseré sombre d'un pixel (polices pixel des vieilles affiches)
        for o in ((-1,-1),(0,-1),(1,-1),(-1,0),(1,0),(-1,1),(0,1),(1,1)):
            d.text((2 + o[0] - bb[0], 2 + o[1] - bb[1]), texte, font=f, fill=tuple(sp["contour"]) + (255,))
    d.text((2 - bb[0], 2 - bb[1]), texte, font=f, fill=couleur)
    if sp.get("barre"):  # texte barré
        yb = 2 + (f.getbbox("x")[1] + f.getbbox("x")[3]) / 2 - bb[1]; d.line([(2, yb), (2 + w, yb)], fill=couleur, width=max(1, h // 10))
    layer = layer.resize((max(1, round(layer.width * sq)), layer.height), Image.LANCZOS)
    maxw = sp.get("maxw", x1 - x0)
    if layer.width > maxw: layer = layer.resize((maxw, layer.height), Image.LANCZOS)
    if ancre is None: px = (centre if centre is not None else (x0 + x1) / 2) - layer.width / 2
    elif ancre >= 0: px = ancre - 2
    else: px = -ancre - layer.width + 3
    py = ytop - 2 - (f.getbbox("H")[1] - bb[1])
    out.alpha_composite(layer, (int(round(px)), int(round(py))))

def recadre(t, taille):
    l = (t.width - taille[0]) // 2; h = (t.height - taille[1]) // 2
    return t.crop((l, h, l + taille[0], h + taille[1]))

def apercu(src, dst, a):
    """Image tournée de a degrés (canevas agrandi) avec graduations, pour choisir les boîtes."""
    im = Image.open(src).convert("RGB").rotate(a, expand=True, resample=Image.BICUBIC); d = ImageDraw.Draw(im)
    for x in range(0, im.width, 32): d.line([(x, 0), (x, 6)], fill=(255, 0, 0)); d.text((x + 1, 7), str(x), fill=(255, 0, 0))
    for y in range(0, im.height, 32): d.line([(0, y), (6, y)], fill=(255, 0, 0)); d.text((7, y + 1), str(y), fill=(255, 0, 0))
    im.save(dst)

def traite(src, dst, specs):
    im = Image.open(src).convert("RGBA")
    c = (im.width / 2, im.height / 2)
    for sp in specs:
        a = sp.get("angle", 0)
        if not a:
            im, _ = un_texte(im, sp); continue
        # texte incliné : "box" est donnée dans l'image tournée de "angle" degrés (canevas agrandi, cf. apercu())
        rot = im.rotate(a, expand=True, resample=Image.BICUBIC)
        new, _ = un_texte(rot, sp)
        x0, y0, x1, y1 = sp["box"]
        mg = sp.get("marge", 8)  # place pour les accents au-dessus des capitales
        zone = Image.new("L", rot.size, 0); ImageDraw.Draw(zone).rectangle([x0 - mg, y0 - mg, x1 + mg, y1 + mg], fill=255)
        back, zone = (recadre(t.rotate(-a, expand=True, resample=r), im.size) for t, r in ((new, Image.BICUBIC), (zone, Image.BILINEAR)))
        im = Image.composite(back, im, zone)
        sp["angle_utilise"] = float(a)
    im.save(dst)
    return specs

if __name__ == "__main__":
    print(json.dumps([s.get("angle_utilise") for s in traite(sys.argv[1], sys.argv[2], json.load(open(sys.argv[3], encoding="utf-8")))]))
