# Variante amostrada de avaliar_vizinhos.rb: com a coleção em ~60 mil fotos, o leave-one-out em Ruby puro
# (compara cada foto com todas as outras) é O(n²) e fica inviável na base inteira. Pega até AMOSTRA fotos por
# clube (amostra estratificada, seed fixa para reprodutibilidade) e roda a mesma avaliação nesse subconjunto.
#   AMOSTRA=6 bin/rails runner script/avaliar_vizinhos_amostra.rb   (~25-35 min com 60 mil fotos; use background)
# Também mostra o acerto por volume total de fotos do clube.
DUPLICATA = 0.97
AMOSTRA = (ENV["AMOSTRA"] || 10).to_i
Banco.preparar!
Vizinhos.sincronizar!

rng = Random.new(42)
fotos = Classificador.fotos.flat_map do |pasta, lista|
  lista.filter_map do |rel|
    arquivo = "#{pasta}/#{rel}"
    img = Vizinhos.imagem_de(arquivo) or next
    time, epoca = Vizinhos.rotulo_de(arquivo)
    { arquivo: arquivo, time: time, epoca: epoca, img: img }
  end
end
abort "nenhuma foto em #{Classificador::CAMISAS}" if fotos.empty?
total_por_time = fotos.group_by { _1[:time] }.transform_values(&:size)
fotos = fotos.group_by { _1[:time] }.flat_map { |_, l| l.shuffle(random: rng).first(AMOSTRA) }
puts "amostra: até #{AMOSTRA} fotos por time"
puts "#{fotos.size} fotos, #{fotos.map { _1[:time] }.uniq.size} times"
fotos.group_by { _1[:time] }.each { |t, l| puts "  #{t}: #{l.size} fotos, épocas: #{l.filter_map { _1[:epoca] }.tally.sort.map { |e, n| "#{e}(#{n})" }.join(' ')}" }

def prod(a, b)
  s = 0.0
  i = 0
  n = a.size
  while i < n
    s += a[i] * b[i]
    i += 1
  end
  s
end

original = Banco.exec("SELECT arquivo, vetor::text AS v FROM referencias WHERE versao = $1", [Vizinhos::VERSAO]).to_h { [_1["arquivo"], JSON.parse(_1["v"])] }

def avaliar(nome, fotos, vetores, sem_duplicata: false, por_time: false)
  linhas = fotos.select { vetores[_1[:arquivo]] }
  t1 = t3 = ep_ok = ep_n = 0
  acerto = Hash.new { |h, k| h[k] = [0, 0] }
  linhas.each do |f|
    v = vetores[f[:arquivo]]
    vizinhos = ->(so_time) do
      linhas.filter_map do |o|
        next if o[:arquivo] == f[:arquivo] || (so_time && o[:time] != f[:time])
        sim = prod(v, vetores[o[:arquivo]])
        next if sem_duplicata && sim >= DUPLICATA
        { arquivo: o[:arquivo], time: o[:time], epoca: o[:epoca], sim: sim }
      end.max_by(Vizinhos::K) { _1[:sim] }&.sort_by { -_1[:sim] }
    end
    viz = vizinhos.(false)
    next if viz.blank?
    rank = Vizinhos.votar(viz, :time).map { _1[:time] }
    t1 += 1 if rank.first == f[:time]
    t3 += 1 if rank.first(3).include?(f[:time])
    acerto[f[:time]][0] += 1 if rank.first == f[:time]
    acerto[f[:time]][1] += 1
    next unless f[:epoca] # época: só entre as fotos do time verdadeiro, como o app faz depois de decidir o time
    r = Vizinhos.votar(vizinhos.(true) || [], :epoca)
    next if r.blank?
    ep_n += 1
    ep_ok += 1 if r.first[:epoca] == f[:epoca]
  end
  n = acerto.values.sum { _1[1] }
  pct = ->(a, b) { b.zero? ? "—" : format("%.1f%%", 100.0 * a / b) }
  puts format("  %-40s time top1 %6s  top3 %6s  época %6s (n=%d)", nome, pct.(t1, n), pct.(t3, n), pct.(ep_ok, ep_n), ep_n)
  acerto.sort.each { |t, (a, b)| puts format("      %-14s %s (%d/%d)", t, pct.(a, b), a, b) } if por_time
end

puts "\n== Vizinhos (k=#{Vizinhos::K}, leave-one-out) =="
avaliar("CLIP original (o que o app usa)", fotos, original, por_time: true)
avaliar("CLIP original, sem duplicatas", fotos, original, sem_duplicata: true, por_time: true)

puts "\n== Acerto por volume de fotos do clube (total na coleção, antes da amostra) =="
BALDES = [[1, 3], [4, 7], [8, 15], [16, nil]]
balde_de = ->(n) { BALDES.find { |min, max| n >= min && (max.nil? || n <= max) } }
linhas = fotos.select { original[_1[:arquivo]] }
acerto_balde = Hash.new { |h, k| h[k] = [0, 0] }
linhas.each do |f|
  v = original[f[:arquivo]]
  viz = linhas.filter_map do |o|
    next if o[:arquivo] == f[:arquivo]
    { arquivo: o[:arquivo], time: o[:time], sim: prod(v, original[o[:arquivo]]) }
  end.max_by(Vizinhos::K) { _1[:sim] }&.sort_by { -_1[:sim] }
  next if viz.blank?
  rank = Vizinhos.votar(viz, :time).map { _1[:time] }
  b = balde_de.(total_por_time[f[:time]])
  acerto_balde[b][0] += 1 if rank.first == f[:time]
  acerto_balde[b][1] += 1
end
pct = ->(a, b) { b.zero? ? "—" : format("%.1f%%", 100.0 * a / b) }
BALDES.each do |b|
  a, n = acerto_balde[b]
  rotulo = b[1] ? "#{b[0]}-#{b[1]} fotos" : "#{b[0]}+ fotos"
  puts format("  %-14s time top1 %6s (n=%d)", rotulo, pct.(a, n), n)
end

puts "\n== Limiar de \"não reconhecido\" (CLIP original, similaridade do vizinho mais próximo) =="
dentro = []
fora = []
fotos.each do |f|
  v = original[f[:arquivo]] or next
  outros = fotos.reject { _1[:arquivo] == f[:arquivo] }.filter_map { |o| original[o[:arquivo]] && [o, prod(v, original[o[:arquivo]])] }
  mesmo = outros.select { |o, _| o[:time] == f[:time] }.map(&:last).max
  de_fora = outros.reject { |o, _| o[:time] == f[:time] }.map(&:last).max
  dentro << mesmo if mesmo
  fora << de_fora if de_fora
end
resumo = ->(nome, a) { s = a.sort; puts format("  %-38s mín %.3f  p10 %.3f  mediana %.3f  p90 %.3f  máx %.3f", nome, s.first, s[(s.size * 0.1).floor], s[s.size / 2], s[(s.size * 0.9).floor], s.last) }
resumo.("vizinho do MESMO time (deve ser alto)", dentro)
resumo.("melhor de OUTRO time (deve ser baixo)", fora)
puts "  limiar -> reconhece conhecidos / rejeita desconhecidos (média = acerto balanceado)"
(70..96).step(2).map { _1 / 100.0 }.each do |l|
  a = 100.0 * dentro.count { _1 >= l } / dentro.size
  b = 100.0 * fora.count { _1 < l } / fora.size
  puts format("    %.2f  %5.1f%% / %5.1f%%   média %5.1f%%%s", l, a, b, (a + b) / 2, l == Vizinhos::LIMIAR_CONHECIDO ? "   <- LIMIAR_CONHECIDO" : "")
end

puts "\n== Catálogo: o nome do time certo entre os candidatos pela imagem (#{Catalogo.total} clubes, só como sugestão) =="
nomes = Classificador.clubes
acertos = Hash.new { |h, k| h[k] = [0, 0, 0] }
fotos.each do |f|
  v = original[f[:arquivo]] or next
  cands = Catalogo.candidatos(v, k: 10).map { _1[:nome].downcase }
  chave = I18n.transliterate(nomes[f[:time]].to_s.downcase)
  pos = cands.index { |n| I18n.transliterate(n).include?(chave) || chave.include?(I18n.transliterate(n.split.first(2).join(" "))) && n.split.first(2).join(" ").size > 6 }
  acertos[f[:time]][0] += 1 if pos == 0
  acertos[f[:time]][1] += 1 if pos
  acertos[f[:time]][2] += 1
end
acertos.sort.each { |t, (a, b, n)| puts format("  %-12s nome no top1 %d/%d, no top10 %d/%d", t, a, n, b, n) }

amostra = fotos.first(20).filter_map { original[_1[:arquivo]] }
t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
amostra.each { Vizinhos.buscar(_1) }
t1 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
amostra.each { Catalogo.candidatos(_1) }
t2 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
puts format("\nbusca no Postgres: %.1f ms nas %d referências, %.1f ms no catálogo de %d clubes", 1000 * (t1 - t0) / amostra.size, Vizinhos.total, 1000 * (t2 - t1) / amostra.size, Catalogo.total)
