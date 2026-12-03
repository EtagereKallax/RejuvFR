# Liste les textes anglais d'une version du jeu qui n'ont aucune traduction,
# en tenant compte du repli du mod (même texte à espaces près, n'importe où).
# Usage : ruby tools/lignes_manquantes.rb <jeu>/Data/messages.dat build/patch/messages_fr.dat sortie.csv
require "csv"

class OrderedHash < Hash
  def initialize; @keys = []; super; end
  def self._load(s); r = new; k, v = Marshal.load(s); k.each_with_index { |kk, i| r[kk] = v[i] }; r; end
end

load_dat = ->(p) { File.open(p, "rb") { |f| Marshal.load(f) } }
canon = ->(s) { s.gsub(/\s+/, " ").strip }
each_line = lambda do |d, &b|
  d.is_a?(Array) ? d.each_with_index { |h, i| h&.each { |k, v| b.(i, k, v) } } : d.each { |k, v| b.(nil, k, v) }
end

en = load_dat.(ARGV.fetch(0))
fr = load_dat.(ARGV.fetch(1))
known = {}
fr.each_value { |d| each_line.(d) { |_, k, v| known[canon.(k)] = true if k.is_a?(String) && v.is_a?(String) && !v.empty? && v != k } }

rows = []
seen = {}
en.each do |type, d|
  each_line.(d) do |i, k, _|
    next unless k.is_a?(String)
    c = canon.(k)
    next if c.empty? || known[c] || c !~ /[a-z]{2}/
    own = type == 0 ? fr[0][i] : fr[type]
    next if own&.key?(k) # gardé en anglais volontairement (noms propres, etc.)
    next if seen[[type, c]]
    seen[[type, c]] = true
    rows << [type == 0 ? "Dialogues" : type.to_s, i ? format("Map%03d", i) : "", k]
  end
end
CSV.open(ARGV.fetch(2), "w") { |csv| csv << %w[categorie carte texte_anglais]; rows.each { |r| csv << r } }
puts "#{rows.size} lignes sans traduction -> #{ARGV[2]}"
