# API de identificação de uma foto: POST /api/v1/identificar (multipart, campo `foto`).
# Devolve clube (com qid da Wikidata), candidatos, similaridade, época provável e sugestões do catálogo. Não grava nada na coleção e apaga a
# foto enviada. Autenticação: cabeçalho X-Api-Token igual a ENV["API_TOKEN"]; sem a variável, só aceita chamadas de 127.0.0.1.
module Api
  module V1
    class IdentificacoesController < ActionController::Base
      skip_forgery_protection
      before_action :autenticar

      def create
        return render(json: { erro: "send the photo in the `foto` field" }, status: :bad_request) unless params[:foto].respond_to?(:original_filename)
        bytes = params[:foto].read
        return render(json: { erro: "image too large" }, status: :payload_too_large) if bytes.bytesize > Uploads::LIMITE
        id = Uploads.gravar(bytes, nil, recortar: false) # valida pelo conteúdo (o nome do arquivo pode não ter extensão)
        Uploads.recortar(id)
        render json: resposta(id)
      rescue Uploads::Erro => e
        render json: { erro: e.message }, status: :unprocessable_entity
      rescue Banco::Indisponivel => e
        render json: { erro: "database unavailable: #{e.message}" }, status: :service_unavailable
      ensure
        Dir[Uploads::DIR.join("#{id.sub(/\.\w+\z/, '')}*")].each { File.delete(_1) rescue nil } if id # original, recorte e info do recorte
      end

      private

      def autenticar
        token = ENV["API_TOKEN"].presence
        ok = token ? ActiveSupport::SecurityUtils.secure_compare(request.headers["X-Api-Token"].to_s, token) : request.local?
        render(json: { erro: "unauthorized" }, status: :unauthorized) unless ok
      end

      def resposta(id) = IdentificarFoto.resposta(id)
    end
  end
end
