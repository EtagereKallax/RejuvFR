# Compile src/fr/ (JSON anglais -> français) en patch/messages_fr.dat.
# Usage : ruby tools/build_messages.rb [sortie]   (défaut : build/patch/messages_fr.dat)
require "json"
require "fileutils"

# Même format binaire que PBIntl.rb du jeu (OrderedHash#_dump).
class OrderedHash < Hash
  def initialize; @keys = []; super; end
  def []=(k, v); @keys.push(k) unless has_key?(k); super; end
  def _dump(_depth = 100); Marshal.dump([@keys, @keys.map { |k| self[k] }]); end
  def self._load(s); r = new; k, v = Marshal.load(s); k.each_with_index { |kk, i| r[kk] = v[i] }; r; end
end

ROOT = File.expand_path("..", __dir__)
out = ARGV[0] || File.join(ROOT, "build/patch/messages_fr.dat")

def ohash(path)
  h = OrderedHash.new
  JSON.parse(File.read(path, encoding: "UTF-8")).each { |k, v| h[k] = v if v.is_a?(String) }
  h
end

msgs = {}
Dir[File.join(ROOT, "src/fr/sections/*.json")].sort.each do |f|
  name = File.basename(f, ".json")
  next unless name =~ /\A[A-Z][A-Za-z]+\z/ # ignore 01_Species.json (ancien format) et lieux_table.json
  msgs[name.to_sym] = ohash(f)
end
maps = []
Dir[File.join(ROOT, "src/fr/maps/Map*.json")].each do |f|
  maps[File.basename(f)[/\d+/].to_i] = ohash(f)
end
msgs[0] = maps

FileUtils.mkdir_p(File.dirname(out))
File.binwrite(out, Marshal.dump(msgs))
puts "#{out} : #{msgs.size - 1} sections, #{maps.compact.size} cartes, #{msgs.values.flatten.compact.sum(&:size)} lignes"
