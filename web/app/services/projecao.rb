# Projeção linear aprendida sobre o vetor de imagem do CLIP (aprendizado métrico; experiments/projection/):
# z = normalize(x + x @ W). O CLIP continua congelado e o vetor original continua guardado (referencias.vetor) para o cache e para o texto;
# o vetor projetado (referencias.vetor_p) é só o espaço em que a vizinhança busca. W vem de config/projecao_linear.f32 (512x512 float32,
# W[i][j] linha a linha); os pesos não vêm no repositório e, sem o arquivo, a busca usa o espaço original. Retreinar: experiments/projection/treinar.py e regravar o .f32 (mais gravar_no_banco.py para os vetores).
module Projecao
  ARQUIVO = Rails.root.join(ENV.fetch("PROJECAO_ARQUIVO", "config/projecao_linear.f32"))
  DIM = 512

  module_function

  def matriz = (@matriz ||= ARQUIVO.binread.unpack("e*").freeze)
  def disponivel? = ARQUIVO.exist?

  def unitario(v)
    n = Math.sqrt(v.sum { _1 * _1 })
    n.zero? ? v.dup : v.map { _1 / n }
  end

  # vetor de 512 (qualquer escala) -> vetor projetado de 512, normalizado
  def aplicar(vetor)
    x = unitario(vetor)
    z = x.dup
    w = matriz
    x.each_with_index do |xi, i|
      next if xi.zero?
      base = i * DIM
      j = 0
      while j < DIM
        z[j] += xi * w[base + j]
        j += 1
      end
    end
    unitario(z)
  end
end
