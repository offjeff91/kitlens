require "net/http"

# Recorte da camisa (tira o fundo e corta na caixa da camisa) via recortar.py, que fica rodando como um pequeno
# servidor HTTP local com o modelo U²-Net carregado (carregar a cada foto custaria ~4 s; quente, ~0,4 s).
# O servidor é disparado pelo app ao subir (config/initializers/modelos.rb). Sem ele, a foto segue inteira.
module Recorte
  PORTA = 7861
  LOG = Rails.root.join("tmp/recorte.log")
  PYTHON = Classificador::PYTHON

  module_function

  def disponivel?
    Net::HTTP.start("127.0.0.1", PORTA, open_timeout: 0.5, read_timeout: 2) { _1.get("/").is_a?(Net::HTTPSuccess) }
  rescue StandardError
    false
  end

  # bytes de uma imagem -> [bytes JPEG da camisa recortada, info] ou [nil, { erro: }]
  def aplicar(bytes)
    return [nil, { erro: "background removal server is not running" }] unless disponivel?
    t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    resposta = Net::HTTP.start("127.0.0.1", PORTA, read_timeout: 60) do |http|
      http.post("/recortar", bytes, "Content-Type" => "application/octet-stream")
    end
    return [nil, { erro: "background removal failed: #{resposta.body.to_s[0, 120]}" }] unless resposta.is_a?(Net::HTTPSuccess)
    info = JSON.parse(resposta["X-Recorte"].to_s) rescue {}
    [resposta.body, info.merge("total_segundos" => (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0).round(2))]
  rescue StandardError => e
    [nil, { erro: "background removal failed (#{e.class.name.demodulize})" }]
  end

  # Sobe o recortar.py --servir se ainda não estiver no ar (fica vivo depois que o Rails sai, como o Ollama)
  def iniciar
    return :ja_rodando if disponivel?
    return :sem_python unless PYTHON.exist?
    FileUtils.mkdir_p(LOG.dirname)
    pid = Process.spawn(PYTHON.to_s, "recortar.py", "--servir", PORTA.to_s,
                        chdir: Classificador::FERRAMENTAS.to_s, out: LOG.to_s, err: [:child, :out], pgroup: true)
    Process.detach(pid)
    :iniciado
  end
end
