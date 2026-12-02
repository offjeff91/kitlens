require "test_helper"

# Cache das fichas por semelhança de imagem (vetor do CLIP ajustado), no Postgres com pgvector.
# Casos que já deram problema de verdade: chaves símbolo x string, retreino invalidando tudo, correção sobrescrita.
class CacheSemanticoTest < ActiveSupport::TestCase
  def guardar(cor:, direcao:, versao: 1, time: "botafogo", epoca: "2023", ficha: Sandbox.ficha_vlm)
    caminho = Uploads::DIR.join(Sandbox.upload(Sandbox.jpeg(*cor)))
    [CacheSemantico.guardar(caminho, Sandbox.vetor(direcao), versao, time: time, epoca: epoca, ficha: ficha), caminho]
  end

  test "guardar cria a entrada, a miniatura e grava no Postgres com chaves em string" do
    e, _ = guardar(cor: [200, 0, 0], direcao: 0)
    assert_equal 1, CacheSemantico.total
    assert CacheSemantico.miniatura(e["id"]).b.start_with?("\xFF\xD8".b), "miniatura é um JPEG guardado no banco"
    # A ficha chega do controller com símbolos; no índice tudo vira string (era o que duplicava "segundos"/"dados")
    assert e["ficha"].key?("dados")
    refute e["ficha"].key?(:dados)
    assert_nothing_raised { JSON.generate(e["ficha"].merge({ segundos: 1 }.deep_stringify_keys)) }
  end

  test "mais_proxima devolve a entrada de maior cosseno e reaproveitavel? respeita limiar e time" do
    guardar(cor: [200, 0, 0], direcao: 0)                     # 100% parecida com vetor(0)
    guardar(cor: [0, 200, 0], direcao: 7, time: "flamengo")   # ortogonal

    prox = CacheSemantico.mais_proxima(Sandbox.vetor(0), 1)
    assert_equal 1.0, prox[:similaridade]
    assert CacheSemantico.reaproveitavel?(prox, "botafogo", nil), "mesmo time, acima do limiar"
    refute CacheSemantico.reaproveitavel?(prox, "flamengo", nil), "parecida, mas o CLIP apontou outro time"

    # Parecida mas abaixo do limiar (0.92): não reaproveita
    quase = CacheSemantico.mais_proxima(Sandbox.vetor(0, 0.6), 1)
    assert_operator quase[:similaridade], :<, CacheSemantico::LIMIAR
    refute CacheSemantico.reaproveitavel?(quase, "botafogo", nil)
  end

  test "retreino muda a versão: entradas antigas são re-embutidas pelas miniaturas, não descartadas" do
    e, _ = guardar(cor: [200, 0, 0], direcao: 0, versao: 1)
    # Modelo novo (versão 2) "vê" a miniatura como vetor(3)
    Classificador.stub(:vetor_imagem, ->(_mini) { [Sandbox.vetor(3), "CLIP teste", 2] }) do
      prox = CacheSemantico.mais_proxima(Sandbox.vetor(3), 2)
      assert_equal e["id"], prox[:entrada]["id"]
      assert_equal 1.0, prox[:similaridade]
    end
    assert_equal [2], CacheSemantico.entradas.map { _1["versao"] }.uniq, "versão atualizada no banco"
  end

  test "corrigir guarda a correção do usuário" do
    e, _ = guardar(cor: [200, 0, 0], direcao: 0)
    CacheSemantico.corrigir(e["id"], time: "botafogo", epoca: "2024", dados: { "ano" => "2024", "patrocinador" => "Parimatch" })
    e = CacheSemantico.por_id(e["id"])
    assert_equal "2024", e["epoca"]
    assert_equal "2024", e["ficha"]["dados"]["ano"]
    assert_equal "Reebok", e["ficha"]["dados"]["fabricante"], "campos não corrigidos ficam"
    assert e["ficha"]["corrigida"]
  end

  test "gerar de novo para a mesma foto (mesmo hash) não apaga a correção" do
    e, caminho = guardar(cor: [200, 0, 0], direcao: 0)
    CacheSemantico.corrigir(e["id"], time: "botafogo", epoca: "2024", dados: { "ano" => "2024" })
    # A VLM leu de novo e disse 2023; a correção (2024) tem que vencer
    nova = CacheSemantico.guardar(caminho, Sandbox.vetor(0), 2, time: "botafogo", epoca: "2023", ficha: Sandbox.ficha_vlm(ano: "2023"))
    assert_equal e["id"], nova["id"], "mesma foto = mesmo id"
    assert_equal "2024", nova["epoca"]
    assert_equal "2024", nova["ficha"]["dados"]["ano"]
    assert nova["ficha"]["corrigida"]
    assert_equal 1, CacheSemantico.entradas.size
  end

  test "corrigir um id inexistente não quebra nem grava" do
    assert_nil CacheSemantico.corrigir("naoexiste", time: "botafogo", epoca: nil, dados: {})
    assert_equal 0, CacheSemantico.total
  end

  test "miniatura só aceita ids de 16 hexas" do
    assert_nil CacheSemantico.miniatura("../../etc/passwd")
    assert_nil CacheSemantico.miniatura("abc")
  end
end
