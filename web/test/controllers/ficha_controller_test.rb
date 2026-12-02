require "test_helper"

# /ficha/:id (ficha rápida e ficha da VLM com cache semântico), com CLIP, OCR e VLM substituídos.
class FichaControllerTest < ActionDispatch::IntegrationTest
  setup do
    @chamadas_vlm = 0
    @ficha = Sandbox.ficha_vlm
  end

  # vetor: o que o "CLIP" devolve para qualquer foto nesta chamada; ocr: textos que o "OCR" lê (nil = OCR fora do ar)
  def com_modelos(direcao: 0, versao: 1, ruido: 0.0, ocr: nil)
    vlm = ->(_caminho, pasta_time: nil, ocr: nil) { @chamadas_vlm += 1; @pista_ocr = ocr; @ficha }
    clip_livre = ->(_c, _f) { { base: [{ frase: "a mostly white football shirt", score: 0.6 }, { frase: "a football home kit", score: 0.5 }] } }
    CacheSemantico.stub(:vetor, [Sandbox.vetor(direcao, ruido), 0.01, "CLIP teste", versao]) do
      Classificador.stub(:vetor_imagem, [Sandbox.vetor(direcao, ruido), "CLIP teste", versao]) do
        Classificador.stub(:prever_livre, clip_livre) do
          Ocr.stub(:ler, ocr && { textos: ocr, detalhes: [], segundos: 0.1 }) do
            FichaVlm.stub(:gerar, vlm) { yield }
          end
        end
      end
    end
  end

  def ficha(id, **q)
    get ficha_path(id, time: "botafogo", **q)
    assert_response :success
    JSON.parse(response.body)
  end

  test "primeira foto: gera com a VLM, devolve a época normalizada do ano e guarda no cache" do
    id = Sandbox.upload
    d = com_modelos { ficha(id) }
    assert_equal "gerada", d["origem"]
    assert_equal "2023", d["epoca"]
    assert_equal "Pari Match", d["dados"]["patrocinador"]
    assert_equal 1, @chamadas_vlm
    assert_nil d["procedencia"]["mais_proxima"], "nada analisado antes"
    assert_equal "botafogo", CacheSemantico.por_id(d["cache_id"])["time"]
  end

  test "mesma foto de novo: reaproveita pelo hash, sem chamar a VLM" do
    bytes = Sandbox.jpeg(1, 2, 3)
    com_modelos { ficha(Sandbox.upload(bytes)) }
    d = com_modelos(direcao: 9) { ficha(Sandbox.upload(bytes)) } # mesmo arquivo, mesmo que o vetor fosse outro
    assert_equal "reaproveitada", d["origem"]
    assert d["procedencia"]["mesma_foto"]
    assert_equal 1, @chamadas_vlm
    assert d.key?("segundos"), "a resposta reaproveitada junta chaves string sem duplicar"
  end

  test "foto quase igual do mesmo time: reaproveita; de outro time: gera de novo" do
    com_modelos { ficha(Sandbox.upload(Sandbox.jpeg(1, 2, 3))) }

    d = com_modelos(ruido: 0.1) { ficha(Sandbox.upload(Sandbox.jpeg(4, 5, 6))) }
    assert_equal "reaproveitada", d["origem"]
    assert_operator d["procedencia"]["mais_proxima"]["similaridade"], :>=, CacheSemantico::LIMIAR
    assert_equal 1, @chamadas_vlm

    com_modelos(ruido: 0.1) { get ficha_path(Sandbox.upload(Sandbox.jpeg(7, 8, 9)), time: "flamengo") }
    assert_equal "gerada", JSON.parse(response.body)["origem"], "parecida, mas o CLIP apontou outro time"
  end

  test "foto parecida abaixo do limiar: gera e mostra a mais parecida na procedência" do
    com_modelos { ficha(Sandbox.upload(Sandbox.jpeg(1, 2, 3))) }
    d = com_modelos(ruido: 0.6) { ficha(Sandbox.upload(Sandbox.jpeg(4, 5, 6))) }
    assert_equal "gerada", d["origem"]
    assert d["procedencia"]["mais_proxima"]["id"]
    assert_operator d["procedencia"]["mais_proxima"]["similaridade"], :<, CacheSemantico::LIMIAR
  end

  test "sem time escolhido, o clube que a VLM leu não vira o time da ficha: vai à parte como pista" do
    id = Sandbox.upload
    @ficha = @ficha.merge(dados: @ficha[:dados].merge("time" => "Atlético Mineiro"))
    com_modelos { get ficha_path(id) }
    assert_response :success
    d = JSON.parse(response.body)["dados"]
    assert_nil d["time"]
    assert_equal "Atlético Mineiro", d["time_lido_pela_vlm"]
  end

  test "forcar=1 gera de novo mesmo com a mesma foto no cache" do
    bytes = Sandbox.jpeg(1, 2, 3)
    com_modelos { ficha(Sandbox.upload(bytes)) }
    d = com_modelos { ficha(Sandbox.upload(bytes), forcar: 1) }
    assert_equal "gerada", d["origem"]
    assert_equal 2, @chamadas_vlm
  end

  test "retreino (versão nova do modelo) não apaga o cache: a entrada antiga é re-embutida e reaproveitada" do
    com_modelos(versao: 1) { ficha(Sandbox.upload(Sandbox.jpeg(1, 2, 3))) }
    d = com_modelos(versao: 2) { ficha(Sandbox.upload(Sandbox.jpeg(4, 5, 6))) }
    assert_equal "reaproveitada", d["origem"]
    assert_equal 1, @chamadas_vlm
  end

  # --- Ficha rápida (OCR + tabela do sandbox: 1992 Coca-Cola/Umbro · 1993 Coca-Cola/ProOnze · 2023-2024 Parimatch/Reebok)

  test "OCR fecha patrocinador, fabricante e ano: ficha rápida, sem chamar a VLM, guardada no cache" do
    d = com_modelos(ocr: ["Coca-Cola", "proonze", "MARCA REG."]) { ficha(Sandbox.upload) }
    assert_equal "rapida", d["origem"]
    assert_equal 0, @chamadas_vlm
    assert_equal "1993", d["epoca"]
    assert_equal({ "patrocinador" => "Coca-Cola", "fabricante" => "ProOnze", "ano" => "1993", "cor_principal" => "branco", "tipo" => "home" },
                 d["dados"].slice("patrocinador", "fabricante", "ano", "cor_principal", "tipo"))
    assert_equal "ocr", d["fontes"]["patrocinador"]
    assert_equal ["Coca-Cola", "proonze", "MARCA REG."], d["ocr"]["textos"]
    assert_equal "1993", CacheSemantico.por_id(d["cache_id"])["epoca"]

    # a mesma foto de novo vem do cache, com as fontes guardadas
    d2 = com_modelos(ocr: nil) { ficha(Sandbox.upload(Sandbox.jpeg)) }
    assert_equal "reaproveitada", d2["origem"]
    assert_equal "ocr", d2["fontes"]["patrocinador"]
    assert_equal 0, @chamadas_vlm
  end

  test "OCR lê só o patrocinador: so_rapida devolve a parcial; a completa chama a VLM com a pista e o OCR prevalece" do
    id = Sandbox.upload
    @ficha = Sandbox.ficha_vlm(ano: "1992", patrocinador: "Pepsi", fabricante: "Umbro")
    parcial = com_modelos(ocr: ["Coca-Cola"]) { ficha(id, so_rapida: 1) }
    assert_equal "parcial", parcial["origem"]
    assert_equal "Coca-Cola", parcial["dados"]["patrocinador"]
    assert_equal %w[fabricante], parcial["lacunas"]
    assert_equal 0, @chamadas_vlm

    d = com_modelos(ocr: ["Coca-Cola"]) { ficha(id) }
    assert_equal "gerada", d["origem"]
    assert_equal 1, @chamadas_vlm
    assert_equal ["Coca-Cola"], @pista_ocr, "o que o OCR leu vai como pista no prompt da VLM"
    assert_equal "Coca-Cola", d["dados"]["patrocinador"], "o OCR casou: prevalece sobre o 'Pepsi' da VLM"
    assert_equal "Umbro", d["dados"]["fabricante"], "o OCR não leu: fica o da VLM"
    assert_equal({ "patrocinador" => "ocr", "fabricante" => "vlm" }, d["fontes"].slice("patrocinador", "fabricante"))
    assert_equal "1992", d["epoca"]
  end

  test "OCR fora do ar: tudo como antes (VLM), e so_rapida devolve uma parcial vazia" do
    id = Sandbox.upload
    p = com_modelos(ocr: nil) { ficha(id, so_rapida: 1) }
    assert_equal "parcial", p["origem"]
    assert_equal({}, p["dados"])
    d = com_modelos(ocr: nil) { ficha(id) }
    assert_equal "gerada", d["origem"]
    assert d["fontes"].values.all? { _1 == "vlm" }
    assert_nil @pista_ocr
  end

  test "modo sem VLM (sem_vlm=1): a rápida é a resposta final mesmo incompleta, sem VLM e sem ir ao cache" do
    id = Sandbox.upload
    d = com_modelos(ocr: ["Coca-Cola"]) { ficha(id, sem_vlm: 1) }
    assert_equal "rapida", d["origem"]
    assert_equal 0, @chamadas_vlm
    assert_equal "Coca-Cola", d["dados"]["patrocinador"]
    assert_nil d["dados"]["fabricante"]
    assert_equal %w[fabricante], d["lacunas"]
    assert_nil d["cache_id"], "ficha com buracos não vira referência"
    assert_equal "1992-1993", d["epoca"]

    d = com_modelos(ocr: nil) { ficha(id, sem_vlm: 1) }
    assert_equal "rapida", d["origem"]
    assert_equal({ "time" => "Botafogo" }, d["dados"], "OCR fora do ar: só o time, tudo o mais em branco")
    assert_equal 0, @chamadas_vlm

    d = com_modelos(ocr: ["Coca-Cola", "proonze"]) { ficha(id, sem_vlm: 1) }
    assert d["cache_id"], "completa: vai para o cache como qualquer rápida"
    assert_equal 0, @chamadas_vlm

    com_modelos(ocr: ["Coca-Cola"]) { ficha(Sandbox.upload, sem_vlm: 1, forcar: 1) }
    assert_equal 1, @chamadas_vlm, "Ler com a VLM (forcar) funciona mesmo no modo sem VLM"
  end

  test "forcar=1 chama a VLM mesmo quando o OCR fecharia a ficha" do
    d = com_modelos(ocr: ["Coca-Cola", "proonze"]) { ficha(Sandbox.upload, forcar: 1) }
    assert_equal "gerada", d["origem"]
    assert_equal 1, @chamadas_vlm
    assert_equal "Coca-Cola", d["dados"]["patrocinador"]
  end

  test "VLM fora do ar devolve 503 com a mensagem" do
    FichaVlm.stub(:gerar, ->(*) { raise FichaVlm::Erro, "Ollama não está rodando" }) do
      CacheSemantico.stub(:vetor, [Sandbox.vetor(0), 0.01, "CLIP teste", 1]) { get ficha_path(Sandbox.upload, time: "botafogo") }
    end
    assert_response :service_unavailable
    assert_match(/Ollama/, JSON.parse(response.body)["erro"])
  end

  test "foto inexistente devolve 404" do
    get ficha_path("0123456789abcdef.jpg")
    assert_response :not_found
  end
end
