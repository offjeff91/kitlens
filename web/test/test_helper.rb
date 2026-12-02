ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require "minitest/mock"
require "tmpdir"

# Os testes NUNCA tocam a coleção, o cache nem os modelos de verdade: tudo que o app lê/escreve em disco é
# redirecionado para uma pasta temporária, e os modelos pesados (CLIP, VLM, rembg, treino em Python) são
# substituídos por dublês em cada teste. Assim a suíte roda em segundos, sem Ollama nem GPU.
SANDBOX = Pathname(Dir.mktmpdir("kitlens-teste"))
at_exit { FileUtils.rm_rf(SANDBOX) }

def redefinir(mod, nome, valor)
  mod.send(:remove_const, nome)
  mod.const_set(nome, valor)
end

redefinir(Classificador, :RAIZ, SANDBOX)
redefinir(Classificador, :CAMISAS, SANDBOX.join("camisas"))
redefinir(Classificador, :RECORTADAS, SANDBOX.join("camisas_recortadas"))
redefinir(Conhecimento, :RAIZ, SANDBOX.join("conhecimento"))
redefinir(Uploads, :DIR, SANDBOX.join("uploads"))

# The trained projection weights are not distributed. The suite uses a synthetic 512x512 matrix, written once to a
# temporary file with the same formula that generated test/fixtures/files/projecao_amostra.json in numpy:
#   W[i][j] = float32(0.02 * sin(0.37 i + 0.11 j + 0.5)),  z = normalize(x + x @ W)
PESOS_TESTE = Pathname(Dir.mktmpdir("kitlens-pesos")).join("projecao_teste.f32")
Minitest.after_run { FileUtils.rm_rf(PESOS_TESTE.dirname) }
PESOS_TESTE.binwrite(Array.new(512 * 512) { |n| 0.02 * Math.sin(0.37 * (n / 512) + 0.11 * (n % 512) + 0.5) }.pack("e*"))
redefinir(Projecao, :ARQUIVO, PESOS_TESTE)

module Sandbox
  CLUBES = { "botafogo" => "Botafogo", "flamengo" => "Flamengo" }.freeze
  PATROCINIOS_BOTAFOGO = <<~MD
    | Ano | Patrocinador na camisa | Fornecedor |
    |---|---|---|
    | 1992 | Coca-Cola | Umbro |
    | 1993 | Coca-Cola | ProOnze |
    | 2023 | Parimatch | Reebok |
    | 2024 | Parimatch | Reebok |
  MD

  module_function

  # Estado inicial limpo antes de cada teste
  def limpar
    FileUtils.rm_rf(SANDBOX)
    FileUtils.mkdir_p([SANDBOX.join("camisas"), SANDBOX.join("uploads"), SANDBOX.join("tmp"), SANDBOX.join("conhecimento/botafogo")])
    File.write(SANDBOX.join("clubes.json"), JSON.generate(CLUBES))
    File.write(SANDBOX.join("conhecimento/botafogo/patrocinios.md"), PATROCINIOS_BOTAFOGO)
    Banco.exec("TRUNCATE cache_fotos, referencias, catalogo_clubes")
    Conhecimento.instance_variable_set(:@cache, nil)
  end

  # Uma foto JPEG sólida de uma cor (bytes). Cores diferentes = fotos diferentes (hash diferente).
  def jpeg(r = 200, g = 30, b = 30, lado: 48)
    (Vips::Image.black(lado, lado, bands: 3) + [r, g, b]).cast(:uchar).jpegsave_buffer
  end

  # PNG com canal alpha (o informers não aceita; o upload precisa achatar para RGB)
  def png_rgba(lado: 32)
    (Vips::Image.black(lado, lado, bands: 4) + [30, 30, 200, 255]).cast(:uchar).pngsave_buffer
  end

  # Grava um upload direto na pasta (sem passar pelo recorte) e devolve o id
  def upload(bytes = jpeg)
    id = "#{SecureRandom.hex(8)}.jpg"
    File.binwrite(Uploads::DIR.join(id), bytes)
    id
  end

  # Vetor unitário de 512 posições "apontando" numa direção; vetores com a mesma direção têm cosseno 1
  def vetor(direcao, ruido = 0.0)
    v = Array.new(512, 0.0)
    direcao %= 512
    v[direcao] = 1.0
    v[(direcao + 1) % 512] = ruido
    n = Math.sqrt(v.sum { _1 * _1 })
    v.map { _1 / n }
  end

  def ficha_vlm(ano: "2023", patrocinador: "Pari Match", fabricante: "Reebok")
    { dados: { "time" => "Botafogo", "ano" => ano, "patrocinador" => patrocinador, "fabricante" => fabricante,
               "cor_principal" => "branco", "cores" => ["branco", "preto"], "tipo" => "home", "confianca" => "high", "observacao" => nil },
      bruto: "{}", com_tabela: true, segundos: 1.0, validacao: nil }
  end
end

# O cache semântico vive no Postgres: a suíte usa o banco kitlens_teste (PG_URL_TESTE), criado se não existir e
# esvaziado antes de cada teste. Nunca pode cair no banco de verdade: o nome tem que terminar em _teste.
abort "test_helper: o banco de testes é #{Banco.nome_banco}, esperava um nome terminado em _teste" unless Banco.nome_banco.end_with?("_teste")
Banco.criar_banco!
Banco.preparar!

class ActiveSupport::TestCase
  setup { Sandbox.limpar }
end
