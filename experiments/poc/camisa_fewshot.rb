require "json"
require "fileutils"
require "vips"
require "informers"

# Uso:
#   ruby camisa_fewshot.rb foto.jpg [pasta_exemplos]   # classifica uma foto
#   ruby camisa_fewshot.rb --avaliar [pasta_exemplos]  # leave-one-out nos exemplos
# Exemplos: <pasta>/<time>/*.jpg (padrão: camisas/)

MODELO = "Xenova/dino-vitb16"
embedder = Informers.pipeline("image-feature-extraction", MODELO)

def normalizar(v)
  n = Math.sqrt(v.sum { |x| x * x })
  v.map { |x| x / n }
end

def cos(a, b) = a.zip(b).sum { |x, y| x * y }

args = ARGV.dup
avaliar = args.delete("--avaliar")
alvo = avaliar ? nil : args.shift
pasta = args.shift || "camisas"

# Embeddings de todos os exemplos, guardados em cache para não recalcular
cache = "#{pasta}/.embeddings.json"
cache_data = File.exist?(cache) ? JSON.parse(File.read(cache)) : {}
exemplos = Dir["#{pasta}/*/*.{jpg,jpeg,png,webp}"].sort.map do |f|
  mtime = File.mtime(f).to_i
  hit = cache_data[f]
  emb = hit && hit["mtime"] == mtime ? hit["emb"] : normalizar(embedder.(f).flatten)
  cache_data[f] = { "mtime" => mtime, "emb" => emb }
  [File.basename(File.dirname(f)), f, emb]
end
File.write(cache, JSON.generate(cache_data))
abort "Nenhum exemplo em #{pasta}/<time>/*.jpg" if exemplos.empty?

def prever(exemplos, emb, k: 3, ignorar: nil)
  vizinhos = exemplos.reject { |_, f, _| f == ignorar }
                     .map { |time, _, e| [time, cos(emb, e)] }
                     .max_by(k) { |_, s| s }
  votos = Hash.new(0.0)
  vizinhos.each { |time, s| votos[time] += s }
  votos.sort_by { |_, v| -v }.map { |time, v| [time, v / vizinhos.sum { |_, s| s }] }
end

if avaliar
  certos = 0
  exemplos.each do |time, f, emb|
    palpite, = prever(exemplos, emb, ignorar: f).first
    certos += 1 if palpite == time
    puts "#{palpite == time ? 'OK  ' : 'ERRO'} #{f} -> #{palpite}"
  end
  puts "\nAcurácia leave-one-out: #{certos}/#{exemplos.size} (#{(100.0 * certos / exemplos.size).round(1)}%)"
else
  emb = normalizar(embedder.(alvo).flatten)
  prever(exemplos, emb).each { |time, s| puts "#{time}: #{(s * 100).round(1)}%" }
end
