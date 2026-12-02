require "test_helper"

# Upload de fotos para teste: normalização para JPEG RGB, recorte da camisa ao lado, ids seguros.
class UploadsTest < ActiveSupport::TestCase
  SEM_RECORTE = [nil, { "erro" => "background removal server is not running" }].freeze

  test "gravar converte PNG com alpha para JPEG RGB (o informers não aceita RGBA)" do
    id = Recorte.stub(:aplicar, SEM_RECORTE) { Uploads.gravar(Sandbox.png_rgba, "png") }
    assert_match(/\A[0-9a-f]{16}\.jpg\z/, id)
    img = Vips::Image.new_from_file(Uploads.caminho(id).to_s)
    assert_equal 3, img.bands
    refute img.has_alpha?
  end

  test "gravar guarda a camisa recortada e a informação do recorte ao lado do original" do
    recortada = Sandbox.jpeg(10, 10, 10, lado: 20)
    info = { "recortou" => true, "modelo" => "u2net", "segundos" => 0.4, "area" => 0.8 }
    id = Recorte.stub(:aplicar, [recortada, info]) { Uploads.gravar(Sandbox.jpeg, "jpg") }

    assert Uploads.recortada(id).exist?
    assert_equal Uploads.recortada(id), Uploads.para_classificar(id), "os modelos olham a recortada"
    assert_equal 20, Vips::Image.new_from_file(Uploads.recortada(id).to_s).width
    assert_equal "u2net", Uploads.info_recorte(id)["modelo"]
  end

  test "sem recorte (servidor fora do ar ou camisa não achada) os modelos olham a foto inteira" do
    id = Recorte.stub(:aplicar, SEM_RECORTE) { Uploads.gravar(Sandbox.jpeg, "jpg") }
    assert_nil Uploads.recortada(id)
    assert_equal Uploads.caminho(id), Uploads.para_classificar(id)
    assert_equal "background removal server is not running", Uploads.info_recorte(id)["erro"]

    nao_achou = [Sandbox.jpeg, { "recortou" => false, "motivo" => "máscara pequena demais" }]
    id2 = Recorte.stub(:aplicar, nao_achou) { Uploads.gravar(Sandbox.jpeg, "jpg") }
    assert_nil Uploads.recortada(id2), "sem 'recortou', não grava a -rec.jpg"
  end

  test "gravar rejeita o que não é imagem com uma mensagem amigável" do
    erro = assert_raises(Uploads::Erro) { Uploads.gravar("isso não é uma imagem", "jpg") }
    assert_match(/Could not read this image/, erro.message)
  end

  test "caminho só aceita ids gerados pelo app (nada de ../)" do
    assert_nil Uploads.caminho("../../config/master.key")
    assert_nil Uploads.caminho("abc.jpg")
    assert_nil Uploads.caminho("0123456789abcdef.sh")
    assert_equal Uploads::DIR.join("0123456789abcdef.jpg"), Uploads.caminho("0123456789abcdef.jpg")
  end

  test "salvar ignora extensões que não são de imagem" do
    arquivo = Struct.new(:original_filename, :read).new("script.rb", "puts 1")
    assert_nil Uploads.salvar(arquivo)
  end

  test "baixar manda o User-Agent recebido (os coletores se identificam) e o padrão continua o da tela" do
    visto = []
    http = Object.new
    http.define_singleton_method(:request_get) do |_caminho, cabecalhos|
      visto << cabecalhos["User-Agent"]
      Net::HTTPNotFound.new("1.1", "404", "Not Found")
    end
    Net::HTTP.stub(:start, ->(*_args, **_opts, &bloco) { bloco.call(http) }) do
      assert_raises(Uploads::Erro) { Uploads.baixar("https://exemplo.com/a.jpg", recortar: false, ua: "kitlens/0.1 (teste)") }
      assert_raises(Uploads::Erro) { Uploads.baixar("https://exemplo.com/a.jpg", recortar: false) }
    end
    assert_equal ["kitlens/0.1 (teste)", Uploads::UA_PADRAO], visto
  end
end
