require "test_helper"

# A época (pasta da coleção) vem do "ano" livre que a VLM escreve na ficha, não mais de um classificador de época.
class FichaVlmTest < ActiveSupport::TestCase
  test "epoca_de normaliza o ano livre da VLM para o formato das pastas" do
    assert_equal "1992", FichaVlm.epoca_de("1992")
    assert_equal "1992", FichaVlm.epoca_de("circa 1992")
    assert_equal "1995-1996", FichaVlm.epoca_de("1995-1996")
    assert_equal "1996-1997", FichaVlm.epoca_de("1996/97")
    assert_equal "1996-1997", FichaVlm.epoca_de("1996-97")
    assert_equal "1989-1990", FichaVlm.epoca_de("1989/90")
    assert_equal "1991-1992", FichaVlm.epoca_de("1992-1991"), "ordena a faixa"
  end

  test "epoca_de devolve nil quando não há ano reconhecível" do
    assert_nil FichaVlm.epoca_de("early 1990s")
    assert_nil FichaVlm.epoca_de(nil)
    assert_nil FichaVlm.epoca_de("null")
    assert_nil FichaVlm.epoca_de("")
  end

  test "normalizar ignora acentos, espaços, parênteses e aplica apelidos" do
    assert_equal "parimatch", FichaVlm.normalizar("Pari Match")
    assert_equal "cocacola", FichaVlm.normalizar("Coca-Cola (patrocínio master)")
    assert_equal "7up", FichaVlm.normalizar("Seven Up"), "apelido"
    assert_nil FichaVlm.normalizar("unknown")
    assert_nil FichaVlm.normalizar(nil)
  end

  test "validar cruza patrocinador e fabricante com a tabela de patrocínios do time" do
    v = FichaVlm.validar("patrocinador" => "Pari Match", "fabricante" => "Reebok")
    assert_nil v[:parcial]
    assert_equal({ "botafogo" => ["2023-2024"] }, v[:anos_por_time])
  end

  test "validar cai para só o fabricante quando o patrocinador não bate (parcial)" do
    v = FichaVlm.validar("patrocinador" => "Pepsi", "fabricante" => "Umbro")
    assert_equal "fabricante", v[:parcial]
    assert_equal({ "botafogo" => ["1992"] }, v[:anos_por_time])
  end

  test "validar sem nada reconhecível devolve nil" do
    assert_nil FichaVlm.validar("patrocinador" => nil, "fabricante" => "unknown")
  end
end
