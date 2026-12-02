require "test_helper"

# POST /referencias: salva a foto (e a recortada) como referência rotulada, com a ficha corrigida, e corrige o cache.
class ReferenciasControllerTest < ActionDispatch::IntegrationTest
  def salvar(corpo)
    # Saving also indexes the photo; the double keeps the suite from downloading and running CLIP
    Classificador.stub(:vetor_imagem, [Sandbox.vetor(0), "CLIP teste", Vizinhos::VERSAO]) do
      post referencias_path, params: corpo.to_json, headers: { "Content-Type" => "application/json" }
    end
    JSON.parse(response.body)
  end

  def upload_com_recorte
    id = Sandbox.upload
    File.binwrite(Uploads::DIR.join(id.sub(".jpg", "-rec.jpg")), Sandbox.jpeg(9, 9, 9, lado: 16))
    id
  end

  test "salva original e recortada na pasta do time/época (época vem do ano) com a ficha em JSON ao lado" do
    id = upload_com_recorte
    d = salvar(id: id, pasta: "botafogo", ficha: { ano: "1996/97", patrocinador: "Seven Up", fabricante: "Finta", tipo: "home", cores: "preto, branco" }, treinar: false)
    assert_response :success
    assert_equal "Botafogo · 1996-1997", d["onde"]

    pasta = Classificador::CAMISAS.join("botafogo/1996-1997")
    assert pasta.join("app-#{id}").exist?
    assert Classificador::RECORTADAS.join("botafogo/1996-1997/app-#{id}").exist?
    gabarito = JSON.parse(pasta.join("app-#{id.sub('.jpg', '.json')}").read)
    assert_equal "Seven Up", gabarito["patrocinador"]
    assert_equal %w[preto branco], gabarito["cores"], "cores viram lista"
    assert_equal "1996-1997", gabarito["epoca"]
  end

  test "nome do catálogo igual a um time da coleção usa o time que já existe, sem duplicar" do
    id = Sandbox.upload
    d = salvar(id: id, pasta: "__novo__", novo_time: "Botafogo", ficha: {})
    assert_response :success
    assert_equal "Botafogo", d["onde"]
    assert Classificador::CAMISAS.join("botafogo/app-#{id}").exist?
  end

  test "sem ano reconhecível a foto vai para a raiz do time" do
    id = Sandbox.upload
    d = salvar(id: id, pasta: "flamengo", ficha: { ano: "anos 80" })
    assert_equal "Flamengo", d["onde"]
    assert Classificador::CAMISAS.join("flamengo/app-#{id}").exist?
  end

  test "corrige a entrada do cache semântico apontada pela página" do
    id = Sandbox.upload
    e = CacheSemantico.guardar(Uploads.caminho(id), Sandbox.vetor(0), 1, time: "flamengo", epoca: "2023", ficha: Sandbox.ficha_vlm)
    salvar(id: id, pasta: "botafogo", cache_id: e["id"], ficha: { ano: "2024", patrocinador: "Parimatch" })
    e = CacheSemantico.por_id(e["id"])
    assert_equal ["botafogo", "2024", "2024", true], [e["time"], e["epoca"], e["ficha"]["dados"]["ano"], e["ficha"]["corrigida"]]
  end

  test "time novo é criado na hora" do
    d = salvar(id: Sandbox.upload, pasta: "__novo__", novo_time: "Cruzeiro", ficha: { ano: "2003" })
    assert_equal "Cruzeiro · 2003", d["onde"]
    assert_equal "Cruzeiro", Classificador.clubes["cruzeiro"]
  end

  test "recusa time inválido e foto inexistente" do
    salvar(id: Sandbox.upload, pasta: "corinthians", ficha: {})
    assert_response :unprocessable_entity
    salvar(id: "0123456789abcdef.jpg", pasta: "botafogo", ficha: {})
    assert_response :not_found
  end
end
