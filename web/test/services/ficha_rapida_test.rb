require "test_helper"

# Ficha rápida: OCR + tabela de patrocínios, com o OCR e o CLIP substituídos.
# Tabela do sandbox: 1992 Coca-Cola/Umbro · 1993 Coca-Cola/ProOnze · 2023 Parimatch/Reebok · 2024 Parimatch/Reebok
class FichaRapidaTest < ActiveSupport::TestCase
  def com_ocr(textos, cor: "a mostly white football shirt", tipo: "a football home kit")
    clip = ->(_caminho, _frases) { { base: [{ frase: cor, score: 0.6 }, { frase: tipo, score: 0.5 }, { frase: "a mostly black football shirt", score: 0.2 }] } }
    Ocr.stub(:ler, { textos: textos, detalhes: [], segundos: 0.15 }) do
      Classificador.stub(:prever_livre, clip) { yield }
    end
  end

  test "patrocinador + fabricante fecham um ano: ficha completa, com cor e tipo do CLIP, sem VLM" do
    r = com_ocr(["Coca-Cola", "proonze", "MARCA REG."]) { FichaRapida.gerar("foto.jpg", pasta_time: "botafogo") }
    assert r[:completa]
    assert_equal({ "time" => "Botafogo", "patrocinador" => "Coca-Cola", "fabricante" => "ProOnze", "ano" => "1993", "cor_principal" => "branco", "tipo" => "home" },
                 r[:dados].slice("time", "patrocinador", "fabricante", "ano", "cor_principal", "tipo"))
    assert_equal({ "patrocinador" => "ocr", "fabricante" => "ocr", "ano" => "tabela", "cor_principal" => "clip" }, r[:fontes].slice("patrocinador", "fabricante", "ano", "cor_principal"))
    assert_equal [1993], r[:anos_possiveis]
    assert_equal "high", r[:dados]["confianca"]
  end

  test "dois anos seguidos com o mesmo patrocinador e fabricante viram faixa" do
    r = com_ocr(["PARI", "MATCH", "Reebok"]) { FichaRapida.gerar("foto.jpg", pasta_time: "botafogo") }
    assert r[:completa]
    assert_equal "2023-2024", r[:dados]["ano"]
  end

  test "só o patrocinador: fabricante vira lacuna para a VLM; dois anos seguidos ainda dão a faixa" do
    r = com_ocr(["Coca-Cola"]) { FichaRapida.gerar("foto.jpg", pasta_time: "botafogo") }
    refute r[:completa]
    assert_equal "Coca-Cola", r[:dados]["patrocinador"]
    assert_nil r[:dados]["fabricante"]
    assert_equal %w[fabricante], r[:lacunas]
    assert_equal "1992-1993", r[:dados]["ano"]
    assert_equal [1992, 1993], r[:anos_possiveis]
    assert_equal "branco", r[:dados]["cor_principal"], "cor e tipo vêm do CLIP mesmo com lacuna (modo sem VLM mostra isso)"
  end

  test "patrocinador que a tabela tem em muitos anos: ano ambíguo fica como lacuna" do
    File.write(SANDBOX.join("conhecimento/botafogo/patrocinios.md"), Sandbox::PATROCINIOS_BOTAFOGO + "| 1994 | Coca-Cola | ProOnze |\n| 1995 | Coca-Cola | ProOnze |\n")
    Conhecimento.instance_variable_set(:@cache, nil)
    r = com_ocr(["Coca-Cola"]) { FichaRapida.gerar("foto.jpg", pasta_time: "botafogo") }
    assert_nil r[:dados]["ano"], "quatro anos seguidos é demais para uma faixa"
    assert_equal %w[fabricante ano], r[:lacunas]
    assert_equal [1992, 1993, 1994, 1995], r[:anos_possiveis]

    File.write(SANDBOX.join("conhecimento/botafogo/patrocinios.md"), Sandbox::PATROCINIOS_BOTAFOGO + "| 1994 | Coca-Cola | ProOnze |\n")
    Conhecimento.instance_variable_set(:@cache, nil)
    r = com_ocr(["Coca-Cola"]) { FichaRapida.gerar("foto.jpg", pasta_time: "botafogo") }
    assert_equal "1992-1994", r[:dados]["ano"], "três seguidos ainda viram faixa"
  end

  test "fabricante lido que não combina com o patrocinador em ano nenhum: conflito, fabricante fica para a VLM" do
    r = com_ocr(["Coca-Cola", "Reebok"]) { FichaRapida.gerar("foto.jpg", pasta_time: "botafogo") }
    assert r[:conflito]
    refute r[:completa]
    assert_nil r[:dados]["fabricante"]
    assert_nil r[:casamentos]["fabricante"]
    assert_equal [1992, 1993], r[:anos_possiveis]
  end

  test "sem OCR no ar, ou time sem tabela, não há ficha rápida" do
    Ocr.stub(:ler, nil) { assert_nil FichaRapida.gerar("foto.jpg", pasta_time: "botafogo") }
    com_ocr(["Coca-Cola"]) { assert_nil FichaRapida.gerar("foto.jpg", pasta_time: "flamengo") }
    com_ocr(["Coca-Cola"]) { assert_nil FichaRapida.gerar("foto.jpg", pasta_time: nil) }
  end

  test "mesclar: o que o OCR casou prevalece sobre a VLM; o resto fica da VLM" do
    rapida = com_ocr(["Coca-Cola"]) { FichaRapida.gerar("foto.jpg", pasta_time: "botafogo") }
    vlm = Sandbox.ficha_vlm(ano: "1992", patrocinador: "Pepsi", fabricante: "Umbro")
    m = FichaRapida.mesclar(vlm, rapida)
    assert_equal "Coca-Cola", m[:dados]["patrocinador"]
    assert_equal "Umbro", m[:dados]["fabricante"], "o OCR não leu o fabricante: fica o da VLM"
    assert_equal "1992", m[:dados]["ano"]
    assert_equal({ "patrocinador" => "ocr", "fabricante" => "vlm", "ano" => "vlm" }, m[:fontes].slice("patrocinador", "fabricante", "ano"))
    assert_equal ["Coca-Cola"], m[:ocr][:textos]
  end

  test "mesclar sem rápida marca tudo como VLM" do
    m = FichaRapida.mesclar(Sandbox.ficha_vlm, nil)
    assert m[:fontes].values.all? { _1 == "vlm" }
  end
end
