require "test_helper"

class ConhecimentoTest < ActiveSupport::TestCase
  test "patrocinios lê a tabela Markdown: lista de patrocinadores, '—' vazio, '?' desconhecido, '/' troca de fornecedor" do
    File.write(Conhecimento::RAIZ.join("botafogo/patrocinios.md"), <<~MD)
      | Ano | Patrocinador na camisa | Fornecedor |
      |---|---|---|
      | 1990 | Coca-Cola, Pepsi | Penalty / Adidas |
      | 1991 | — | Umbro |
      | 1992 | ? | Umbro |
    MD
    p = Conhecimento.patrocinios["botafogo"]
    assert_equal({ camisa: ["Coca-Cola", "Pepsi"], material_esportivo: ["Penalty", "Adidas"] }, p[1990])
    assert_equal [], p[1991][:camisa]
    assert_nil p[1992][:camisa]
    assert_nil Conhecimento.patrocinios["flamengo"], "time sem tabela"
  end
end
