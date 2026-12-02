class ExemplosController < ApplicationController
  def foto
    return head(:not_found) unless foto_valida?(params[:pasta], params[:arquivo])
    send_file Classificador::CAMISAS.join(params[:pasta], params[:arquivo]), disposition: "inline"
  end

  private

  # arquivo pode ter subpasta ("1986/foto.jpg"), mas tem que ficar dentro de camisas/<pasta>/
  def foto_valida?(pasta, arquivo)
    return false unless Classificador.clubes.key?(pasta)
    return false unless Classificador::EXTENSOES.include?(File.extname(arquivo.to_s).delete(".").downcase)
    dir = Classificador::CAMISAS.join(pasta).expand_path
    caminho = dir.join(arquivo.to_s).expand_path
    caminho.to_s.start_with?("#{dir}/") && caminho.file?
  end
end
