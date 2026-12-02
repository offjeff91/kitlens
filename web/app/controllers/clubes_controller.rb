# Busca de clubes no catálogo mundial pelo nome (sem acento, com apelido e erro de digitação), para a tela de time novo
class ClubesController < ApplicationController
  def buscar
    render json: Catalogo.procurar(params[:q].to_s.strip, k: 8).map { _1.slice(:qid, :nome, :pais) }
  rescue Banco::Indisponivel
    render json: []
  end
end
