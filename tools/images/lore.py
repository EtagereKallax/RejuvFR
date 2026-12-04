"""Pages de texte (documents, rapports) : on donne une zone et les paragraphes français dans
l'ordre ; les paragraphes anglais sont repérés automatiquement (lignes de texte séparées par
un blanc plus grand que l'interligne), effacés, et le français est posé au même endroit,
avec la même taille, la même couleur et le même interligne.
bloc = {"zone":[x0,y0,x1,y1], "fr":[...], "seuil", "dark", "font", "align", "dilate", "fond", "ombre", "cap", "squeeze"}"""
import numpy as np
from PIL import Image
from retexte import masque_texte, police, coupe

PASSE = ("font", "align", "ombre", "squeeze", "contour")

def lignes_de(m):
    prof = m.sum(axis=1)
    rows = np.nonzero(prof > max(0, 0.03 * prof.max()))[0]  # lignes serrées : les rangées presque vides séparent
    out = []
    for y in rows:
        if out and y - out[-1][1] <= 1: out[-1][1] = y
        else: out.append([y, y])
    return [l for l in out if l[1] - l[0] >= 3]  # ignore poussières et soulignés

def paragraphes(m, seuil_blanc=None):
    ls = lignes_de(m)
    if not ls: return []
    h = np.median([b - a + 1 for a, b in ls])
    blancs = [a - p[1] for p, (a, _) in zip(ls, ls[1:])]
    seuil = seuil_blanc or max(0.75 * h, 1.6 * min(blancs, default=0))  # blanc entre paragraphes > interligne
    paras = [[ls[0]]]
    for a, b in ls[1:]:
        if a - paras[-1][-1][1] > seuil: paras.append([[a, b]])
        else: paras[-1].append([a, b])
    return paras

def specs(im, bloc):
    x0, y0, x1, y1 = bloc["zone"]
    a = np.array(im.convert("RGBA"))
    m = masque_texte(a[y0:y1, x0:x1], bloc)
    ps = paragraphes(m, bloc.get("blanc"))
    fr = bloc["fr"]
    assert len(ps) == len(fr), f"{len(ps)} paragraphes trouvés pour {len(fr)} traductions : {[(p[0][0]+y0, p[-1][1]+y0) for p in ps]}"
    out = [{"box": bloc["zone"], "fr": None, **{k: bloc[k] for k in ("seuil", "dark", "dilate", "fond") if k in bloc}}]
    def cap_ligne(a2, b):  # du haut de la ligne à la ligne de base (dernière rangée dense, hors jambages)
        prof = m[a2:b + 1].sum(axis=1); return int(np.nonzero(prof > 0.3 * prof.max())[0].max()) + 1
    cap_bloc = int(np.median([cap_ligne(*l) for p in ps for l in p])) + bloc.get("plus", 1)  # +1 : capitales d'Inter plus petites à œil égal
    suite = y0
    for p, t in zip(ps, fr):
        top, bas = p[0][0], p[-1][1]
        sub = m[top:bas + 1]; xs = np.nonzero(sub.any(axis=0))[0]
        h = max(b - a2 + 1 for a2, b in p)
        pitch = np.median(np.diff([l[0] for l in p])) if len(p) > 1 else round(h * 1.45)
        coul = bloc.get("couleur") or [int(c) for c in np.median(a[y0 + top:y0 + bas + 1, x0:x1][sub][:, :3], axis=0)]
        y = max(y0 + top, suite)
        cap = bloc.get("cap") or max(5, cap_bloc)
        sp = {"box": [x0 + xs.min() if bloc.get("align", "left") == "left" else x0, 0, x1, 0], "efface": False,
              "fr": t, "y": int(y), "cap": int(cap), "couleur": coul, "lignes": True, "interligne": int(bloc.get("interligne", pitch)),
              **{k: bloc[k] for k in PASSE if k in bloc}}
        if bloc.get("align") == "center": sp["box"][0] = x0
        out.append(sp)
        f = police(sp, 10); hc = f.getbbox("H")[3] - f.getbbox("H")[1]; f = police(sp, max(6, round(10 * cap / hc)))
        sq = sp.get("squeeze", 0.86); dispo = x1 - sp["box"][0]
        n = len(coupe(t, f, sq, dispo))
        if len(p) == 1 and "\n" not in t and f.getlength(t) * sq <= 1.2 * dispo:  # une ligne : on tasse plutôt que couper
            sp["lignes"] = False; sp["maxw"] = int(dispo); n = 1
        pitch = bloc.get("interligne", pitch); suite = y + (n - 1) * pitch + h + max(4, round(0.9 * h))  # le paragraphe suivant ne doit pas chevaucher
        sp["_lignes"] = n
    return out

def applique(src, dst, e):
    """Une entrée de lore.json : specs_avant + blocs + specs + blocs_apres ; "panneaux" = même chose par case d'une planche."""
    import json, os, tempfile
    from retexte import traite
    copie = lambda v: json.loads(json.dumps(v))  # traite() annote les specs
    if "panneaux" in e:
        feuille = Image.open(src).convert("RGBA"); tmp = tempfile.mktemp(suffix=".png")
        for p in e["panneaux"]:
            x, y, w, h = p["case"]
            feuille.crop((x, y, x + w, y + h)).save(tmp); applique(tmp, tmp, p); feuille.paste(Image.open(tmp), (x, y))
        os.remove(tmp); feuille.save(dst); return
    im = Image.open(src)
    sp = copie(e.get("specs_avant", [])) + [s for b in e.get("blocs", []) for s in specs(im, b)] + copie(e.get("specs", [])) \
        + [s for b in e.get("blocs_apres", []) for s in specs(im, b)]
    return traite(src, dst, sp)
