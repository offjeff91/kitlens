require "net/http"
require "did_you_mean"

# Lê o texto impresso na camisa (RapidOCR, via ocr_rapid.py rodando como servidor local, como o recorte) e casa o
# que leu com uma lista de candidatos (a tabela de patrocínios do time). O OCR sozinho lê "IYUNDAI", "CocarCola",
# "PARI" / "MATCH"; cruzado com a tabela por distância de edição vira Hyundai, Coca-Cola, Pari Match.
# Medido em 15 fotos: 100% dos patrocinadores e 46% dos fabricantes, nenhum errado (o resto fica vazio).
module Ocr
  PORTA = 7862
  LOG = Rails.root.join("tmp/ocr.log")
  PYTHON = Classificador::PYTHON
  LIMIAR = 0.7 # similaridade mínima (1 - distância/tamanho) para aceitar um candidato; abaixo, o campo fica vazio

  module_function

  def disponivel?
    Net::HTTP.start("127.0.0.1", PORTA, open_timeout: 0.5, read_timeout: 2) { _1.get("/").is_a?(Net::HTTPSuccess) }
  rescue StandardError
    false
  end

  # caminho de uma imagem -> { textos: ["PENALTY", "Coca-Cola"], detalhes: [{texto, confianca, caixa}], segundos: } ou nil (OCR fora do ar)
  def ler(caminho)
    return nil unless disponivel?
    t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    resposta = Net::HTTP.start("127.0.0.1", PORTA, read_timeout: 30) do |http|
      http.post("/ler", File.binread(caminho), "Content-Type" => "application/octet-stream")
    end
    return nil unless resposta.is_a?(Net::HTTPSuccess)
    r = JSON.parse(resposta.body)
    { textos: Array(r["textos"]).map { _1["texto"].to_s }, detalhes: Array(r["textos"]),
      segundos: (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0).round(2) }
  rescue StandardError => e
    Rails.logger.warn("OCR falhou: #{e.message}")
    nil
  end

  # Similaridade entre um texto lido e um candidato: 1 = igual; contenção (ambos com 4+ letras) = 0,95;
  # senão 1 - distância de edição / tamanho do maior. Tudo normalizado (sem acento, caixa, pontuação).
  def similaridade(lido, cand)
    a, b = FichaVlm.normalizar(lido).to_s, FichaVlm.normalizar(cand).to_s
    return 0.0 if a.empty? || b.empty?
    return 1.0 if a == b
    return 0.95 if [a.size, b.size].min >= 4 && (a.include?(b) || b.include?(a))
    1.0 - DidYouMean::Levenshtein.distance(a, b).to_f / [a.size, b.size].max
  end

  # Melhor candidato para o que foi lido: { candidato:, similaridade:, lido: } ou nil se nada passa do limiar.
  # Marcas de duas palavras saem do OCR em duas linhas ("PARI" / "MATCH"): linhas vizinhas também são tentadas juntas.
  def casar(textos, candidatos)
    textos = Array(textos).map(&:to_s)
    juntos = textos.each_cons(2).map { _1.join(" ") }
    melhor = (textos + juntos).product(Array(candidatos)).map { |t, c| { candidato: c, similaridade: similaridade(t, c).round(2), lido: t } }
                              .max_by { _1[:similaridade] }
    melhor && melhor[:similaridade] >= LIMIAR ? melhor : nil
  end

  # Sobe o ocr_rapid.py --servir se ainda não estiver no ar (fica vivo depois que o Rails sai, como o recorte)
  def iniciar
    return :ja_rodando if disponivel?
    return :sem_python unless PYTHON.exist?
    FileUtils.mkdir_p(LOG.dirname)
    pid = Process.spawn(PYTHON.to_s, "ocr_rapid.py", "--servir", PORTA.to_s,
                        chdir: Classificador::FERRAMENTAS.to_s, out: LOG.to_s, err: [:child, :out], pgroup: true)
    Process.detach(pid)
    :iniciado
  end
end
