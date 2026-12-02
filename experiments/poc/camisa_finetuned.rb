require "json"
require "fileutils"
require "vips"
require "informers"

# Usa o CLIP fine-tuned (python finetune_clip.py --all) exportado em clip-camisas/.
# Uso:
#   ruby camisa_finetuned.rb foto.jpg
#   ruby camisa_finetuned.rb --avaliar [pasta]   # atenção: as fotos de camisas/ foram usadas no treino

Informers.cache_dir = File.expand_path(__dir__)
Informers.allow_remote_models = false

TIMES = { "botafogo" => "Botafogo", "flamengo" => "Flamengo", "santos" => "Santos", "atleticomg" => "Atlético Mineiro" }.freeze

classifier = Informers.pipeline("zero-shot-image-classification", "clip-camisas", quantized: false)
rotulos = TIMES.to_h { |pasta, nome| ["a photo of a #{nome} football shirt", pasta] }

def classificar(classifier, rotulos, foto)
  classifier.(foto, rotulos.keys).map { |r| [rotulos[r[:label]], r[:score]] }.sort_by { |_, s| -s }
end

if ARGV.first == "--avaliar"
  pasta = ARGV[1] || "camisas"
  certos = total = 0
  Dir["#{pasta}/*/*.{jpg,jpeg,png,webp}"].sort.each do |f|
    verdade = File.basename(File.dirname(f))
    palpite, score = classificar(classifier, rotulos, f).first
    total += 1
    certos += 1 if palpite == verdade
    puts "#{palpite == verdade ? 'OK  ' : 'ERRO'} #{f} -> #{palpite} (#{(score * 100).round}%)"
  end
  puts "\nAcurácia: #{certos}/#{total} (#{(100.0 * certos / total).round(1)}%)"
else
  abort "Uso: ruby camisa_finetuned.rb foto.jpg | --avaliar [pasta]" unless ARGV.first
  classificar(classifier, rotulos, ARGV.first).each { |time, s| puts "#{time}: #{(s * 100).round(1)}%" }
end
