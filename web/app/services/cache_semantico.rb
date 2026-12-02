# Cache semântico dos resultados da análise (ficha), no Postgres com pgvector (tabela cache_fotos).
#
# Cada foto analisada vira uma linha com o vetor de imagem do CLIP original (aparência da camisa), o time/época
# apontados, a ficha e uma miniatura. Numa foto nova, procura-se a linha mais parecida
# pelo índice HNSW (cosseno):
#   - similaridade >= LIMIAR e mesmo time  -> reaproveita (~0,1 s em vez de ~9 s)
#   - caso contrário                        -> gera e guarda
# Medido: mesma camisa em fotos diferentes 82–88%; mesmo time em outra época ~85%; outro time 40–50%. A "epoca" guardada
# é o ano que a própria ficha deu. Antes era um indice.json reescrito inteiro a cada mudança (trocado
# porque dava 5 s por busca e 1,8 GB de RAM em 100 mil fotos, contra 7 ms e nada no Postgres).
#
# As entradas saem daqui como Hash com chaves em string (como saíam do JSON), sem a miniatura.
module CacheSemantico
  # 0.92: a titular listrada e a reserva branca do Botafogo 1992 ficaram a 87,8% uma da outra (o vetor codifica o time,
  # não o uniforme), então o cache só reaproveita fotos quase idênticas. Abaixar o limiar troca segurança por velocidade.
  LIMIAR = 0.92
  COLUNAS = "id, vetor::text AS vetor, versao, time, epoca, ficha::text AS ficha, criado".freeze
  ID = /\A[0-9a-f]{16}\z/

  module_function

  # Vetor da foto, com o tempo gasto, o nome do modelo e a versão (os vetores mudam quando o CLIP é retreinado)
  def vetor(caminho)
    t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    v, modelo, versao = Classificador.vetor_imagem(caminho)
    [v, (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0).round(2), modelo, versao]
  end

  def id_de(caminho) = Digest::SHA256.file(caminho).hexdigest[0, 16]

  def por_id(id)
    return nil unless id.to_s.match?(ID)
    linha(Banco.exec("SELECT #{COLUNAS} FROM cache_fotos WHERE id = $1", [id]).first)
  end

  # Todas as entradas, da mais antiga para a mais nova (sem miniatura). Para scripts e testes; o app usa por_id/mais_proxima.
  def entradas = Banco.exec("SELECT #{COLUNAS} FROM cache_fotos ORDER BY criado, id").map { linha(_1) }

  def total = Banco.exec("SELECT count(*) FROM cache_fotos").getvalue(0, 0).to_i

  # Se a versão do modelo de vetores muda (ex.: veio de antes de o app usar só o CLIP original), os vetores mudam. Em vez de descartar o cache (e as correções feitas
  # nele), as linhas de versões antigas são re-embutidas a partir das miniaturas guardadas (~0,1 s cada).
  def reembutir(versao)
    # Só os ids de uma vez; cada miniatura é lida na sua hora (milhares de JPEGs de uma vez pesariam na memória)
    ids = Banco.exec("SELECT id FROM cache_fotos WHERE versao <> $1 ORDER BY criado, id", [versao]).map { |r| r["id"] }
    ids.each do |id|
      bytes = miniatura(id) or next
      v = Tempfile.create(["mini", ".jpg"]) do |f|
        f.binmode; f.write(bytes); f.flush
        Classificador.vetor_imagem(f.path).first
      end
      Banco.exec("UPDATE cache_fotos SET vetor = $1, versao = $2, atualizado = now() WHERE id = $3", [Banco.vetor_sql(v), versao, id])
    end
  end

  # Entrada mais parecida (índice HNSW, cosseno). { entrada:, similaridade: } ou nil
  def mais_proxima(vetor_novo, versao)
    reembutir(versao)
    q = Banco.vetor_sql(vetor_novo)
    r = Banco.exec("SELECT #{COLUNAS}, 1 - (vetor <=> $1) AS sim FROM cache_fotos WHERE versao = $2 ORDER BY vetor <=> $1 LIMIT 1", [q, versao]).first
    r && { entrada: linha(r), similaridade: r["sim"].to_f.round(4) }
  end

  # Reaproveita só se parece o bastante E o CLIP apontou o mesmo time (e época, quando ambos têm)
  def reaproveitavel?(prox, time, epoca)
    return false unless prox && prox[:similaridade] >= LIMIAR
    e = prox[:entrada]
    e["time"] == time && (epoca.nil? || e["epoca"].nil? || e["epoca"] == epoca)
  end

  def guardar(caminho, vetor_novo, versao, time:, epoca:, ficha:)
    id = id_de(caminho)
    img = Vips::Image.new_from_file(caminho.to_s, access: :sequential).autorot
    img = img.resize(512.0 / [img.width, img.height].max) if [img.width, img.height].max > 512
    mini = img.jpegsave_buffer(Q: 85)
    # chaves sempre em string: a entrada é usada no mesmo processo (ficha vem com símbolos) e relida do banco (strings)
    ficha = ficha.deep_stringify_keys
    Banco.transacao do
      # A mesma foto já passou por aqui e foi corrigida pelo usuário: a correção vale mais que a leitura nova
      antiga = linha(Banco.exec("SELECT #{COLUNAS} FROM cache_fotos WHERE id = $1 FOR UPDATE", [id]).first)
      if antiga&.dig("ficha", "corrigida")
        time, epoca = antiga["time"], antiga["epoca"]
        ficha["dados"] = (ficha["dados"] || {}).merge(antiga["ficha"]["dados"] || {})
        ficha["corrigida"] = true
      end
      Banco.exec(<<~SQL, [id, Banco.vetor_sql(vetor_novo), versao, time, epoca, JSON.generate(ficha), Banco.conexao.escape_bytea(mini)])
        INSERT INTO cache_fotos (id, vetor, versao, time, epoca, ficha, miniatura)
        VALUES ($1, $2, $3, $4, $5, $6, $7)
        ON CONFLICT (id) DO UPDATE SET vetor = EXCLUDED.vetor, versao = EXCLUDED.versao, time = EXCLUDED.time, epoca = EXCLUDED.epoca,
          ficha = EXCLUDED.ficha, miniatura = EXCLUDED.miniatura, atualizado = now()
      SQL
    end
    por_id(id)
  end

  # Correção feita pelo usuário: time/época e campos da ficha. nil se o id não existe.
  def corrigir(id, time:, epoca:, dados:)
    return nil unless id.to_s.match?(ID)
    Banco.transacao do
      e = linha(Banco.exec("SELECT #{COLUNAS} FROM cache_fotos WHERE id = $1 FOR UPDATE", [id]).first) or next nil
      ficha = e["ficha"] || {}
      (ficha["dados"] ||= {}).merge!(dados.deep_stringify_keys)
      ficha["corrigida"] = true
      Banco.exec("UPDATE cache_fotos SET time = $1, epoca = $2, ficha = $3, atualizado = now() WHERE id = $4",
                 [time, epoca, JSON.generate(ficha), id])
      por_id(id)
    end
  end

  # Bytes JPEG da miniatura, ou nil (id inválido ou inexistente)
  def miniatura(id)
    return nil unless id.to_s.match?(ID)
    r = Banco.exec("SELECT miniatura FROM cache_fotos WHERE id = $1", [id]).first
    r && PG::Connection.unescape_bytea(r["miniatura"])
  end

  def linha(r)
    return nil unless r
    { "id" => r["id"], "vetor" => Banco.vetor_de(r["vetor"]), "versao" => r["versao"].to_i, "time" => r["time"], "epoca" => r["epoca"],
      "ficha" => JSON.parse(r["ficha"]), "criado" => r["criado"] }
  end
end
