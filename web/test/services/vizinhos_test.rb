require "test_helper"

# Identificação por vizinhança (tabela referencias, pgvector, CLIP original). Os vetores são dublês: uma "direção" por
# time, com ruído para formar o vizinho mais próximo; o CLIP de verdade nunca roda aqui.
class VizinhosTest < ActiveSupport::TestCase
  def gravar(nome, direcao, time:, epoca: nil, ruido: 0.0, versao: Vizinhos::VERSAO)
    Vizinhos.gravar(arquivo: nome, sha: nome.hash.abs.to_s(16)[0, 16], time: time, epoca: epoca, vetor: Sandbox.vetor(direcao, ruido), versao: versao)
  end

  def foto(rel, cor)
    caminho = Classificador::CAMISAS.join(rel)
    FileUtils.mkdir_p(caminho.dirname)
    File.binwrite(caminho, Sandbox.jpeg(*cor))
    caminho
  end

  def upload = Uploads::DIR.join(Sandbox.upload(Sandbox.jpeg(10, 10, 10)))

  # Dublê do CLIP: botafogo "aponta" para a direção 0, flamengo para 7; o vetor sai do caminho da foto
  def clip_de_teste = ->(caminho, **) { [Sandbox.vetor(caminho.to_s.include?("flamengo") ? 7 : 0, caminho.to_s.hash.abs % 10 / 100.0), "CLIP teste", 0] }

  test "classificar reconhece o time pelos vizinhos mais próximos e o score soma 1" do
    gravar("botafogo/a.jpg", 0, time: "botafogo")
    gravar("botafogo/b.jpg", 0, time: "botafogo", ruido: 0.1)
    gravar("flamengo/a.jpg", 7, time: "flamengo")
    Classificador.stub(:vetor_imagem, [Sandbox.vetor(0, 0.05), "CLIP teste", 0]) do
      r = Vizinhos.classificar(upload)
      assert r[:reconhecido]
      assert_equal "botafogo", r[:ranking].first[:pasta]
      assert_equal "Botafogo", r[:ranking].first[:nome]
      assert_in_delta 1.0, r[:ranking].sum { _1[:score] }, 1e-9
      assert_operator r[:melhor_similaridade], :>, Vizinhos::LIMIAR_CONHECIDO
    end
  end

  test "foto longe de todas as referências não é reconhecida: nenhum time, mas os candidatos do catálogo vêm junto" do
    gravar("botafogo/a.jpg", 0, time: "botafogo")
    Catalogo.importar!([{ qid: "Q1", nome: "Club Atlético Independiente", pais: "Argentina", aliases: [], relevancia: 60 }])
    Classificador.stub(:vetores_texto, ->(frases) { frases.map { Sandbox.vetor(300) } }) { Catalogo.vetorizar! }
    Classificador.stub(:vetor_imagem, [Sandbox.vetor(300, 0.1), "CLIP teste", 0]) do # ortogonal às referências
      r = Vizinhos.classificar(upload)
      refute r[:reconhecido]
      assert_operator r[:melhor_similaridade], :<, Vizinhos::LIMIAR_CONHECIDO
      assert_equal ["Club Atlético Independiente"], r[:candidatos].map { _1[:nome] }
    end
  end

  test "sem nenhuma referência (coleção vazia) também não reconhece e ainda sugere pelo catálogo" do
    Catalogo.importar!([{ qid: "Q1", nome: "Botafogo de Futebol e Regatas", pais: "Brasil", aliases: [], relevancia: 70 }])
    Classificador.stub(:vetores_texto, ->(frases) { frases.map { Sandbox.vetor(0) } }) { Catalogo.vetorizar! }
    Classificador.stub(:vetor_imagem, [Sandbox.vetor(0), "CLIP teste", 0]) do
      r = Vizinhos.classificar(upload)
      refute r[:reconhecido]
      assert_nil r[:melhor_similaridade]
      assert_empty r[:ranking]
      assert_equal 1, r[:candidatos].size
    end
  end

  test "época só olha as referências do time pedido e ignora fotos sem pasta de época" do
    gravar("botafogo/1992/a.jpg", 0, time: "botafogo", epoca: "1992")
    gravar("botafogo/1995/a.jpg", 0, time: "botafogo", epoca: "1995", ruido: 0.4)
    gravar("botafogo/solta.jpg", 0, time: "botafogo")               # sem época: não vota
    gravar("flamengo/1992/a.jpg", 0, time: "flamengo", epoca: "2001") # idêntica, mas é de outro time
    r = Vizinhos.epoca(Sandbox.vetor(0), Vizinhos::VERSAO, "botafogo")
    assert_equal %w[1992 1995], r.map { _1[:epoca] }
    assert_nil Vizinhos.epoca(Sandbox.vetor(0), Vizinhos::VERSAO, "santos"), "time sem referências"
  end

  test "buscar com filtro de time continua devolvendo k vizinhos mesmo com o time raro no meio de muitos" do
    # sem a varredura iterativa o HNSW acha 40 candidatos, filtra e entrega quase nada
    60.times { |i| gravar("flamengo/#{i}.jpg", 0, time: "flamengo", ruido: 0.001 * i) }
    5.times { |i| gravar("botafogo/#{i}.jpg", 1, time: "botafogo", ruido: 0.001 * i) }
    # numa tabela deste tamanho o planejador nem usaria o HNSW: força o índice, como acontece com milhares de linhas
    Banco.exec("SET enable_seqscan = off; SET enable_sort = off")
    begin
      r = Vizinhos.buscar(Sandbox.vetor(0), Vizinhos::VERSAO, k: 5, time: "botafogo")
      assert_equal 5, r.size
    ensure
      Banco.exec("RESET enable_seqscan; RESET enable_sort")
    end
  end

  test "buscar devolve os mesmos vizinhos de uma busca exata em Ruby" do
    rnd = Random.new(42)
    vetores = Array.new(40) { v = Array.new(512) { rnd.rand - 0.5 }; n = Math.sqrt(v.sum { _1 * _1 }); v.map { |x| x / n } }
    vetores.each_with_index { |v, i| Vizinhos.gravar(arquivo: "botafogo/#{i}.jpg", sha: "x#{i}", time: "botafogo", epoca: nil, vetor: v) }
    q = vetores[0].each_with_index.map { |x, i| x + 0.2 * vetores[1][i] }
    n = Math.sqrt(q.sum { _1 * _1 })
    q = q.map { _1 / n }
    esperado = vetores.each_with_index.map { |v, i| ["botafogo/#{i}.jpg", v.zip(q).sum { |a, b| a * b }] }.max_by(5) { _2 }.map(&:first)
    assert_equal esperado, Vizinhos.buscar(q, Vizinhos::VERSAO, k: 5).map { _1[:arquivo] }
  end

  test "sincronizar! indexa a coleção pelo caminho, não refaz o que já está e tira o que sumiu" do
    foto("botafogo/1992/a.jpg", [200, 0, 0])
    foto("botafogo/b.jpg", [0, 200, 0])
    foto("flamengo/1990-1991/c.jpg", [0, 0, 200])
    foto("desconhecido/d.jpg", [9, 9, 9]) # pasta que não está em clubes.json
    chamadas = 0
    dublê = clip_de_teste
    Classificador.stub(:vetor_imagem, ->(c, **o) { chamadas += 1; dublê.(c, **o) }) do
      r = Vizinhos.sincronizar!
      assert_equal 3, r[:novo]
      assert_equal 3, r[:total]
      linhas = Banco.exec("SELECT arquivo, time, epoca FROM referencias ORDER BY arquivo").map { [_1["arquivo"], _1["time"], _1["epoca"]] }
      assert_equal [["botafogo/1992/a.jpg", "botafogo", "1992"], ["botafogo/b.jpg", "botafogo", nil], ["flamengo/1990-1991/c.jpg", "flamengo", "1990-1991"]], linhas

      assert_equal 3, chamadas
      assert_equal 3, Vizinhos.sincronizar![:igual], "segunda passada não recalcula nada"
      assert_equal 3, chamadas

      FileUtils.rm(Classificador::CAMISAS.join("botafogo/b.jpg"))
      r = Vizinhos.sincronizar!
      assert_equal 1, r[:removidas]
      assert_equal 2, Vizinhos.total
    end
  end

  test "referência de outro modelo (versão diferente) é re-embutida; retreino não mexe em nada" do
    foto("botafogo/a.jpg", [200, 0, 0])
    Classificador.stub(:vetor_imagem, ->(_c, **) { [Sandbox.vetor(0), "CLIP teste", 0] }) do
      Vizinhos.sincronizar!
      assert_equal 1, Vizinhos.sincronizar![:igual], "o vetor do CLIP original não muda"
      Banco.exec("UPDATE referencias SET versao = 123") # vetor guardado por outro modelo
      assert_equal 1, Vizinhos.sincronizar![:atualizado]
    end
    assert_equal ["botafogo/a.jpg"], Vizinhos.buscar(Sandbox.vetor(0)).map { _1[:arquivo] }
  end

  test "mudar a foto de pasta só troca o rótulo, sem recalcular o vetor" do
    foto("botafogo/a.jpg", [200, 0, 0])
    chamadas = 0
    Classificador.stub(:vetor_imagem, ->(_c, **) { chamadas += 1; [Sandbox.vetor(0), "CLIP teste", 0] }) do
      Vizinhos.sincronizar!
      Banco.exec("UPDATE referencias SET epoca = '1999'") # rótulo errado no banco
      assert_equal :rotulo, Vizinhos.indexar("botafogo/a.jpg")
      assert_equal 1, chamadas
      assert_nil Banco.exec("SELECT epoca FROM referencias").first["epoca"]
    end
  end

  test "foto que não é camisa de futebol sai pelo filtro: sem busca, sem time" do
    gravar("botafogo/a.jpg", 0, time: "botafogo")
    textos = FiltroCamisa::CAMISA.map { Sandbox.vetor(500) } + FiltroCamisa::NAO_CAMISA.map { Sandbox.vetor(600) }
    FiltroCamisa.instance_variable_set(:@vetores, textos)
    ENV["FILTRO_CAMISA"] = "1"
    Classificador.stub(:vetor_imagem, [Sandbox.vetor(600), "CLIP teste", 0]) do
      r = Vizinhos.classificar(upload)
      assert_equal false, r[:camisa]
      refute r[:reconhecido]
      assert_empty r[:ranking]
    end
    Classificador.stub(:vetor_imagem, [Sandbox.vetor(500), "CLIP teste", 0]) do
      assert Vizinhos.classificar(upload)[:camisa]
    end
  ensure
    ENV.delete("FILTRO_CAMISA")
    FiltroCamisa.instance_variable_set(:@vetores, nil)
  end
end
