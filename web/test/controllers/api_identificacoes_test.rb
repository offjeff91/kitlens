require "test_helper"

class ApiIdentificacoesTest < ActionDispatch::IntegrationTest
  def foto
    f = Tempfile.new(["foto", ".jpg"])
    f.binmode
    f.write(Sandbox.jpeg)
    f.close
    Rack::Test::UploadedFile.new(f.path, "image/jpeg")
  end

  test "sem foto: 400" do
    post "/api/v1/identificar"
    assert_response :bad_request
  end

  test "lixo que não é imagem: 422" do
    f = Tempfile.new("foto"); f.write("isto não é uma imagem"); f.close
    post "/api/v1/identificar", params: { foto: Rack::Test::UploadedFile.new(f.path, "application/octet-stream") }
    assert_response :unprocessable_entity
  end

  test "aceita foto sem extensão no nome" do
    f = Tempfile.new("semextensao"); f.binmode; f.write(Sandbox.jpeg); f.close
    Classificador.stub(:vetor_imagem, ->(_c, **) { [Sandbox.vetor(0), "CLIP teste", 0] }) do
      post "/api/v1/identificar", params: { foto: Rack::Test::UploadedFile.new(f.path, "application/octet-stream") }
    end
    assert_response :success
  end

  test "com token configurado, sem o cabeçalho certo: 401" do
    ENV["API_TOKEN"] = "segredo"
    post "/api/v1/identificar", params: { foto: foto }
    assert_response :unauthorized
  ensure
    ENV.delete("API_TOKEN")
  end

  test "identifica e devolve candidatos com qid, sem deixar a foto enviada" do
    v = Sandbox.vetor(0)
    Vizinhos.gravar(arquivo: "botafogo/a.jpg", sha: "a", time: "botafogo", epoca: "1995", vetor: v)
    antes = Dir[Uploads::DIR.join("*")].size
    Classificador.stub(:vetor_imagem, ->(_c, **) { [v, "CLIP teste", 0] }) do
      ENV["API_TOKEN"] = "segredo"
      post "/api/v1/identificar", params: { foto: foto }, headers: { "X-Api-Token" => "segredo" }
    end
    assert_response :success
    j = JSON.parse(response.body)
    assert j["reconhecido"]
    assert_equal "botafogo", j["clube"]["pasta"]
    assert_equal "1995", j["epoca"].first["epoca"]
    assert_equal antes, Dir[Uploads::DIR.join("*")].size, "a foto enviada é apagada"
  ensure
    ENV.delete("API_TOKEN")
  end
end
