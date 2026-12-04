"""Images qui ne contiennent qu'un texte sur fond transparent : on redessine le français
dans une police proche, à la taille qui donne au texte anglais la même largeur.
Usage : python3 transparents.py dossier_source dossier_sortie"""
import os, sys
import numpy as np
from PIL import Image, ImageDraw, ImageFont

CX = "/usr/share/fonts/truetype/crosextra/"
TABLE = {  # fichier: (anglais, français, police)
    "QuestComplete_2.png": ("Quest Complete!", "Quête accomplie !", CX + "Caladea-Regular.ttf"),
    "QuestBuildingBridges.png": ("I diagnose you with....", "Mon diagnostic....", "/usr/share/fonts/opentype/inter/Inter-Bold.otf"),
    "QuestBuildingBridges_1.png": ("Sadness", "Tristesse", CX + "Caladea-Italic.ttf"),
}

def refait(src, dst, en, fr, fonte):
    a = np.array(Image.open(src).convert("RGBA"))
    ys, xs = np.nonzero(a[..., 3] > 0)
    couleur = tuple(int(c) for c in np.median(a[a[..., 3] > 200][:, :3], axis=0))
    w, cx, cy = xs.max() - xs.min() + 1, (xs.min() + xs.max()) / 2, (ys.min() + ys.max()) / 2
    taille = 10
    while ImageFont.truetype(fonte, taille + 1).getlength(en) <= w: taille += 1
    f = ImageFont.truetype(fonte, taille)
    out = Image.new("RGBA", (a.shape[1], a.shape[0]), couleur + (0,))
    bb = f.getbbox(fr)
    ImageDraw.Draw(out).text((cx - (bb[0] + bb[2]) / 2, cy - (bb[1] + bb[3]) / 2), fr, font=f, fill=couleur + (255,))
    out.save(dst)

if __name__ == "__main__":
    for nom, (en, fr, fonte) in TABLE.items():
        refait(os.path.join(sys.argv[1], nom), os.path.join(sys.argv[2], nom), en, fr, fonte); print(nom)

def remplace(src, dst, box, fr, fonte, remplissage, contour, epaisseur=2):
    """Texte à liseré sur fond transparent : vide la boîte puis redessine, même hauteur, centré."""
    im = Image.open(src).convert("RGBA"); a = np.array(im)
    x0, y0, x1, y1 = box
    sub = a[y0:y1, x0:x1, 3] > 0; ys, xs = np.nonzero(sub)
    h = ys.max() - ys.min() + 1; cy = y0 + (ys.min() + ys.max()) / 2; cx = x0 + (xs.min() + xs.max()) / 2
    a[y0:y1, x0:x1, 3] = 0; im = Image.fromarray(a)
    taille = 10
    while (lambda b: b[3] - b[1])(ImageFont.truetype(fonte, taille + 1).getbbox("Ay")) <= h - 2 * epaisseur: taille += 1
    f = ImageFont.truetype(fonte, taille)
    while f.getlength(fr) + 2 * epaisseur > x1 - x0 and taille > 8: taille -= 1; f = ImageFont.truetype(fonte, taille)
    bb = f.getbbox(fr)
    ImageDraw.Draw(im).text((cx - (bb[0] + bb[2]) / 2, cy - (bb[1] + bb[3]) / 2), fr, font=f, fill=tuple(remplissage) + (255,),
                            stroke_width=epaisseur, stroke_fill=tuple(contour) + (255,))
    im.save(dst)

def barre_pokegear(src, dst):
    """Barre « OVERLAY (A) EXIT (X) » : les mots français sont plus longs, on décale l'icône A vers la gauche."""
    from retexte import traite
    im = Image.open(src).convert("RGBA")
    icone = im.crop((390, 0, 412, im.height))
    fond = im.crop((290, 0, 300, im.height)).resize((176, im.height))  # orange uni pris à gauche du texte
    im.paste(fond, (290, 0)); im.paste(icone, (350, 0))
    im.save(dst)
    texte = dict(seuil=-1, dilate=1, efface=False, y=6, cap=13, couleur=[245, 245, 245], font="Inter-SemiBold", squeeze=1.1)
    traite(dst, dst, [dict(texte, box=[260, 0, 346, 0], fr="CALQUE", align="right", maxw=86),
                      dict(texte, box=[378, 0, 464, 0], fr="SORTIR", align="right", maxw=86)])
