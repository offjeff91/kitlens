require "test_helper"

# Cruzamento do que o OCR lê com os candidatos da tabela (o OCR em si é um servidor Python, substituído aqui).
class OcrTest < ActiveSupport::TestCase
  CANDIDATOS = ["Coca-Cola", "Hyundai", "Pari Match", "Varig", "3B.RIO"].freeze # patrocinadores (os fabricantes são outra lista)

  test "leitura exata e com letras trocadas casam com o candidato certo" do
    assert_equal "Coca-Cola", Ocr.casar(["PENALTY", "Coca-Cola"], CANDIDATOS)[:candidato]
    assert_equal "Penalty", Ocr.casar(["PENALTY-", "Coca-Cola"], ["Adidas", "Penalty", "Umbro"])[:candidato]
    assert_equal "Coca-Cola", Ocr.casar(["CocarCola"], CANDIDATOS)[:candidato]
    assert_equal "Hyundai", Ocr.casar(["IYUNDAI"], CANDIDATOS)[:candidato]
    assert_equal "Hyundai", Ocr.casar(["HYUTAI"], CANDIDATOS)[:candidato]
  end

  test "marca de duas palavras lida em duas linhas vizinhas casa junta" do
    r = Ocr.casar(["Centrum", "PARI", "MATCH", "APOSTAS ESPORTIVAS"], CANDIDATOS)
    assert_equal "Pari Match", r[:candidato]
    assert_equal "PARI MATCH", r[:lido]
  end

  test "sem nada parecido devolve nil em vez de chutar (PARI sozinho não vira Varig; DA não vira Adidas)" do
    assert_nil Ocr.casar(["PARI"], ["Varig"])
    assert_nil Ocr.casar(["DA", "GREGORE"], ["Adidas"])
    assert_nil Ocr.casar([], CANDIDATOS)
    assert_nil Ocr.casar(["MARCA REG."], CANDIDATOS)
  end

  test "similaridade: igual = 1, contenção com 4+ letras = 0,95, acento e pontuação não contam" do
    assert_equal 1.0, Ocr.similaridade("coca cola", "Coca-Cola")
    assert_equal 0.95, Ocr.similaridade("proonze", "Pro Onze Esportes")
    assert_equal 0.0, Ocr.similaridade("", "Adidas")
    assert_in_delta 0.86, Ocr.similaridade("IYUNDAI", "Hyundai"), 0.01
  end

  test "servidor fora do ar: ler devolve nil e o app segue sem OCR" do
    Ocr.stub(:disponivel?, false) { assert_nil Ocr.ler(Uploads::DIR.join(Sandbox.upload)) }
  end
end
