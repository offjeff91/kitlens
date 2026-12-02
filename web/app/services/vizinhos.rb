# Identificação por vizinhança, sem lista fixa de times: compara o vetor de imagem do CLIP ORIGINAL com o das fotos que
# você já rotulou (tabela referencias, Postgres + pgvector, índice HNSW) e vota pelos vizinhos mais próximos.
#   - custo: uma passada na imagem + uma busca (~7 ms com 100 mil referências), com 4 ou 4000 times
#   - time novo = fotos novas na coleção; não há retreino para ele aparecer
#   - foto longe de tudo (similaridade < LIMIAR_CONHECIDO) NÃO recebe time: vem como "não reconhecida", com candidatos
#     do catálogo (Catalogo, pelo nome) para você escolher e, ao confirmar, a foto vira referência do time
#   - época = segunda busca, só entre as referências do time decidido (não precisa de modelo por time)
# Por que o CLIP original e não o ajustado: o ajuste fino com poucos times destrói o que o CLIP sabe de camisas em geral
# (a camisa do Independiente, que o original põe em 14º entre 3907 nomes, caiu para 310º no ajustado). O original também
# nunca muda, então os vetores guardados não ficam velhos depois de um treino (VERSAO fixa em 0).
# As referências são as fotos de camisas/<time>/[<época>/] (a versão recortada, quando existe, como no treino).
module Vizinhos
  K = 10
  VERSAO = ENV.fetch("CLIP_VERSAO", 0).to_i # 0 = CLIP B/32 original; 16 = B/16 (Classificador.vetor_imagem)
  # Peso de cada vizinho no voto: exp((sim - melhor) / TEMPERATURA). Menor = manda quem está mais perto.
  TEMPERATURA = ENV.fetch("VIZINHOS_TEMPERATURA", 0.03).to_f # B/16: 0,015
  # Abaixo disso o vizinho mais próximo não é considerado do mesmo time. Calibrado com script/avaliar_vizinhos.rb.
  LIMIAR_CONHECIDO = 0.88
  # No espaço projetado as similaridades são mais baixas (mediana do melhor vizinho 0,835 contra 0,880): 0,835 deixa a mesma fração de
  # "não reconheci" que 0,88 no original, e o que passa acerta bem mais.
  LIMIAR_PROJETADO = ENV.fetch("LIMIAR_PROJETADO", 0.835).to_f # B/16: 0,86
  ESPACOS = %i[original projetado].freeze

  module_function

  # Espaço em que a identificação (classificar, época na tela Testar) busca: o projetado, se a matriz existe. VIZINHOS_ESPACO força um
  # (original|projetado). Nos testes o padrão é o original, para os vetores sintéticos dos testes valerem como estão.
  def espaco
    pedido = ENV["VIZINHOS_ESPACO"].presence&.to_sym
    return pedido if ESPACOS.include?(pedido)
    Rails.env.test? || !Projecao.disponivel? ? :original : :projetado
  end

  def limiar(esp = espaco) = esp == :projetado ? LIMIAR_PROJETADO : LIMIAR_CONHECIDO

  # Vizinhos mais próximos: [{ arquivo:, time:, epoca:, sim: }] por similaridade decrescente. time: restringe a um time.
  # vista: nil procura em todas as vistas (o comportamento de sempre); "frente", "costas"... procura só nessa vista.
  # vetor é sempre o do CLIP original; espaco: :projetado projeta a consulta e busca em vetor_p (fotos ainda sem vetor_p ficam de fora).
  # O padrão é :original: quem deduplica (0,97) e os scripts de alimentação continuam no espaço de sempre.
  def buscar(vetor, versao = VERSAO, k: K, time: nil, vista: nil, espaco: :original)
    projetado = espaco == :projetado
    coluna = projetado ? "vetor_p" : "vetor"
    params = [Banco.vetor_sql(projetado ? Projecao.aplicar(vetor) : vetor), versao]
    filtro = +""
    filtro << " AND vetor_p IS NOT NULL" if projetado
    filtro << (params << time; " AND time = $#{params.size}") if time
    filtro << (params << vista; " AND vista = $#{params.size}") if vista
    linhas = Banco.transacao do
      # com filtro, o HNSW sem varredura iterativa devolve poucas linhas (filtra depois de achar 40 candidatos)
      Banco.exec("SET LOCAL hnsw.iterative_scan = relaxed_order")
      Banco.exec("SELECT arquivo, time, epoca, vista, produto_id, 1 - (#{coluna} <=> $1) AS sim FROM referencias WHERE versao = $2#{filtro} " \
                 "ORDER BY #{coluna} <=> $1 LIMIT #{Integer(k)}", params)
    end
    linhas.map { { arquivo: _1["arquivo"], time: _1["time"], epoca: _1["epoca"], vista: _1["vista"], produto_id: _1["produto_id"], sim: _1["sim"].to_f } }.sort_by { -_1[:sim] }
  end

  # Voto ponderado por chave (:time ou :epoca): [{ chave => valor, score:, melhor_similaridade:, vizinhos: }]
  # score soma 1: é a divisão do voto entre os vizinhos, NÃO a confiança (a confiança é a similaridade do mais próximo).
  def votar(vizinhos, chave)
    validos = vizinhos.select { _1[chave] }
    return [] if validos.empty?
    topo = validos.map { _1[:sim] }.max
    pesos = Hash.new(0.0)
    melhor = Hash.new(-1.0)
    contagem = Hash.new(0)
    validos.each do |v|
      valor = v[chave]
      pesos[valor] += Math.exp((v[:sim] - topo) / TEMPERATURA)
      melhor[valor] = [melhor[valor], v[:sim]].max
      contagem[valor] += 1
    end
    total = pesos.values.sum
    pesos.map { |valor, p| { chave => valor, score: p / total, melhor_similaridade: melhor[valor], vizinhos: contagem[valor] } }
         .sort_by { -_1[:score] }
  end

  # Identifica o time de uma foto (caminho). Sempre devolve um Hash:
  #   camisa:          false se o FiltroCamisa achou que a foto não é camisa de futebol (aí não há busca: ranking e vizinhos vazios)
  #   reconhecido:     true se o vizinho mais próximo passa de LIMIAR_CONHECIDO (e então ranking.first é o time)
  #   ranking:         [{ pasta:, nome:, score:, melhor_similaridade:, vizinhos: }] pelos vizinhos (vazio sem referências)
  #   candidatos:      clubes do catálogo cujo NOME mais se parece com a foto (só sugestão: o CLIP lê nomes mal)
  #   melhor_similaridade, vizinhos (5 mais próximos), segundos, vetor, versao
  def classificar(caminho, k: K)
    t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    vetor, _modelo, versao = Classificador.vetor_imagem(caminho)
    segundos = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0).round(2)
    unless FiltroCamisa.camisa?(vetor)
      return { reconhecido: false, camisa: false, camisa_prob: FiltroCamisa.probabilidade(vetor).round(3), ranking: [], melhor_similaridade: nil,
               vizinhos: [], candidatos: [], segundos: segundos, vetor: vetor, versao: versao }
    end
    vizinhos = buscar(vetor, versao, k: k, espaco: espaco)
    sincronizar_depois if vizinhos.empty? && total.zero? # coleção ainda não indexada (primeira subida)
    ranking = votar(vizinhos, :time).map { _1.merge(pasta: _1[:time], nome: Classificador.clubes[_1[:time]] || _1[:time]) }
    melhor = vizinhos.first&.dig(:sim)
    { reconhecido: !melhor.nil? && melhor >= limiar, camisa: true, ranking: ranking, melhor_similaridade: melhor,
      vizinhos: vizinhos.first(5), candidatos: Catalogo.candidatos(vetor), segundos: segundos, vetor: vetor, versao: versao }
  end

  # Época dentro do time já decidido: [{ epoca:, score:, ... }] ou nil se o time não tem referência com época
  # Busca no mesmo espaço da identificação (projetado: +1,5 pt de acerto de época no benchmark, n=5.847).
  def epoca(vetor, versao, time, k: K, espaco: nil)
    ranking = votar(buscar(vetor, versao, k: k, time: time, espaco: espaco || self.espaco), :epoca)
    ranking.presence
  end

  def total = Banco.exec("SELECT count(*) FROM referencias").getvalue(0, 0).to_i

  # [time, época] pelo caminho relativo a camisas/ ("botafogo/1992/app-ab.jpg" -> ["botafogo", "1992"]). nil se o
  # time não está em clubes.json (a coleção).
  def rotulo_de(arquivo)
    partes = arquivo.to_s.split("/")
    return nil unless partes.size >= 2 && Classificador.clubes.key?(partes[0])
    [partes[0], (partes[1].match?(Classificador::ERA) && partes.size >= 3) ? partes[1] : nil]
  end

  # A imagem que vira vetor: a camisa recortada (a que o treino usa), senão a original
  def imagem_de(arquivo)
    rec = Classificador::RECORTADAS.join(arquivo)
    return rec if rec.file?
    orig = Classificador::CAMISAS.join(arquivo)
    orig.file? ? orig : nil
  end

  # Grava (ou atualiza) uma referência com o vetor já calculado
  def gravar(arquivo:, sha:, time:, epoca:, vetor:, versao: VERSAO, vista: nil, confianca_vista: nil, produto_id: nil)
    proj = Projecao.disponivel? && versao == VERSAO ? Banco.vetor_sql(Projecao.aplicar(vetor)) : nil # o vetor projetado acompanha o original
    Banco.exec(<<~SQL, [arquivo, sha, time, epoca, Banco.vetor_sql(vetor), versao, vista, confianca_vista, produto_id, proj])
      INSERT INTO referencias (arquivo, sha, time, epoca, vetor, versao, vista, confianca_vista, produto_id, vetor_p) VALUES ($1, $2, $3, $4, $5, $6, COALESCE($7, 'frente'), $8, $9, $10)
      ON CONFLICT (arquivo) DO UPDATE SET sha = $2, time = $3, epoca = $4, vetor = $5, versao = $6, vista = COALESCE($7, referencias.vista),
                                          confianca_vista = COALESCE($8, referencias.confianca_vista),
                                          produto_id = COALESCE($9, referencias.produto_id), vetor_p = $10, atualizado = now()
    SQL
  end

  # Preenche vetor_p de quem ainda não tem (fotos gravadas por processos antigos). Para o volume inicial use
  # experiments/projection/gravar_no_banco.py (numpy, minutos); aqui é Ruby (~30 ms por foto). Devolve quantas preencheu.
  def completar_projecao!(lote: 500)
    feitas = 0
    loop do
      linhas = Banco.exec("SELECT arquivo, vetor::text AS v FROM referencias WHERE vetor_p IS NULL AND versao = $1 LIMIT #{Integer(lote)}", [VERSAO]).to_a
      break if linhas.empty?
      Banco.transacao do
        linhas.each { |l| Banco.exec("UPDATE referencias SET vetor_p = $2 WHERE arquivo = $1", [l["arquivo"], Banco.vetor_sql(Projecao.aplicar(JSON.parse(l["v"])))]) }
      end
      feitas += linhas.size
    end
    feitas
  end

  # Indexa uma foto da coleção (caminho relativo a camisas/). Só calcula o vetor se a imagem mudou (ou era de outro
  # modelo). Devolve :novo, :atualizado (re-embutida), :rotulo (só mudou de pasta), :igual ou :pulado (sem imagem/time)
  def indexar(arquivo)
    time, epoca = rotulo_de(arquivo)
    img = time && imagem_de(arquivo)
    return :pulado unless img
    sha = Digest::SHA256.file(img).hexdigest[0, 16]
    atual = Banco.exec("SELECT sha, versao, time, epoca FROM referencias WHERE arquivo = $1", [arquivo]).first
    if atual && atual["sha"] == sha && atual["versao"].to_i == VERSAO
      return :igual if atual["time"] == time && atual["epoca"] == epoca
      Banco.exec("UPDATE referencias SET time = $2, epoca = $3, atualizado = now() WHERE arquivo = $1", [arquivo, time, epoca])
      return :rotulo
    end
    vetor, _modelo, versao = Classificador.vetor_imagem(img)
    origem = (JSON.parse(Classificador::CAMISAS.join(arquivo.sub(/\.jpg\z/, ".origem.json")).read) rescue {})
    gravar(arquivo: arquivo, sha: sha, time: time, epoca: epoca, vetor: vetor, versao: versao,
           vista: origem["vista"], confianca_vista: origem["confianca_vista"], produto_id: origem["produto_id"])
    atual ? :atualizado : :novo
  rescue Banco::Indisponivel
    raise
  rescue StandardError => e # uma imagem ruim não pode derrubar a sincronização das outras
    Rails.logger.warn("referência #{arquivo} ignorada: #{e.message.lines.first&.strip}")
    :pulado
  end

  # Põe a tabela em dia com a pasta camisas/: indexa o que é novo, re-embute o que veio de outro modelo, tira o que
  # sumiu. Idempotente; uma só roda por vez (outra chamada simultânea devolve nil).
  # { novo:, atualizado:, rotulo:, igual:, pulado:, removidas:, total: }
  def sincronizar!
    return nil unless (@sync ||= Mutex.new).try_lock
    begin
      arquivos = Classificador.fotos.flat_map { |pasta, lista| lista.map { "#{pasta}/#{_1}" } }
      contagem = Hash.new(0)
      arquivos.each { contagem[indexar(_1)] += 1 }
      removidas = Banco.exec("DELETE FROM referencias WHERE NOT (arquivo = ANY($1::text[]))", [PG::TextEncoder::Array.new.encode(arquivos)]).cmd_tuples
      contagem.merge(removidas: removidas, total: total)
    ensure
      @sync.unlock
    end
  end

  # Para o app: não trava a requisição (a suíte de testes chama sincronizar! direto)
  def sincronizar_depois
    return if Rails.env.test?
    Thread.new do
      r = sincronizar!
      Rails.logger.info("referências sincronizadas: #{r.inspect}") if r
    rescue StandardError => e
      Rails.logger.warn("sincronizar referências falhou: #{e.message}")
    end
  end
end
