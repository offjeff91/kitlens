module ApplicationHelper
  def pct(x) = x.nil? ? "—" : "#{(x * 100).round(1)}%"

  # Etiqueta de tempo de uma chamada ("· 0.41s"); nada quando não houve chamada
  def tempo_tag(segundos)
    return "" if segundos.nil?
    tag.span("· #{segundos}s", class: "tempo", title: "tempo desta chamada (inclui carregar o modelo se foi a primeira)")
  end

  # Linha de barras de probabilidade. itens: [{ rotulo:, score: }]
  def barras(itens)
    safe_join(itens.each_with_index.map do |it, i|
      tag.div(class: ["barra", ("topo-1" if i.zero?)]) do
        tag.div(class: "linha") { tag.span(it[:rotulo]) + tag.span(pct(it[:score])) } +
          tag.div(class: "trilho") { tag.i(style: "width: #{(it[:score] * 100).round(1)}%") }
      end
    end)
  end

  # Curva de perda (erro por época) em SVG inline
end
