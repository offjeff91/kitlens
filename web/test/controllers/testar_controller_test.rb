require "test_helper"

# Tela Testar: upload, identificação por vizinhos (sem palpite quando não reconhece), imagens.
class TestarControllerTest < ActionDispatch::IntegrationTest

  test "upload de arquivo redireciona para a página da foto e guarda a recortada" do
    foto = Rack::Test::UploadedFile.new(StringIO.new(Sandbox.png_rgba), "image/png", original_filename: "camisa.png")
    Recorte.stub(:aplicar, [Sandbox.jpeg(1, 1, 1, lado: 16), { "recortou" => true, "modelo" => "u2net", "segundos" => 0.3, "area" => 0.7 }]) do
      post testar_path, params: { foto: foto }
    end
    assert_response :redirect
    id = URI(response.location).query[/id=([0-9a-f]{16}\.jpg)/, 1]
    assert id, "redireciona com o id"
    assert Uploads.recortada(id).exist?
  end

  test "sem foto nem url, volta com aviso" do
    post testar_path, params: {}
    assert_redirected_to root_path
    assert_match(/Choose a photo/, flash[:alert])
  end

  test "página da foto sem referências: sem palpite, sem painéis de modelo por time" do
    id = Sandbox.upload
    Vizinhos.stub(:classificar, nil) { get root_path(id: id) }
    assert_response :success
    assert_select "#sel-time option[selected]", 0, "sem referências não há palpite de time"
    assert_select "#aviso-desconhecido", /Not recognised/
    assert_select "#clip-original", 0
    assert_select "input#chk-tec"
    refute_match(/discordam/, response.body)
  end

  VIZINHOS = { ranking: [{ pasta: "flamengo", nome: "Flamengo", score: 0.9, vizinhos: 9, time: "flamengo", melhor_similaridade: 0.88 },
                         { pasta: "botafogo", nome: "Botafogo", score: 0.1, vizinhos: 1, time: "botafogo", melhor_similaridade: 0.7 }],
               melhor_similaridade: 0.88, reconhecido: true, segundos: 0.1,
               candidatos: [{ qid: "Q1", nome: "Independiente", pais: "Argentina", sim: 0.3 }], vetor: Sandbox.vetor(0), versao: 1,
               vizinhos: [{ arquivo: "flamengo/1991/a.jpg", time: "flamengo", epoca: "1991", sim: 0.88 }] }.freeze

  test "o time vem dos vizinhos quando há referências, mesmo que o CLIP por frases discorde" do
    id = Sandbox.upload
    Vizinhos.stub(:classificar, VIZINHOS) do
      Vizinhos.stub(:epoca, [{ epoca: "1991", score: 1.0 }]) do
        get root_path(id: id) # frases dizem botafogo
      end
    end
    assert_response :success
    assert_select "#sel-time option[selected][value=flamengo]"
    assert_select "#vizinhos-tec img[src*='/fotos/flamengo/1991/a.jpg']"
    assert_select "#aviso-desconhecido", 0
  end

  test "foto longe de tudo avisa que pode ser um time que ainda não está na coleção" do
    id = Sandbox.upload
    longe = VIZINHOS.merge(reconhecido: false, melhor_similaridade: 0.41)
    Vizinhos.stub(:classificar, longe) { Vizinhos.stub(:epoca, nil) { get root_path(id: id) } }
    assert_select "#aviso-desconhecido", /Not recognised/
    assert_select "#aviso-desconhecido", /41/
    assert_select "#aviso-desconhecido .cand[data-nome=Independiente]", 1, "candidato do catálogo"
    assert_select "#sel-time option[selected]", 0, "não chuta um dos times da coleção"
    assert_select "#sel-time option[value='']", /Choose a club/
  end

  test "sem Postgres a página continua, sem time" do
    id = Sandbox.upload
    Vizinhos.stub(:classificar, ->(_c) { raise Banco::Indisponivel, "fora" }) { get root_path(id: id) }
    assert_response :success
    assert_select "#aviso-desconhecido", /Not recognised/
    assert_select "#sel-time option[selected]", 0
  end

  test "uploads/:id serve o original e ?rec=1 a recortada" do
    id = Sandbox.upload
    get upload_path(id)
    assert_response :success
    get upload_path(id, rec: 1)
    assert_response :not_found, "sem recorte"
    File.binwrite(Uploads::DIR.join(id.sub(".jpg", "-rec.jpg")), Sandbox.jpeg)
    get upload_path(id, rec: 1)
    assert_response :success
  end

  test "ids fora do padrão não batem na rota" do
    get "/uploads/../../config/routes.rb"
    assert_response :not_found
  end
end
