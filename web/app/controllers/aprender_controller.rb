class AprenderController < ApplicationController
  def index
    @clubes = Classificador.clubes.size
    @referencias = (Vizinhos.total rescue nil)
    @catalogo = (Catalogo.total rescue nil)
  end
end
