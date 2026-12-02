require "test_helper"

# Os pipelines do CLIP são substituídos: aqui se testa o que o app faz em volta deles.
class ClassificadorTest < ActiveSupport::TestCase
  # --- campos da ficha aprendidos pelo modelo multi-campo (campos.json ao lado do ONNX) ---
  test "prompts seguem o template do treino" do
    assert_equal "a photo of a Botafogo football shirt", Classificador.prompt("Botafogo")
  end

  test "épocas são as subpastas AAAA ou AAAA-AAAA do time" do
    FileUtils.mkdir_p([Classificador::CAMISAS.join("botafogo/1992"), Classificador::CAMISAS.join("botafogo/1995-1996"), Classificador::CAMISAS.join("botafogo/rascunho")])
    assert_equal %w[1992 1995-1996], Classificador.epocas("botafogo")
    assert_equal [], Classificador.epocas("inexistente")
  end

  test "criar_clube registra em clubes.json e cria a pasta; recusa vazio e repetido" do
    pasta, erro = Classificador.criar_clube("Atlético Mineiro")
    assert_nil erro
    assert_equal "atleticomineiro", pasta
    assert Classificador::CAMISAS.join(pasta).directory?
    assert_equal "Atlético Mineiro", Classificador.clubes[pasta]
    assert_equal [nil, "Type the club name."], Classificador.criar_clube("  ")
    assert_match(/already exists/, Classificador.criar_clube("Botafogo").last)
  end

  test "pistas_lista junta patrocinadores e fornecedores dos anos da época" do
    assert_equal({ camisa: ["Coca-Cola"], material: ["Umbro", "ProOnze"] }, Classificador.pistas_lista("botafogo", "1992-1993"))
    assert_nil Classificador.pistas_lista("botafogo", "1950")
    assert_nil Classificador.pistas_lista("flamengo", "1992"), "sem tabela"
  end
end
