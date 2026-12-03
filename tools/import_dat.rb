# Fusionne un messages_fr.dat (ex. celui d'une release) dans src/fr/.
# La valeur du .dat l'emporte ; les clés présentes seulement dans les JSON sont gardées.
# Usage : ruby tools/import_dat.rb chemin/messages_fr.dat
require "json"

class OrderedHash < Hash
  def initialize; @keys = []; super; end
  def self._load(s); r = new; k, v = Marshal.load(s); k.each_with_index { |kk, i| r[kk] = v[i] }; r; end
end

ROOT = File.expand_path("..", __dir__)
dat = File.open(ARGV.fetch(0), "rb") { |f| Marshal.load(f) }

def merge(path, incoming)
  return 0 if incoming.nil? || incoming.empty?
  src = File.exist?(path) ? File.read(path, encoding: "UTF-8") : "{}"
  cur = JSON.parse(src)
  indent = src[/\A\{\n( +)"/, 1] || "  " # garde l'indentation du fichier (1 ou 2 espaces)
  changed = incoming.count { |k, v| v.is_a?(String) && cur[k] != v }
  return 0 if changed.zero?
  incoming.each { |k, v| cur[k] = v if v.is_a?(String) }
  File.write(path, JSON.pretty_generate(cur, indent: indent) + (src.end_with?("\n") ? "\n" : ""))
  changed
end

n = 0
dat.each do |type, data|
  if type == 0
    data.each_with_index { |h, i| n += merge(File.join(ROOT, format("src/fr/maps/Map%03d.json", i)), h) }
  else
    n += merge(File.join(ROOT, "src/fr/sections/#{type}.json"), data)
  end
end
puts "#{n} lignes ajoutées ou modifiées dans src/fr/"
