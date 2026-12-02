# Identificação de uma foto (clube, candidatos, época provável). Usada pela API /api/v1/identificar. Não grava nada na coleção.
module IdentificarFoto
  module_function

  # Foto em bytes -> mesmo JSON da API. Levanta Uploads::Erro / Banco::Indisponivel; quem chama decide o que fazer.
  def chamar(bytes)
    id = Uploads.gravar(bytes, nil, recortar: false) # valida pelo conteúdo (o nome do arquivo pode não ter extensão)
    Uploads.recortar(id)
    resposta(id)
  ensure
    Dir[Uploads::DIR.join("#{id.sub(/\.\w+\z/, '')}*")].each { File.delete(_1) rescue nil } if id # original, recorte e info do recorte
  end

  def resposta(id)
    r = Vizinhos.classificar(Uploads.para_classificar(id))
    qids = (JSON.parse(Classificador::RAIZ.join("clubes_catalogo.json").read) rescue {})
    candidatos = r[:ranking].first(5).map do |c|
      { pasta: c[:pasta], nome: c[:nome], qid: qids[c[:pasta]], score: c[:score].round(3), melhor_similaridade: c[:melhor_similaridade].round(3), vizinhos: c[:vizinhos] }
    end
    epoca = r[:reconhecido] ? Vizinhos.epoca(r[:vetor], r[:versao], r[:ranking].first[:pasta]) : nil
    { reconhecido: r[:reconhecido], melhor_similaridade: r[:melhor_similaridade]&.round(3), limiar: Vizinhos.limiar, espaco: Vizinhos.espaco,
      clube: (r[:reconhecido] ? candidatos.first : nil), candidatos: candidatos,
      ano_sugerido: epoca.to_a.first&.dig(:epoca).to_s[/\d{4}/]&.to_i, # primeiro ano da época mais votada
      epoca: epoca.to_a.first(3).map { { epoca: _1[:epoca], score: _1[:score].round(3) } },
      sugestoes_do_catalogo: r[:candidatos].first(5).map { { qid: _1[:qid], nome: _1[:nome], pais: _1[:pais] } },
      aviso: "sugestão do modelo; confirme antes de publicar" }
  end
end
