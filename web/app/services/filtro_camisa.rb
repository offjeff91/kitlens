# Primeiro filtro da identificação: a foto é uma camisa de futebol (frente, costas, detalhe, staff)? Se for outra coisa
# (paisagem, pessoa, carro, comida, logo solto), a busca de vizinhos nem roda: o vizinho "menos distante" de uma foto
# sem relação com camisa ainda poderia passar do limiar e receber um time.
# Zero-shot no vetor de imagem que o embedding já calcula (custo zero); os prompts viram vetores de texto uma vez só.
module FiltroCamisa
  # Probabilidade mínima de "camisa" (soma das frases de camisa no softmax contra as de não-camisa).
  MINIMO = 0.5
  # Escala do softmax do CLIP (logit_scale = 100)
  ESCALA = 100.0

  CAMISA = [
    "a photo of a football shirt",
    "the front of a soccer jersey laid flat or on a hanger",
    "a soccer jersey worn by a person",
    "the back of a football jersey with a player name and number",
    "a close-up detail of a football shirt: tag, label, crest, badge or fabric",
    "a goalkeeper jersey",
    "a staff or training shirt of a football club"
  ].freeze

  NAO_CAMISA = [
    "a photo of a landscape",
    "a photo of a person's face",
    "a photo of a car",
    "a photo of food",
    "a photo of an animal",
    "a photo of a building",
    "a logo or an icon on a plain background",
    "a screenshot of a text document",
    "a photo of shoes, a bag or a hat",
    "a photo of a football stadium or a football match",
    "a photo of a toy or a box"
  ].freeze

  module_function

  # Nos testes o padrão é desligado, para os vetores sintéticos valerem como estão. FILTRO_CAMISA=0 desliga, =1 liga.
  def ativo?
    pedido = ENV["FILTRO_CAMISA"].presence
    return pedido != "0" if pedido
    !Rails.env.test?
  end

  def vetores = (@vetores ||= Classificador.vetores_texto(CAMISA + NAO_CAMISA))

  # Probabilidade de a foto ser camisa (0..1). vetor: o do CLIP original, normalizado.
  def probabilidade(vetor)
    logits = vetores.map { |t| ESCALA * t.each_with_index.sum { |x, i| x * vetor[i] } }
    topo = logits.max
    exp = logits.map { Math.exp(_1 - topo) }
    exp.first(CAMISA.size).sum / exp.sum
  end

  def camisa?(vetor) = !ativo? || probabilidade(vetor) >= MINIMO
end
