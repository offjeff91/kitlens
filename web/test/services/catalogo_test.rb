require "test_helper"

# Catálogo de clubes (Wikidata) no Postgres: candidatos por imagem (pgvector) e busca por nome.
class CatalogoTest < ActiveSupport::TestCase
  CLUBES = [
    { qid: "Q1", nome: "Club Atlético Independiente", pais: "Argentina", aliases: ["Independiente", "Rojo", "CAI"], relevancia: 60 },
    { qid: "Q2", nome: "Botafogo de Futebol e Regatas", pais: "Brasil", aliases: ["Botafogo"], relevancia: 70 },
    { qid: "Q3", nome: "Club Social y Deportivo Independiente José Terán", pais: "Equador", aliases: [], relevancia: 13 },
    { qid: "Q4", nome: "Clube Atlético Mineiro", pais: "Brasil", aliases: ["Galo"], relevancia: 55 }
  ].freeze

  test "importar! é idempotente, atualiza por qid e só apaga o vetor de quem mudou de nome" do
    assert_equal 4, Catalogo.importar!(CLUBES)
    Classificador.stub(:vetores_texto, ->(frases) { frases.each_index.map { Sandbox.vetor(_1) } }) { Catalogo.vetorizar! }
    assert_equal 4, Catalogo.vetorizados
    Catalogo.importar!(CLUBES)
    assert_equal 4, Catalogo.total
    assert_equal 4, Catalogo.vetorizados, "mesmo nome: mantém o vetor"
    Catalogo.importar!([CLUBES[0].merge(nome: "Club Atlético Independiente (Avellaneda)")])
    assert_equal 3, Catalogo.vetorizados, "nome novo: vetor a recalcular"
  end

  test "vetorizar! pede o texto de cada clube ao CLIP e grava o vetor" do
    Catalogo.importar!(CLUBES.first(2))
    pedidos = []
    Classificador.stub(:vetores_texto, ->(frases) { pedidos.concat(frases); frases.each_index.map { Sandbox.vetor(10 + _1) } }) do
      assert_equal 2, Catalogo.vetorizar!
      assert_equal 0, Catalogo.vetorizar!, "nada a fazer na segunda vez"
    end
    assert_includes pedidos, "a photo of a Club Atlético Independiente football shirt"
  end

  test "candidatos devolve os clubes de nome mais próximo da imagem, com a similaridade" do
    Catalogo.importar!(CLUBES)
    por_nome = { "Club Atlético Independiente" => Sandbox.vetor(0), "Botafogo de Futebol e Regatas" => Sandbox.vetor(50),
                 "Club Social y Deportivo Independiente José Terán" => Sandbox.vetor(0, 0.2), "Clube Atlético Mineiro" => Sandbox.vetor(100) }
    Classificador.stub(:vetores_texto, ->(frases) { frases.map { |f| por_nome.find { |n, _| f == Classificador.prompt(n) }.last } }) { Catalogo.vetorizar! }
    r = Catalogo.candidatos(Sandbox.vetor(0), k: 3)
    assert_equal "Q1", r.first[:qid]
    assert_in_delta 1.0, r.first[:sim], 1e-6
    assert_equal "Argentina", r.first[:pais]
    assert_equal 3, r.size
    assert_equal "Q3", r[1][:qid], "o segundo mais próximo é o de vetor com ruído na mesma direção"
  end

  test "candidatos ignora clubes ainda sem vetor" do
    Catalogo.importar!(CLUBES)
    assert_empty Catalogo.candidatos(Sandbox.vetor(0))
  end

  test "procurar ignora acento e caixa, acha pelo apelido, tolera erro de digitação e ordena por início e relevância" do
    Catalogo.importar!(CLUBES)
    assert_equal "Q4", Catalogo.procurar("atletico mineiro").first[:qid], "sem acento"
    assert_equal "Q1", Catalogo.procurar("ROJO").first[:qid], "pelo apelido"
    assert_equal "Q2", Catalogo.procurar("botafogo").first[:qid]
    assert_equal "Q2", Catalogo.procurar("Botafoguo").first[:qid], "erro de digitação (trigrama)"
    assert_equal %w[Q1 Q3], Catalogo.procurar("independiente").map { _1[:qid] }.first(2), "mais conhecido primeiro"
    assert_empty Catalogo.procurar("x"), "menos de 2 letras não busca"
    assert_empty Catalogo.procurar("100%_"), "% e _ não viram curinga"
  end
end
