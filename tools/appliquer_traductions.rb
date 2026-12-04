# Écrit des traductions dans src/fr/ après vérification des codes moteur.
# Entrée : JSON [[categorie, carte, anglais, français], ...]
#   categorie = "Dialogues" (carte = "MapNNN") ou nom de section (ex. "ItemDescriptions").
# Usage : ruby tools/appliquer_traductions.rb lot.json
require "json"

ROOT = File.expand_path("..", __dir__)
INTERDITS = /[œŒ…’‘–—«» ]/
# Codes à retrouver à l'identique. Pour \st[...] ou \ch[...], seul le nom du code compte (le texte dedans se traduit).
CODES = Regexp.union(
  /\\[A-Za-z]+\[[0-9,\s]*\]/,          # \c[2], \ts[1], \wt[5]
  /\\[A-Za-z]+\[/,                      # \st[, \ch[, \f[
  /\\(?:PN|PV|sh|[nGrlbmw]|[|.!^#])/,    # \PN, \n, \| ...
  /\{(?!M:)[^}]*\}/,                      # {1}, {moves} ; {M:le|F:la} = accord de genre, libre
  /<[^>]*>/,
  /\u0001/
)

def codes(s) = s.scan(CODES).sort

erreurs = []
cache = {}
par_fichier = Hash.new { |h, k| h[k] = {} }
JSON.parse(File.read(ARGV.fetch(0), encoding: "UTF-8")).each do |cat, carte, en, fr|
  next if fr.nil? || fr.empty?
  erreurs << "caractère interdit : #{fr}" if fr =~ INTERDITS
  chemin = cat == "Dialogues" ? "src/fr/maps/#{carte}.json" : "src/fr/sections/#{cat}.json"
  # Tolère un écart déjà présent dans la traduction actuelle (correction d'orthographe sur une ligne existante).
  actuelle = (cache[chemin] ||= File.exist?(File.join(ROOT, chemin)) ? JSON.parse(File.read(File.join(ROOT, chemin), encoding: "UTF-8")) : {})[en]
  erreurs << "codes différents :\n  EN #{en}\n  FR #{fr}" if codes(en) != codes(fr) && (actuelle.nil? || codes(actuelle) != codes(fr))
  par_fichier[chemin][en] = fr
end
abort(erreurs.join("\n")) unless erreurs.empty?

n = 0
par_fichier.each do |chemin, lignes|
  path = File.join(ROOT, chemin)
  src = File.exist?(path) ? File.read(path, encoding: "UTF-8") : "{}\n"
  cur = JSON.parse(src)
  indent = src[/\A\{\n( +)"/, 1] || "  "
  lignes.each { |en, fr| n += 1 if cur[en] != fr; cur[en] = fr }
  File.write(path, JSON.pretty_generate(cur, indent: indent) + (src.end_with?("\n") ? "\n" : ""))
end
puts "#{n} lignes écrites dans #{par_fichier.size} fichiers"
