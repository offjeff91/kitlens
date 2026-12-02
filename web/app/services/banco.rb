require "pg"

# Conexão com o Postgres (com a extensão pgvector), onde vivem o cache semântico (vetor CLIP + ficha + miniatura
# de cada foto analisada). Sem ActiveRecord: a app não tem modelos de banco, só este módulo e SQL direto.
#
#   PG_URL        postgres://usuario:senha@host:porta/banco   (padrão: o container kitlens-pg local, porta 5434)
#   PG_URL_TESTE  idem para a suíte de testes (padrão: o mesmo servidor, banco kitlens_teste). Em teste, PG_URL é
#                 ignorada: a suíte esvazia a tabela a cada teste e nunca pode cair no banco de verdade.
#
# O esquema é criado na primeira consulta (preparar!), idempotente. Uma conexão por thread (o Puma atende em várias
# threads e PG::Connection não é thread-safe); conexão caída é reaberta uma vez, fora de transação.
module Banco
  URL_PADRAO = "postgres://postgres:kitlens@127.0.0.1:5434/kitlens".freeze
  DIM = 512 # tamanho do vetor de imagem do CLIP ViT-B/32
  TIMEOUT = 5 # s para conectar; sem isso, host inalcançável trava a thread do Puma por minutos

  ESQUEMA = <<~SQL.freeze
    SET client_min_messages TO warning;  -- sem os NOTICE "já existe" a cada subida
    CREATE EXTENSION IF NOT EXISTS vector;
    CREATE EXTENSION IF NOT EXISTS pg_trgm;   -- busca por nome com erro de digitação
    CREATE EXTENSION IF NOT EXISTS unaccent;  -- "atletico" acha "Atlético"
    CREATE TABLE IF NOT EXISTS cache_fotos (
      id         text PRIMARY KEY,                 -- SHA-256 do arquivo [0,16]
      vetor      vector(#{DIM}) NOT NULL,          -- vetor de imagem do CLIP original, normalizado
      versao     bigint NOT NULL,                  -- carimbo do modelo que gerou o vetor
      time       text,
      epoca      text,
      ficha      jsonb NOT NULL DEFAULT '{}',
      miniatura  bytea NOT NULL,                   -- JPEG <= 512 px, para re-embutir se o modelo mudar
      criado     timestamptz NOT NULL DEFAULT now(),
      atualizado timestamptz NOT NULL DEFAULT now()
    );
    CREATE INDEX IF NOT EXISTS cache_fotos_vetor  ON cache_fotos USING hnsw (vetor vector_cosine_ops);
    CREATE INDEX IF NOT EXISTS cache_fotos_versao ON cache_fotos (versao);

    -- Fotos rotuladas (camisas/<time>/[<época>/]) para classificar por vizinhança: veja Vizinhos
    CREATE TABLE IF NOT EXISTS referencias (
      arquivo    text PRIMARY KEY,                 -- caminho relativo a camisas/: "botafogo/1992/app-ab.jpg"
      sha        text NOT NULL,                    -- SHA-256 da imagem que gerou o vetor [0,16]
      time       text NOT NULL,
      epoca      text,
      vetor      vector(#{DIM}) NOT NULL,
      versao     bigint NOT NULL,                  -- carimbo do modelo que gerou o vetor
      criado     timestamptz NOT NULL DEFAULT now(),
      atualizado timestamptz NOT NULL DEFAULT now()
    );
    CREATE INDEX IF NOT EXISTS referencias_vetor ON referencias USING hnsw (vetor vector_cosine_ops);
    CREATE INDEX IF NOT EXISTS referencias_time ON referencias (time, epoca);
    -- Vista da foto (frente, costas, detalhe, outro) e a camisa a que ela pertence (as vistas de um mesmo produto da loja
    -- compartilham produto_id). Fotos antigas e sem classificação ficam como 'frente', que é o que sempre foram.
    ALTER TABLE referencias ADD COLUMN IF NOT EXISTS vista text NOT NULL DEFAULT 'frente';
    ALTER TABLE referencias ADD COLUMN IF NOT EXISTS confianca_vista real;
    ALTER TABLE referencias ADD COLUMN IF NOT EXISTS produto_id text;
    -- Vetor projetado (Projecao: aprendizado métrico sobre o CLIP congelado): o espaço em que a identificação por vizinhança busca.
    -- O `vetor` original fica intacto (cache, texto, dedupe). Nulo até gravar_no_banco.py / Vizinhos.completar_projecao! preencher.
    ALTER TABLE referencias ADD COLUMN IF NOT EXISTS vetor_p vector(#{DIM});
    CREATE INDEX IF NOT EXISTS referencias_vetor_p ON referencias USING hnsw (vetor_p vector_cosine_ops);
    CREATE INDEX IF NOT EXISTS referencias_vista ON referencias (vista);
    CREATE INDEX IF NOT EXISTS referencias_produto ON referencias (produto_id) WHERE produto_id IS NOT NULL;

    -- Catálogo mundial de clubes (Wikidata): o que o app pode reconhecer, com ou sem foto. Veja Catalogo
    CREATE TABLE IF NOT EXISTS catalogo_clubes (
      qid         text PRIMARY KEY,                -- identificador na Wikidata: "Q217225"
      nome        text NOT NULL,
      pais        text,
      aliases     text[] NOT NULL DEFAULT '{}',
      relevancia  integer NOT NULL DEFAULT 0,      -- nº de artigos da Wikipédia: desempate pelo mais conhecido
      vetor_texto vector(#{DIM}),                  -- CLIP original: "a photo of a <nome> football shirt"
      atualizado  timestamptz NOT NULL DEFAULT now()
    );
    CREATE INDEX IF NOT EXISTS catalogo_clubes_vetor ON catalogo_clubes USING hnsw (vetor_texto vector_cosine_ops);
  SQL

  class Indisponivel < StandardError; end

  module_function

  def url
    return ENV["PG_URL_TESTE"].presence || URL_PADRAO.sub(%r{/kitlens\z}, "/kitlens_teste") if Rails.env.test?
    ENV["PG_URL"].presence || URL_PADRAO
  end

  def nome_banco = URI.parse(url).path.to_s.delete_prefix("/")

  # Cria extensão, tabela e índices se não existirem. Roda sozinho antes da primeira consulta; chamar na subida
  # só antecipa o aviso de banco fora do ar.
  def preparar!
    return if @preparado
    exec(ESQUEMA, nil, preparar: false)
    @preparado = true
  end

  # Cria o banco da URL se ele não existir (a suíte de testes usa, para o kitlens_teste nascer sozinho).
  # Conecta ao banco de manutenção "postgres" do mesmo servidor.
  def criar_banco!
    nome = nome_banco
    manutencao = PG.connect(com_timeout(url.sub(%r{/#{Regexp.escape(nome)}\z}, "/postgres")))
    existe = manutencao.exec_params("SELECT 1 FROM pg_database WHERE datname = $1", [nome]).ntuples == 1
    manutencao.exec("CREATE DATABASE #{manutencao.quote_ident(nome)}") unless existe
    !existe
  rescue PG::Error => e
    raise Indisponivel, "could not create database #{nome}: #{e.message.lines.first&.strip}"
  ensure
    manutencao&.close
  end

  def disponivel?
    exec("SELECT 1")
    true
  rescue Indisponivel
    false
  end

  # Executa SQL (com parâmetros, se houver) e devolve o PG::Result. Reabre a conexão uma vez se ela caiu, mas só
  # fora de transação: dentro de uma, refazer o comando noutra conexão seria executá-lo em autocommit, sem o BEGIN.
  def exec(sql, params = nil, preparar: true)
    preparar! if preparar
    tentativas = 0
    begin
      c = conexao
      params ? c.exec_params(sql, params) : c.exec(sql)
    rescue PG::ConnectionBad, PG::UnableToSend => e
      Thread.current[:kitlens_pg] = nil
      raise Indisponivel, "PostgreSQL is unavailable (#{e.message.lines.first&.strip})" if em_transacao? || (tentativas += 1) > 1
      retry
    end
  rescue PG::Error => e
    raise Indisponivel, "PostgreSQL: #{e.message.lines.first&.strip}"
  end

  def transacao
    preparar!
    c = conexao
    Thread.current[:kitlens_pg_tx] = true
    c.transaction { yield }
  rescue PG::ConnectionBad, PG::UnableToSend => e
    Thread.current[:kitlens_pg] = nil # socket morto: a próxima consulta desta thread reconecta
    raise Indisponivel, "PostgreSQL is unavailable (#{e.message.lines.first&.strip})"
  rescue PG::Error => e
    raise Indisponivel, "PostgreSQL: #{e.message.lines.first&.strip}"
  ensure
    Thread.current[:kitlens_pg_tx] = nil
  end

  def em_transacao? = Thread.current[:kitlens_pg_tx] == true

  def conexao
    Thread.current[:kitlens_pg] ||= PG.connect(com_timeout(url))
  rescue PG::Error => e
    raise Indisponivel, "could not connect to #{url.sub(/:[^:@]*@/, ':***@')} (#{e.message.lines.first&.strip})"
  end

  def com_timeout(u) = u.include?("connect_timeout=") ? u : "#{u}#{u.include?('?') ? '&' : '?'}connect_timeout=#{TIMEOUT}"

  # Texto no formato do pgvector: "[0.1,0.2,...]"
  def vetor_sql(v) = "[#{v.join(',')}]"
  def vetor_de(texto) = JSON.parse(texto)
end
