"""Affiches de quêtes (512x384, même mise en page) : titre, texte, étiquette RÉCOMPENSE(S), client.
Usage : python3 quetes.py dossier_source dossier_sortie ../../src/images/quetes.json"""
import json, os, sys
from retexte import traite

OMBRE_DEF = [30, 35, 45]
# affiches avec une icône (réveil, embranchement) à droite du titre
ICONE = {f"Quest#{n:02d}.png" for n in (1, 2, 3, 4, 5, 6, 7, 8, 11, 14, 16, 17, 19)} | {"QuestWG3.png"}

def specs(q, nom=""):
    s = q.get("seuil", 205); OMBRE = q.get("ombre", OMBRE_DEF)
    out = [{"box": [30, 28, 436 if nom in ICONE else 486, 66], "fr": q["titre"], "cap": 20, "y": 39, "seuil": s, "ombre": OMBRE, "dilate": 11},
           {"box": [30, 92, 486, 240], "fr": q["corps"], "lignes": True, "cap": 15, "interligne": 27, "y": 100, "seuil": s, "ombre": OMBRE, "dilate": 15},
           {"box": [90, 252, 262, 282], "fr": "RÉCOMPENSE(S)", "align": "center", "cap": 17, "y": 258, "seuil": s, "ombre": OMBRE, "dilate": 7}]
    if "client" in q:
        l = q["client"].split("\n")
        # boîtes centrées sur x=400 ; seuil haut pour ignorer le halo derrière le nom
        pos = [([316, 300, 484, 330], 306)] if len(l) == 1 else [([316, 290, 484, 316], 296), ([316, 317, 484, 344], 323)]
        out += [{"box": b, "fr": t, "y": y, "align": "center", "cap": 15, "seuil": 235, "ombre": OMBRE, "dilate": 7, "maxw": 164, "cx": 400}
                for (b, y), t in zip(pos, l)]
    return out + q.get("autres", [])

if __name__ == "__main__":
    src, dst, table = sys.argv[1:4]
    os.makedirs(dst, exist_ok=True)
    for nom, q in json.load(open(table, encoding="utf-8")).items():
        traite(os.path.join(src, nom), os.path.join(dst, nom), specs(q, nom)); print(nom)
