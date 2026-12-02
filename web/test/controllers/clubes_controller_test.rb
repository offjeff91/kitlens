require "test_helper"

class ClubesControllerTest < ActionDispatch::IntegrationTest
  setup { Sandbox.limpar; Catalogo.importar!([{ qid: "Q1", nome: "Club Atlético Independiente", pais: "Argentina", aliases: ["Independiente"], relevancia: 50 }]) }

  test "busca no catálogo sem acento e por apelido" do
    get clubes_buscar_path(q: "independiénte")
    assert_response :success
    assert_equal ["Club Atlético Independiente"], JSON.parse(response.body).map { _1["nome"] }
  end

  test "consulta curta devolve lista vazia" do
    get clubes_buscar_path(q: "i")
    assert_equal [], JSON.parse(response.body)
  end

  test "Postgres fora do ar devolve lista vazia" do
    Catalogo.stub(:procurar, ->(*, **) { raise Banco::Indisponivel, "fora" }) { get clubes_buscar_path(q: "flamengo") }
    assert_response :success
    assert_equal [], JSON.parse(response.body)
  end
end
