class TestarController < ApplicationController
  # GET / e GET /?id=<upload>: com id, reclassifica uma foto já enviada (ex.: depois de salvar na coleção)
  def index
    @frases = frases_param
    if Uploads.caminho(params[:id])&.exist?
      @id = params[:id]
      # Os modelos olham a camisa recortada (sem fundo), quando o recorte a achou; a página mostra as duas
      caminho = Uploads.para_classificar(@id)
      @recorte = Uploads.info_recorte(@id)
      @recortada = Uploads.recortada(@id).present?
      @livre = Classificador.prever_livre(caminho, @frases) if @frases.any?
      # Time apontado. A época NÃO vem mais do classificador de época do CLIP
      # (errava demais): ela é derivada do "ano" que a VLM lê na ficha (FichaVlm.epoca_de), já na página.
      # Time apontado: pelos vizinhos mais próximos entre as fotos que você já rotulou (escala para milhares de times
      # e reconhece time novo sem retreino); sem referências, pelo CLIP por frases como antes
      @vizinhos = vizinhos_de(caminho)
      @epoca_vizinhos = @vizinhos&.dig(:reconhecido) && Vizinhos.epoca(@vizinhos[:vetor], @vizinhos[:versao], @vizinhos[:ranking].first[:pasta])
      # Só há palpite se a foto estiver perto de alguma foto rotulada; senão "não reconhecido" (nada de escolher o menos
      # improvável entre os times da coleção): a tela mostra candidatos do catálogo e deixa escolher ou criar o time
      @palpite = @vizinhos[:ranking].first[:pasta] if @vizinhos&.dig(:reconhecido)
    else
      # Empty state: how many references vote today (nil when the database is unavailable)
      @referencias = (Vizinhos.total rescue nil)
      @clubes = Classificador.clubes.size
    end
  end

  # Recebe um arquivo (foto) ou uma URL de imagem (url, quando se arrasta de um site)
  def create
    @id =
      if params[:foto].respond_to?(:original_filename)
        Uploads.salvar(params[:foto])
      elsif params[:url].present?
        Uploads.baixar(params[:url])
      end
    return redirect_to(root_path, alert: "Choose a photo (jpg, png or webp) or drag an image from a website.") unless @id

    redirect_to root_path(id: @id, frases: params[:frases].presence)
  rescue Uploads::Erro => e
    redirect_to root_path, alert: e.message
  end

  # ?rec=1 devolve a camisa recortada
  def imagem
    caminho = params[:rec].present? ? Uploads.recortada(params[:id]) : Uploads.caminho(params[:id])
    return head(:not_found) unless caminho&.exist?
    send_file caminho, disposition: "inline"
  end

  private

  def frases_param = params[:frases].to_s.lines.map(&:strip).reject(&:empty?).first(30)

  # Sem o Postgres a foto fica "não identificada" (a tela segue funcionando, sem time)
  def vizinhos_de(caminho)
    Vizinhos.classificar(caminho)
  rescue Banco::Indisponivel => e
    Rails.logger.warn("vizinhos indisponíveis: #{e.message}")
    nil
  end
end
