require "json"
require "fileutils"
require "vips"
require "informers"

# Uso:
#   ruby camisa_zeroshot.rb foto.jpg             # classifica uma foto
#   ruby camisa_zeroshot.rb --avaliar [pasta]    # acurácia nas fotos de <pasta>/<time>/*.jpg (padrão: camisas/)
# Para adicionar um time, inclua uma linha em TIMES com a descrição das cores.

# Um time pode ter várias descrições (uma por camisa: titular, reserva, terceira)
TIMES = {
  "flamengo" => ["Flamengo red and black striped", "Flamengo white with red and black details"],
  "botafogo" => ["Botafogo black and white striped", "Botafogo all white with black crest and Mizuno logo"],
  "santos" => ["Santos plain white with black details and Santos FC crest",
               "Santos black and white striped Umbro with Santos FC crest"],
  "atleticomg" => ["Atlético Mineiro black and white vertical striped"]
}.freeze

classifier = Informers.pipeline("zero-shot-image-classification", "Xenova/clip-vit-base-patch32")
rotulos = TIMES.flat_map { |time, descs| descs.map { |d| ["a photo of a #{d} football shirt", time] } }.to_h

def classificar(classifier, rotulos, foto)
  classifier.(foto, rotulos.keys)
            .group_by { |r| rotulos[r[:label]] }
            .map { |time, rs| [time, rs.sum { |r| r[:score] }] }
            .sort_by { |_, s| -s }
end

if ARGV.first == "--avaliar"
  pasta = ARGV[1] || "camisas"
  certos = total = 0
  Dir["#{pasta}/*/*.{jpg,jpeg,png,webp}"].sort.each do |f|
    verdade = File.basename(File.dirname(f))
    next unless TIMES.key?(verdade)
    palpite, score = classificar(classifier, rotulos, f).first
    total += 1
    certos += 1 if palpite == verdade
    puts "#{palpite == verdade ? 'OK  ' : 'ERRO'} #{f} -> #{palpite} (#{(score * 100).round}%)"
  end
  abort "Nenhuma foto em #{pasta}/<time>/" if total.zero?
  puts "\nAcurácia: #{certos}/#{total} (#{(100.0 * certos / total).round(1)}%)"
else
  abort "Uso: ruby camisa_zeroshot.rb foto.jpg | --avaliar [pasta]" unless ARGV.first
  classificar(classifier, rotulos, ARGV.first).each { |time, s| puts "#{time}: #{(s * 100).round(1)}%" }
end
