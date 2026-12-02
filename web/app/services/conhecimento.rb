# Tabelas de patrocínio por time, em Markdown (você escreve as suas; nenhuma vem no repositório):
#   conhecimento/<time>/patrocinios.md   tabela ano | patrocinador | fornecedor
module Conhecimento
  RAIZ = Classificador::RAIZ.join("conhecimento")

  module_function

  # --- patrocínios (lido da tabela Markdown; mesma forma do antigo PATROCINIOS) ---
  # { "botafogo" => { 1992 => { camisa: ["Coca-Cola"], material_esportivo: "Umbro" }, ... }, ... }
  def patrocinios
    @cache ||= {}
    Classificador.clubes.keys.to_h do |pasta|
      arq = RAIZ.join(pasta, "patrocinios.md")
      next [pasta, nil] unless arq.file?
      chave = [arq.to_s, arq.mtime.to_i]
      @cache[chave] ||= parse_patrocinios(arq.read)
      [pasta, @cache[chave]]
    end.compact
  end

  def parse_patrocinios(md)
    md.lines.filter_map do |l|
      cels = l.strip.split("|").map(&:strip)
      next unless cels.size >= 4 && cels[1].match?(/\A\d{4}\z/)
      ano, pat, forn = cels[1].to_i, cels[2], cels[3]
      camisa = case pat when "?", "" then nil when "—", "-" then [] else pat.split(",").map(&:strip).reject(&:empty?) end
      forns = forn.split("/").map(&:strip).reject(&:empty?)
      [ano, { camisa: camisa, material_esportivo: forns.size == 1 ? forns.first : forns }]
    end.to_h
  end
end
