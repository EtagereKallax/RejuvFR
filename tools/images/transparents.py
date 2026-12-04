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
