require "test_helper"

# Projeção linear sobre o vetor do CLIP: o cálculo em Ruby tem que bater com o numpy do experimento, e a vizinhança tem que poder
# buscar no espaço projetado sem mexer no original.
class ProjecaoTest < ActiveSupport::TestCase
  AMOSTRA = JSON.parse(File.read(File.expand_path("../fixtures/files/projecao_amostra.json", __dir__)))

  test "aplicar bate com o numpy (z = normalize(x + x @ W))" do
    AMOSTRA.each do |a|
      z = Projecao.aplicar(a["x"])
      assert_equal 512, z.size
      assert_in_delta 1.0, Math.sqrt(z.sum { _1 * _1 }), 1e-5
      assert_operator z.zip(a["z"]).map { |r, n| (r - n).abs }.max, :<, 1e-5
    end
  end

  test "a matriz tem 512x512 e a projeção não é a identidade" do
    assert_equal 512 * 512, Projecao.matriz.size
    x = AMOSTRA.first["x"]
    assert_operator Projecao.aplicar(x).zip(x).sum { |a, b| a * b }, :<, 0.9999
  end

  test "gravar guarda o vetor projetado e buscar no espaço projetado acha a própria foto" do
    v = Sandbox.vetor(3)
    Vizinhos.gravar(arquivo: "botafogo/p.jpg", sha: "p", time: "botafogo", epoca: nil, vetor: v)
    Vizinhos.gravar(arquivo: "flamengo/q.jpg", sha: "q", time: "flamengo", epoca: nil, vetor: Sandbox.vetor(9))
    assert_equal 2, Banco.exec("SELECT count(*) FROM referencias WHERE vetor_p IS NOT NULL").getvalue(0, 0).to_i
    r = Vizinhos.buscar(v, Vizinhos::VERSAO, k: 2, espaco: :projetado)
    assert_equal "botafogo/p.jpg", r.first[:arquivo]
    assert_in_delta 1.0, r.first[:sim], 1e-4
    assert_equal "botafogo/p.jpg", Vizinhos.buscar(v, Vizinhos::VERSAO, k: 1).first[:arquivo], "o original continua intacto"
  end

  test "foto sem vetor_p fica de fora da busca projetada, e completar_projecao! a recoloca" do
    v = Sandbox.vetor(4)
    Vizinhos.gravar(arquivo: "botafogo/s.jpg", sha: "s", time: "botafogo", epoca: nil, vetor: v)
    Banco.exec("UPDATE referencias SET vetor_p = NULL")
    assert_empty Vizinhos.buscar(v, Vizinhos::VERSAO, k: 1, espaco: :projetado)
    assert_equal 1, Vizinhos.completar_projecao!
    assert_equal "botafogo/s.jpg", Vizinhos.buscar(v, Vizinhos::VERSAO, k: 1, espaco: :projetado).first[:arquivo]
  end

  test "espaço: projetado fora dos testes, com o limiar 0,835; VIZINHOS_ESPACO força" do
    assert_equal :original, Vizinhos.espaco # nos testes
    ENV["VIZINHOS_ESPACO"] = "projetado"
    assert_equal :projetado, Vizinhos.espaco
    assert_equal Vizinhos::LIMIAR_PROJETADO, Vizinhos.limiar
  ensure
    ENV.delete("VIZINHOS_ESPACO")
  end

  test "classificar no espaço projetado reconhece e usa o limiar projetado" do
    v = Sandbox.vetor(0)
    Vizinhos.gravar(arquivo: "botafogo/a.jpg", sha: "a", time: "botafogo", epoca: nil, vetor: v)
    ENV["VIZINHOS_ESPACO"] = "projetado"
    clip = ->(_c, **) { [v, "CLIP teste", 0] }
    Classificador.stub(:vetor_imagem, clip) do
      r = Vizinhos.classificar(Uploads::DIR.join(Sandbox.upload(Sandbox.jpeg(10, 10, 10))))
      assert r[:reconhecido]
      assert_equal "botafogo", r[:ranking].first[:pasta]
    end
  ensure
    ENV.delete("VIZINHOS_ESPACO")
  end
end
