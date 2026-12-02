# Salva uma foto testada na coleção (camisas/<time>/[<época>/]) com a ficha corrigida pelo usuário, e já a põe nas
# referências da busca de vizinhos (sem retreino). A tela chama por fetch com JSON e não recarrega.
class ReferenciasController < ApplicationController
  def create
    corpo = request.content_type.to_s.include?("json") ? (JSON.parse(request.body.read) rescue {}) : params.to_unsafe_h
    id = corpo["id"].to_s
    origem = Uploads.caminho(id)
    return erro("Photo not found.", :not_found) unless origem&.exist?

    pasta = corpo["pasta"].to_s
    if pasta == "__novo__"
      existente = I18n.transliterate(corpo["novo_time"].to_s).downcase.gsub(/[^a-z0-9]+/, "") # nome do catálogo = time que já existe
      if Classificador.clubes.key?(existente)
        pasta = existente
      else
        pasta, falha = Classificador.criar_clube(corpo["novo_time"])
        return erro(falha) if falha
      end
    end
    return erro("Choose a club before saving.") unless Classificador.clubes.key?(pasta)

    # A ficha corrigida: só os campos editáveis (cores vira lista); a época (pasta) vem do ano
    ficha = (corpo["ficha"].is_a?(Hash) ? corpo["ficha"] : {}).slice("ano", "patrocinador", "fabricante", "tipo", "cor_principal", "cores")
                                                            .transform_values { _1.to_s.strip.presence }.compact
    ficha["cores"] = ficha["cores"].split(/\s*,\s*/).reject(&:empty?) if ficha["cores"]
    epoca = FichaVlm.epoca_de(ficha["ano"]).to_s

    # Original em camisas/ e a recortada em camisas_recortadas/ (mesma árvore e nome, que é a que treina)
    destino_dir = Classificador::CAMISAS.join(pasta, epoca)
    FileUtils.mkdir_p(destino_dir)
    nome = "app-#{origem.basename}"
    FileUtils.cp(origem, destino_dir.join(nome))
    if (rec = Uploads.recortada(id))
      rec_dir = Classificador::RECORTADAS.join(pasta, epoca)
      FileUtils.mkdir_p(rec_dir)
      FileUtils.cp(rec, rec_dir.join(nome))
    end
    begin
      Vizinhos.indexar(destino_dir.join(nome).relative_path_from(Classificador::CAMISAS).to_s)
    rescue Banco::Indisponivel => e
      Rails.logger.warn "foto salva na coleção, mas não entrou nas referências: #{e.message}"
    end
    # A ficha corrigida fica ao lado da foto (app-<id>.json): é o "gabarito" dessa camisa
    File.write(destino_dir.join(nome.sub(/\.\w+\z/, ".json")), JSON.pretty_generate(ficha.merge("time" => pasta, "epoca" => epoca.presence)))
    # ...e corrige a entrada do cache semântico, para a próxima foto parecida já vir certa
    begin
      CacheSemantico.corrigir(corpo["cache_id"], time: pasta, epoca: epoca.presence, dados: ficha)
    rescue Banco::Indisponivel => e
      Rails.logger.warn "foto salva na coleção, mas o cache não foi corrigido: #{e.message}"
    end

    onde = epoca.present? ? "#{Classificador.clubes[pasta]} · #{epoca}" : Classificador.clubes[pasta]
    render json: { ok: true, onde: onde }
  end

  private

  def erro(msg, status = :unprocessable_entity) = render(json: { erro: msg }, status: status)
end
