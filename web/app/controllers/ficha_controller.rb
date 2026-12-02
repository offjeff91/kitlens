# Ficha da camisa (OCR + tabela, VLM local), com cache semântico.
class FichaController < ApplicationController
  def show
    return render(json: { erro: "Foto não encontrada." }, status: :not_found) unless Uploads.caminho(params[:id])&.exist?
    caminho = Uploads.para_classificar(params[:id]) # a VLM e o vetor do cache olham a camisa recortada, quando há
    time = params[:time].to_s
    time = nil unless Classificador.clubes.key?(time)
    forcar = params[:forcar].present?

    vetor, t_vetor, modelo, versao = CacheSemantico.vetor(caminho)
    prox = CacheSemantico.mais_proxima(vetor, versao)
    procedencia = { metodo: modelo, vetor_segundos: t_vetor, limiar: CacheSemantico::LIMIAR,
                    mais_proxima: prox && { id: prox[:entrada]["id"], similaridade: prox[:similaridade], time: prox[:entrada]["time"], epoca: prox[:entrada]["epoca"] } }

    # Exatamente a mesma foto (mesmo hash) já analisada: reaproveita direto, sem depender da similaridade nem do time.
    # Senão, foto quase idêntica (>= limiar) do mesmo time também serve; a época guardada é a que a própria ficha deu.
    mesma = CacheSemantico.por_id(CacheSemantico.id_de(caminho))
    if !forcar && (mesma || CacheSemantico.reaproveitavel?(prox, time, nil))
      e = mesma || prox[:entrada]
      procedencia[:mesma_foto] = true if mesma
      # a ficha guardada vem do JSON com chaves em string: as novas também precisam ser string, senão "segundos" duplica
      return render json: e["ficha"].merge({ origem: "reaproveitada", cache_id: e["id"], segundos: t_vetor, procedencia: procedencia,
                                             epoca: FichaVlm.epoca_de(e.dig("ficha", "dados", "ano")) }.deep_stringify_keys)
    end

    # Ficha rápida: OCR + tabela de patrocínios. Se fecha patrocinador, fabricante e ano, a VLM nem é chamada.
    rapida = FichaRapida.gerar(caminho, pasta_time: time)
    if rapida && rapida[:completa] && !forcar
      epoca = FichaVlm.epoca_de(rapida[:dados]["ano"])
      e = CacheSemantico.guardar(caminho, vetor, versao, time: time, epoca: epoca, ficha: rapida)
      return render json: rapida.merge(origem: "rapida", cache_id: e["id"], procedencia: procedencia, epoca: epoca)
    end
    # ?so_rapida=1: a página pede primeiro só a rápida, mostra o que o OCR achou e então pede a completa (VLM)
    if params[:so_rapida].present?
      parcial = rapida || { dados: {}, fontes: {}, lacunas: FichaRapida::ESSENCIAIS, completa: false }
      return render json: parcial.merge(origem: "parcial", procedencia: procedencia)
    end
    # ?sem_vlm=1 (modo sem VLM): a rápida é a resposta final mesmo incompleta; as lacunas ficam em branco para o
    # usuário preencher. Não vai para o cache (uma ficha com buracos não serve de referência); ao salvar, a correção vai.
    if params[:sem_vlm].present? && !forcar
      parcial = rapida || { dados: { "time" => time && Classificador.clubes[time] }, fontes: {}, lacunas: FichaRapida::ESSENCIAIS, completa: false, segundos: t_vetor }
      return render json: parcial.merge(origem: "rapida", cache_id: nil, procedencia: procedencia, epoca: FichaVlm.epoca_de(parcial[:dados]["ano"]))
    end

    resultado = FichaVlm.gerar(caminho, pasta_time: time, ocr: rapida&.dig(:ocr, :textos))
    resultado = FichaRapida.mesclar(resultado, rapida) # o que o OCR casou prevalece
    # Sem time escolhido, o clube que a VLM "leu" não vira o time da ficha (ela alucina): fica à parte, como pista
    if time.nil? && resultado[:dados].is_a?(Hash) && resultado[:dados]["time"].present?
      resultado[:dados]["time_lido_pela_vlm"] = resultado[:dados].delete("time")
    end
    epoca = FichaVlm.epoca_de(resultado[:dados]["ano"])
    e = CacheSemantico.guardar(caminho, vetor, versao, time: time, epoca: epoca, ficha: resultado.except(:bruto))
    render json: resultado.merge(origem: "gerada", cache_id: e["id"], procedencia: procedencia, epoca: epoca)
  rescue Banco::Indisponivel => e
    render json: { erro: "Cache semântico (Postgres) fora do ar: #{e.message}" }, status: :service_unavailable
  rescue FichaVlm::Erro => e
    render json: { erro: e.message }, status: :service_unavailable
  end

  def miniatura
    bytes = CacheSemantico.miniatura(params[:id])
    return head(:not_found) unless bytes
    send_data bytes, type: "image/jpeg", disposition: "inline"
  rescue Banco::Indisponivel
    head :service_unavailable
  end
end
