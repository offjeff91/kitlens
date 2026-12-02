require "fileutils"
require "json"
require "digest"
require "base64"


# Ao subir o servidor: carrega os CLIPs, aquece a VLM e sobe o servidor de recorte (recortar.py), para a primeira foto não esperar
# O cache semântico fica no Postgres (pgvector): cria tabela e índices se faltarem; sem banco, o app sobe e avisa no log
Rails.application.config.after_initialize do
  begin
    Banco.preparar!
  rescue Banco::Indisponivel => e
    Rails.logger.warn("Cache semântico indisponível: #{e.message}. Veja PG_URL no README.")
  end
  Thread.new { Recorte.iniciar; Ocr.iniciar; Classificador.pre_carregar; FichaVlm.aquecer; (Vizinhos.sincronizar! rescue Rails.logger.warn("Referências não sincronizadas: #{$!.message}")) } if defined?(Rails::Server)
end
