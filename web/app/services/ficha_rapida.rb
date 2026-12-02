# Ficha "rápida", sem VLM: patrocinador e fabricante lidos na camisa pelo OCR e casados com a tabela de patrocínios
# do time apontado pelo CLIP; o ano vem da tabela quando patrocinador + fabricante fecham em um ano (ou dois seguidos).
# Se os três campos essenciais fecham, a ficha está completa e a VLM nem é chamada (0,2 s em vez de 10–25 s);
# cor e tipo vêm do CLIP original. Senão, a VLM é chamada e o que o OCR casou prevalece sobre o que ela disser
# (o OCR cruzado com a tabela não errou nenhum patrocinador na medição; a VLM às vezes erra).
module FichaRapida
  ESSENCIAIS = %w[patrocinador fabricante ano].freeze
  CORES = { "branco" => "a mostly white football shirt", "preto" => "a mostly black football shirt", "vermelho" => "a mostly red football shirt",
            "azul" => "a mostly blue football shirt", "amarelo" => "a mostly yellow football shirt", "verde" => "a mostly green football shirt",
            "cinza" => "a mostly grey football shirt", "listrado" => "a striped football shirt" }.freeze
  TIPOS = { "home" => "a football home kit", "away" => "a football away kit", "third" => "a football third kit", "goalkeeper" => "a goalkeeper kit" }.freeze

  module_function

  # -> nil se o OCR está fora do ar ou o time não tem tabela; senão
  # { dados:, fontes: {campo => "ocr"|"tabela"|"clip"}, lacunas: [...], completa:, casamentos:, anos_possiveis:, ocr: {textos, segundos}, segundos:, validacao: }
  def gerar(caminho, pasta_time:)
    tab = pasta_time && Conhecimento.patrocinios[pasta_time]
    return nil unless tab
    leitura = Ocr.ler(caminho) or return nil
    t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    pats = tab.values.flat_map { Array(_1[:camisa]) }.uniq
    fabs = tab.values.flat_map { Array(_1[:material_esportivo]) }.uniq
    pat = Ocr.casar(leitura[:textos], pats)
    fab = Ocr.casar(leitura[:textos], fabs)
    anos = anos_possiveis(tab, pat&.dig(:candidato), fab&.dig(:candidato))
    # Patrocinador e fabricante lidos, mas nenhum ano da tabela tem os dois juntos: um deles está errado (ou a
    # tabela está incompleta). O patrocinador é a leitura mais confiável; o fabricante vira lacuna para a VLM decidir.
    conflito = pat && fab && anos.empty?
    if conflito
      fab = nil
      anos = anos_possiveis(tab, pat[:candidato], nil)
    end
    fontes = { "time" => "clip" }
    fontes["patrocinador"] = "ocr" if pat
    fontes["fabricante"] = "ocr" if fab

    ano = ano_de(anos)
    fontes["ano"] = "tabela" if ano

    dados = FichaVlm::CAMPOS.to_h { [_1, nil] }.merge(
      "time" => Classificador.clubes[pasta_time],
      "patrocinador" => pat&.dig(:candidato), "fabricante" => fab&.dig(:candidato), "ano" => ano
    )
    lacunas = ESSENCIAIS.select { dados[_1].nil? }

    # Cor e tipo pelo CLIP sempre (mesmo com lacuna nos essenciais: no modo sem VLM é o que o usuário recebe)
    cor, tipo = cor_e_tipo(caminho)
    dados.merge!("cor_principal" => cor, "tipo" => tipo, "cores" => [cor].compact)
    fontes["cor_principal"] = fontes["cores"] = "clip" if cor
    fontes["tipo"] = "clip" if tipo
    if lacunas.empty?
      dados.merge!("confianca" => fab && [pat, fab].all? { _1[:similaridade] >= 0.85 } ? "high" : "medium",
                   "observacao" => "Ficha rápida: OCR leu #{leitura[:textos].map { "“#{_1}”" }.join(', ')}; ano pela tabela de patrocínios.")
      fontes["confianca"] = "ocr"
    end

    { dados: dados, fontes: fontes, lacunas: lacunas, completa: lacunas.empty?, conflito: conflito || false,
      casamentos: { "patrocinador" => pat, "fabricante" => fab }, anos_possiveis: anos,
      ocr: leitura.slice(:textos, :segundos), com_tabela: true,
      segundos: (leitura[:segundos] + Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0).round(2),
      validacao: FichaVlm.validar(dados) }
  end

  # Junta a ficha da VLM com a rápida: o que o OCR casou prevalece; o resto fica como a VLM disse.
  def mesclar(vlm, rapida)
    fontes = FichaVlm::CAMPOS.to_h { [_1, "vlm"] }
    return vlm.merge(fontes: fontes) unless rapida
    dados = vlm[:dados].dup
    %w[patrocinador fabricante].each do |campo|
      next unless rapida[:casamentos][campo]
      dados[campo] = rapida[:dados][campo]
      fontes[campo] = "ocr"
    end
    if FichaVlm.epoca_de(dados["ano"]).nil? && rapida[:dados]["ano"]
      dados["ano"] = rapida[:dados]["ano"]
      fontes["ano"] = "tabela"
    end
    vlm.merge(dados: dados, fontes: fontes, ocr: rapida[:ocr], lacunas: rapida[:lacunas], casamentos: rapida[:casamentos],
              anos_possiveis: rapida[:anos_possiveis], conflito: rapida[:conflito], validacao: FichaVlm.validar(dados))
  end

  # Anos da tabela em que o patrocinador bate (e o fabricante também, quando informado). Um ano com patrocinador
  # "?" (desconhecido) conta quando o fabricante bate: a tabela não sabe quem patrocinava, não diz que não era esse.
  # (Sem fabricante, "?" não conta, senão todo ano desconhecido casaria com qualquer patrocinador.)
  def anos_possiveis(tab, pat, fab)
    return [] unless pat
    p, f = FichaVlm.normalizar(pat), fab && FichaVlm.normalizar(fab)
    tab.select do |_, h|
      ok_fab = f.nil? || Array(h[:material_esportivo]).any? { FichaVlm.normalizar(_1) == f }
      ok_pat = Array(h[:camisa]).any? { |c| (n = FichaVlm.normalizar(c)) && (n.include?(p) || p.include?(n)) }
      ok_pat ||= h[:camisa].nil? && !f.nil?
      ok_pat && ok_fab
    end.keys.sort
  end

  # Um ano ("1990") ou uma faixa de até três seguidos ("2023-2025"); mais que isso é ambíguo e fica para a VLM
  MAX_FAIXA = 3
  def ano_de(anos)
    return nil if anos.empty? || anos.size > MAX_FAIXA
    return anos.first.to_s if anos.size == 1
    anos.last - anos.first == anos.size - 1 ? "#{anos.first}-#{anos.last}" : nil
  end

  # Cor principal e tipo pelo CLIP original, por frases (75% e 81% na medição)
  def cor_e_tipo(caminho)
    r = Classificador.prever_livre(caminho, CORES.values + TIPOS.values)[:base] or return [nil, nil]
    melhor = ->(mapa) { mapa.key(r.select { |x| mapa.value?(x[:frase]) }.max_by { _1[:score] }&.dig(:frase)) }
    [melhor.call(CORES), melhor.call(TIPOS)]
  rescue StandardError => e
    Rails.logger.warn("cor/tipo pelo CLIP falhou: #{e.message}")
    [nil, nil]
  end
end
