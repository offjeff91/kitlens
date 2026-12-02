require "net/http"

# Guarda temporariamente as fotos enviadas para teste, em tmp/uploads.
module Uploads
  DIR = Rails.root.join("tmp/uploads")
  ID = /\A[0-9a-f]{16}\.(?:jpg|jpeg|png|webp)\z/
  TIPOS = { "image/jpeg" => "jpg", "image/png" => "png", "image/webp" => "webp" }.freeze
  LIMITE = 15.megabytes
  UA_PADRAO = "Mozilla/5.0 (kitlens)".freeze # foto arrastada de um site; os coletores passam o próprio (ua:)

  class Erro < StandardError; end

  module_function

  def salvar(arquivo)
    ext = File.extname(arquivo.original_filename).downcase.delete(".")
    return nil unless Classificador::EXTENSOES.include?(ext)
    gravar(arquivo.read, ext)
  end

  # Baixa a imagem de uma URL (foto arrastada de um site). Segue até 3 redirecionamentos.
  def baixar(url, saltos = 3, recortar: true, ua: UA_PADRAO)
    uri = URI.parse(url.to_s.strip)
    raise Erro, "That does not look like an image address." unless uri.is_a?(URI::HTTP) && uri.host

    resposta = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 8, read_timeout: 15) do |http|
      http.request_get(uri.request_uri, "User-Agent" => ua, "Accept" => "image/*")
    end
    case resposta
    when Net::HTTPRedirection
      raise Erro, "The address redirects too many times." if saltos.zero?
      return baixar(URI.join(uri, resposta["location"]).to_s, saltos - 1, recortar: recortar, ua: ua)
    when Net::HTTPSuccess
      tipo = resposta["content-type"].to_s.split(";").first
      ext = TIPOS[tipo]
      raise Erro, "The site did not return a jpg/png/webp image (got #{tipo.presence || 'nothing'}). Try saving the image and dropping the file." unless ext
      raise Erro, "Image too large." if resposta.body.bytesize > LIMITE
      gravar(resposta.body, ext, recortar: recortar)
    else
      raise Erro, "The site refused the download (#{resposta.code})."
    end
  rescue URI::InvalidURIError, SocketError, Timeout::Error, OpenSSL::SSL::SSLError, Errno::ECONNREFUSED => e
    raise Erro, "Could not download the image (#{e.class.name.demodulize})."
  end

  # Grava sempre como JPEG RGB: o informers não converte imagens com canal alpha (PNG/WebP transparentes),
  # e a rotação EXIF de fotos de celular precisa ser aplicada antes de classificar.
  # Ao lado do original (<id>.jpg) fica a camisa recortada (<id>-rec.jpg) e o que o recorte achou (<id>-rec.json).
  def gravar(bytes, _ext, recortar: true)
    # Acesso aleatório (padrão): autorot em foto de celular rotacionada falha com "out of order read" em :sequential.
    img = Vips::Image.new_from_buffer(bytes, "").autorot
    img = img.flatten(background: [255, 255, 255]) if img.has_alpha?
    img = img.colourspace(:srgb) if img.interpretation != :srgb
    id = "#{SecureRandom.hex(8)}.jpg"
    FileUtils.mkdir_p(DIR)
    img.jpegsave(DIR.join(id).to_s, Q: 92)
    recortar(id) if recortar
    id
  rescue Vips::Error => e
    raise Erro, "Could not read this image (#{e.message.lines.first&.strip})."
  end

  def recortar(id)
    rec, info = Recorte.aplicar(File.binread(DIR.join(id)))
    File.binwrite(DIR.join(id.sub(/\.jpg\z/, "-rec.jpg")), rec) if rec && info["recortou"]
    File.write(DIR.join(id.sub(/\.jpg\z/, "-rec.json")), JSON.generate(info))
  end

  def caminho(id) = id.to_s.match?(ID) ? DIR.join(id) : nil

  # Camisa recortada, se o recorte achou a camisa; senão nil
  def recortada(id)
    arq = caminho(id)&.then { DIR.join(_1.basename.to_s.sub(/\.\w+\z/, "-rec.jpg")) }
    arq&.exist? ? arq : nil
  end

  # O que os modelos devem olhar: a camisa recortada quando existe, senão a foto inteira
  def para_classificar(id) = recortada(id) || caminho(id)

  def info_recorte(id)
    arq = caminho(id)&.then { DIR.join(_1.basename.to_s.sub(/\.\w+\z/, "-rec.json")) }
    arq&.exist? ? JSON.parse(arq.read) : nil
  end
end
