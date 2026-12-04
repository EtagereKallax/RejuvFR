"""Regénère toutes les images traduites.
Usage : python3 generer.py <dossier Graphics/Pictures du jeu> <dossier de sortie>"""
import json, os, sys
from PIL import Image
from retexte import traite
import lore, quetes, transparents

ICI = os.path.dirname(os.path.abspath(__file__))
SPECS = os.path.join(ICI, "..", "..", "src", "images")
charge = lambda n: json.load(open(os.path.join(SPECS, n), encoding="utf-8"))
copie = lambda v: json.loads(json.dumps(v))  # traite() annote les specs

def main(src, dst):
    os.makedirs(dst, exist_ok=True)
    S, D = (lambda n: os.path.join(src, n)), (lambda n: os.path.join(dst, n))
    for ch, specs in charge("chapitres.json").items():  # les cartes _2 et _3 portent le texte
        for suf in ("_2", "_3"):
            traite(S(f"{ch}{suf}.png"), D(f"{ch}{suf}.png"), [s for s in copie(specs) if suf in s.get("fichiers", [suf])])
    c16 = charge("chapitre16.json")  # planche de tuiles
    tw, th, ncol = c16["_tuile"]; feuille = Image.open(S(c16["_feuille"] + ".png")).convert("RGBA")
    tmp = D("_tuile.png")
    for n, specs in c16["tuiles"].items():
        x, y = int(n) % ncol * tw, int(n) // ncol * th
        feuille.crop((x, y, x + tw, y + th)).save(tmp); traite(tmp, tmp, copie(specs))
        feuille.paste(Image.open(tmp), (x, y))
    os.remove(tmp); feuille.save(D(c16["_feuille"] + ".png"))
    for nom, q in charge("quetes.json").items(): traite(S(nom), D(nom), quetes.specs(q, nom))
    for f in ("quetes_pixel.json", "divers.json"):
        for nom, specs in charge(f).items(): traite(S(nom), D(nom), copie(specs))
    for nom, (en, fr, fonte) in transparents.TABLE.items(): transparents.refait(S(nom), D(nom), en, fr, fonte)
    lo = charge("lore.json")  # documents, tutoriels, affiches
    for nom, args in lo.pop("_remplace").items(): transparents.remplace(S(nom), D(nom), *args)
    for nom, e in lo.items(): lore.applique(S(nom), D(nom), e)
    os.makedirs(D("Pokegear"), exist_ok=True); transparents.barre_pokegear(S("Pokegear/barField.png"), D("Pokegear/barField.png"))

if __name__ == "__main__":
    main(*sys.argv[1:3])
