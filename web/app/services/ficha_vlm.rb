require "net/http"

# Pede a um modelo de visão+linguagem local (Ollama) uma "ficha" da camisa em JSON
# e confere patrocinador/fabricante com a lista de patrocínios.
module FichaVlm
  URL = ENV.fetch("OLLAMA_URL", "http://localhost:11434")
  MODELO = ENV.fetch("VLM_MODELO", "qwen2.5vl:7b")
  # (país não entra: é atributo do time, não da foto)
  CAMPOS = %w[time ano patrocinador fabricante cor_principal cores tipo confianca observacao].freeze

  PROMPT = <<~TXT.freeze
    You are an expert in football (soccer) jerseys.
    Look at the photo and fill this JSON. Read any text printed on the shirt (sponsor, brand, crest).
    Answer with the JSON only, no markdown, no explanation.
    {
      "time": "club or national team name, in English",
      "ano": "estimated year or range like 1995-1996; null if you cannot tell",
      "patrocinador": "main sponsor printed on the chest, or null",
      "fabricante": "kit manufacturer brand (Adidas, Umbro, Finta...), or null",
      "cor_principal": "main colour, in English",
      "cores": ["list", "of", "colours in English"],
      "tipo": "home, away, third, goalkeeper or unknown",
      "confianca": "high, medium or low",
      "observacao": "one short sentence (in English) with the clues you used"
    }
  TXT

  class Erro < StandardError; end

  module_function

  def disponivel?
    Net::HTTP.start(URI(URL).host, URI(URL).port, open_timeout: 1, read_timeout: 2) { |h| h.get("/api/version").is_a?(Net::HTTPSuccess) }
  rescue StandardError
    false
  end

  def modelo_baixado?
    resp = Net::HTTP.get(URI("#{URL}/api/tags"))
    JSON.parse(resp)["models"].to_a.any? { _1["name"].start_with?(MODELO.split(":").first) }
  rescue StandardError
    false
  end

  # Lado maior da imagem enviada à VLM. O modelo processa em resolução nativa: uma foto de 4000 px vira
  # milhares de tokens e demora muito; 896 px é suficiente para ler patrocinador e escudo.
  LADO_MAX = 896
  KEEP_ALIVE = "1h".freeze # quanto tempo o Ollama mantém o modelo na memória após a última chamada

  # Pede ao Ollama para carregar o modelo (chamada vazia). Usado no boot, para a primeira ficha não esperar.
  def aquecer
    return false unless disponivel?
    post("/api/generate", { model: MODELO, keep_alive: KEEP_ALIVE })
    true
  rescue StandardError => e
    Rails.logger.warn("VLM não aqueceu: #{e.message}")
    false
  end

  def imagem_reduzida(caminho)
    img = Vips::Image.new_from_file(caminho.to_s, access: :sequential)
    img = img.autorot
    escala = LADO_MAX.to_f / [img.width, img.height].max
    img = img.resize(escala) if escala < 1
    img.jpegsave_buffer(Q: 88)
  end

  # A tabela de patrocínios de um time, compacta, para entrar no prompt: "1992: Coca-Cola | Umbro"
  def tabela_prompt(pasta)
    lista = Conhecimento.patrocinios[pasta] or return nil
    nome = Classificador.clubes[pasta] || pasta
    linhas = lista.map do |ano, h|
      pat = h[:camisa].nil? ? "?" : (h[:camisa].empty? ? "(no sponsor)" : h[:camisa].join(", "))
      "#{ano}: #{pat} | #{Array(h[:material_esportivo]).join('/')}"
    end
    <<~TXT
      Reference table for #{nome} kits, one line per year: "year: chest sponsor(s) | kit manufacturer". "?" means unknown.
      #{linhas.join("\n")}
      To fill "ano": read the sponsor and the manufacturer printed on the shirt, then pick the year(s) in the table where BOTH match.
      If several consecutive years match, answer with the range (e.g. "1991-1992"). Do not guess a year that contradicts the table.
    TXT
  end

  # Devolve { dados: {...}, bruto: "texto", segundos: 12.3, validacao: {...} }
  # pasta_time: time apontado pelo CLIP; se tiver lista, ela entra no prompt para a VLM datar a camisa
  # ocr: textos que o OCR leu na camisa (FichaRapida); entram no prompt como pista, com o aviso de que podem ter erros
  def gerar(caminho, pasta_time: nil, ocr: nil)
    raise Erro, "Ollama is not running at #{URL}." unless disponivel?
    inicio = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    tabela = pasta_time && tabela_prompt(pasta_time)
    prompt = tabela ? "#{PROMPT}\n#{tabela}" : PROMPT
    if ocr.present?
      prompt += "\nAn OCR pass read these text fragments printed on the shirt (they may contain errors): #{ocr.map { "\"#{_1}\"" }.join(', ')}.\n"
    end
    corpo = {
      model: MODELO, stream: false, format: "json", keep_alive: KEEP_ALIVE,
      options: { temperature: 0 },
      messages: [{ role: "user", content: prompt, images: [Base64.strict_encode64(imagem_reduzida(caminho))] }]
    }
    resp = post("/api/chat", corpo)
    bruto = resp.dig("message", "content").to_s
    dados = JSON.parse(bruto) rescue {}
    dados = CAMPOS.to_h { [_1, dados[_1]] }
    { dados: dados, bruto: bruto, com_tabela: !tabela.nil?, segundos: (Process.clock_gettime(Process::CLOCK_MONOTONIC) - inicio).round(1), validacao: validar(dados) }
  rescue Errno::ECONNREFUSED, Net::OpenTimeout, Net::ReadTimeout => e
    raise Erro, "Could not reach Ollama (#{e.class.name.demodulize})."
  end

  def post(rota, corpo)
    uri = URI("#{URL}#{rota}")
    req = Net::HTTP::Post.new(uri, "Content-Type" => "application/json")
    req.body = corpo.to_json
    resp = Net::HTTP.start(uri.host, uri.port, read_timeout: 180) { |h| h.request(req) }
    raise Erro, "Ollama answered #{resp.code}: #{resp.body.to_s[0, 200]}" unless resp.is_a?(Net::HTTPSuccess)
    JSON.parse(resp.body)
  end

  # Grafias diferentes do mesmo nome, já normalizadas
  APELIDOS = { "sevenup" => "7up", "coke" => "cocacola", "petrobrasbr" => "petrobras", "lubraxpetrobras" => "lubrax" }.freeze

  # Cruza patrocinador/fabricante ditos pela VLM com PATROCINIOS: quais anos de cada time batem.
  # Se patrocinador + fabricante não casam com nada, tenta só o fabricante e marca como parcial.
  def validar(dados)
    pat = normalizar(dados["patrocinador"])
    fab = normalizar(dados["fabricante"])
    return nil if pat.nil? && fab.nil?
    tentativas = [[pat, fab, nil], [nil, fab, "fabricante"], [pat, nil, "patrocinador"]].uniq.reject { |p, f, _| p.nil? && f.nil? }
    tentativas.each do |p, f, parcial|
      por_time = anos_compativeis(p, f)
      next if por_time.empty?
      return { patrocinador: pat, fabricante: fab, parcial: parcial, anos_por_time: por_time.transform_values { faixas(_1) } }
    end
    { patrocinador: pat, fabricante: fab, parcial: nil, anos_por_time: {} }
  end

  def anos_compativeis(pat, fab)
    Conhecimento.patrocinios.transform_values do |anos|
      anos.select do |_, h|
        ok_pat = pat.nil? || Array(h[:camisa]).any? { |c| (n = normalizar(c)) && (n.include?(pat) || pat.include?(n)) }
        ok_fab = fab.nil? || Array(h[:material_esportivo]).any? { normalizar(_1) == fab }
        ok_pat && ok_fab
      end.keys
    end.reject { |_, anos| anos.empty? }
  end

  def normalizar(s)
    s = s.to_s.strip
    return nil if s.empty? || s.casecmp?("null") || s.casecmp?("none") || s.casecmp?("unknown")
    n = I18n.transliterate(s).downcase.gsub(/\(.*?\)/, "").gsub(/[^a-z0-9]/, "").presence
    n && (APELIDOS[n] || n)
  end

  # Época (no formato das pastas, "1992" ou "1995-1996") a partir do "ano" livre que a VLM escreve na ficha.
  # "1995-1996" -> "1995-1996"; "1996/97" -> "1996-1997"; "circa 1992" -> "1992"; "early 1990s" / null -> nil
  def epoca_de(ano)
    s = ano.to_s.gsub(/\b(\d{2})(\d{2})\s*[-\/]\s*(\d{2})\b/) { "#{$1}#{$2}-#{$1}#{$3}" } # 1996/97 -> 1996-1997
    anos = s.scan(/\b(19\d\d|20\d\d)\b/).flatten.map(&:to_i).uniq.sort
    return nil if anos.empty?
    anos.size == 1 || anos.first == anos.last ? anos.first.to_s : "#{anos.first}-#{anos.last}"
  end

  # [1987,1988,1989,1991] -> ["1987-1989", "1991"]
  def faixas(anos)
    anos.sort.slice_when { |a, b| b != a + 1 }.map { _1.size == 1 ? _1.first.to_s : "#{_1.first}-#{_1.last}" }
  end
end
