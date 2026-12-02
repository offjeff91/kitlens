module ApplicationHelper
  def pct(x) = x.nil? ? "—" : "#{(x * 100).round(1)}%"

  # Threshold as a percentage without a trailing ".0" (0.88 -> "88%", 0.835 -> "83.5%")
  def pct_limiar(x) = "#{(x * 100).round(1).to_s.delete_suffix('.0')}%"

  # Timing label for one call ("· 0.41s"); nothing when there was no call
  def tempo_tag(segundos)
    return "" if segundos.nil?
    tag.span("· #{segundos}s", class: "tempo", title: "time for this call (includes loading the model if it was the first)")
  end

  # Row of score bars. itens: [{ rotulo:, score: }]
  def barras(itens)
    safe_join(itens.each_with_index.map do |it, i|
      tag.div(class: ["barra", ("topo-1" if i.zero?)]) do
        tag.div(class: "linha") { tag.span(it[:rotulo]) + tag.span(pct(it[:score])) } +
          tag.div(class: "trilho") { tag.i(style: "width: #{(it[:score] * 100).round(1)}%") }
      end
    end)
  end

  # Position on the similarity meter, which runs from 50% to 100% (same range as the slider on How it works)
  def posicao_medidor(x) = ((x.to_f.clamp(0.5, 1.0) - 0.5) / 0.5 * 100).round(1)

  # Similarity meter: fill = similarity to the closest reference, tick = threshold. The state is told by which
  # side of the tick the fill ends on (and by the caption, never by colour alone).
  def medidor(sim, limiar, id: nil, legenda: true)
    tick = posicao_medidor(limiar)
    resumo = "#{pct(sim)} similar to the closest reference; threshold #{pct_limiar(limiar)}; scale from 50% to 100%"
    tag.div(class: ["medidor", sim >= limiar ? "ok" : "abaixo"], id: id) do
      safe_join([
        (tag.p(class: "medidor-legenda") { tag.b(pct(sim)) + " similar to the closest reference" } if legenda),
        tag.div(class: "medidor-trilho", role: "img", "aria-label": resumo) do
          tag.div(class: "trilho") { tag.i(style: "width: #{posicao_medidor(sim)}%") } + tag.span(class: "limiar-marca", style: "left: #{tick}%")
        end,
        tag.div(class: "medidor-escala", "aria-hidden": "true") do
          tag.span("50%") + tag.span("threshold #{pct_limiar(limiar)}", class: ["limiar-rotulo", ("fim" if tick > 82)], style: "left: #{tick}%") +
            tag.span(tick > 82 ? "" : "100%")
        end
      ].compact)
    end
  end
end
