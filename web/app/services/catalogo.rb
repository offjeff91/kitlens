# Catálogo mundial de clubes de futebol (Wikidata), no Postgres: quem o app PODE reconhecer, sem depender de ter foto.
# Serve a dois usos:
#   - candidatos por imagem: cada clube tem o vetor de texto "a photo of a <nome> football shirt" no mesmo espaço do
#     vetor de imagem do CLIP ORIGINAL; uma busca HNSW acha os nomes mais próximos de uma foto em milissegundos, com 4
#     ou 40 mil clubes (o CLIP por frases recalculava um texto por clube a cada foto: 2,1 s com 1000)
#   - procurar por nome (sem acento, com apelido e erro de digitação) para o usuário escolher/criar o time
# É só um catálogo de nomes. Quem decide o time de uma foto são as fotos rotuladas (Vizinhos); o catálogo sugere.
module Catalogo
  module_function

  def total = Banco.exec("SELECT count(*) FROM catalogo_clubes").getvalue(0, 0).to_i
  def vetorizados = Banco.exec("SELECT count(*) FROM catalogo_clubes WHERE vetor_texto IS NOT NULL").getvalue(0, 0).to_i

  # clubes: [{ qid:, nome:, pais:, aliases: [], relevancia: }]. Idempotente (atualiza por qid). Se o nome mudou,
  # o vetor de texto é apagado para ser recalculado.
  def importar!(clubes)
    enc = PG::TextEncoder::Array.new
    Banco.transacao do
      clubes.each do |c|
        Banco.exec(<<~SQL, [c[:qid], c[:nome], c[:pais], enc.encode(Array(c[:aliases])), c[:relevancia].to_i])
          INSERT INTO catalogo_clubes (qid, nome, pais, aliases, relevancia) VALUES ($1, $2, $3, $4::text[], $5)
          ON CONFLICT (qid) DO UPDATE SET
            vetor_texto = CASE WHEN catalogo_clubes.nome = EXCLUDED.nome THEN catalogo_clubes.vetor_texto END,
            nome = EXCLUDED.nome, pais = EXCLUDED.pais, aliases = EXCLUDED.aliases, relevancia = EXCLUDED.relevancia, atualizado = now()
        SQL
      end
    end
    clubes.size
  end

  # Calcula o vetor de texto de quem ainda não tem (CLIP original; ~3900 clubes em 12 s no servidor)
  def vetorizar!(lote: 256)
    feitos = 0
    loop do
      linhas = Banco.exec("SELECT qid, nome FROM catalogo_clubes WHERE vetor_texto IS NULL ORDER BY relevancia DESC, qid LIMIT #{Integer(lote)}").to_a
      break if linhas.empty?
      vetores = Classificador.vetores_texto(linhas.map { Classificador.prompt(_1["nome"]) })
      Banco.transacao do
        linhas.zip(vetores) { |l, v| Banco.exec("UPDATE catalogo_clubes SET vetor_texto = $1, atualizado = now() WHERE qid = $2", [Banco.vetor_sql(v), l["qid"]]) }
      end
      feitos += linhas.size
    end
    feitos
  end

  # Clubes cujo nome está mais perto da foto (vetor de imagem do CLIP original): [{ qid:, nome:, pais:, sim: }]
  def candidatos(vetor, k: 8)
    Banco.exec("SELECT qid, nome, pais, 1 - (vetor_texto <=> $1) AS sim FROM catalogo_clubes WHERE vetor_texto IS NOT NULL " \
               "ORDER BY vetor_texto <=> $1 LIMIT #{Integer(k)}", [Banco.vetor_sql(vetor)])
         .map { { qid: _1["qid"], nome: _1["nome"], pais: _1["pais"], sim: _1["sim"].to_f } }
  end

  # Busca por nome para o usuário: ignora acento e caixa, acha pelo apelido e tolera erro de digitação.
  # Quem começa com o texto vem antes; depois, o mais parecido; depois, o mais conhecido.
  def procurar(texto, k: 8)
    t = texto.to_s.strip
    return [] if t.size < 2
    like = "%#{t.gsub(/[\\%_]/) { "\\#{_1}" }}%"
    Banco.exec(<<~SQL, [like, t]).map { { qid: _1["qid"], nome: _1["nome"], pais: _1["pais"] } }
      SELECT qid, nome, pais FROM catalogo_clubes
      WHERE unaccent(nome) ILIKE unaccent($1)
         OR EXISTS (SELECT 1 FROM unnest(aliases) a WHERE unaccent(a) ILIKE unaccent($1))
         OR unaccent($2::text) <% unaccent(nome)
      ORDER BY (unaccent(nome) ILIKE unaccent($2::text) || '%') DESC, word_similarity(unaccent($2::text), unaccent(nome)) DESC, relevancia DESC
      LIMIT #{Integer(k)}
    SQL
  end
end
