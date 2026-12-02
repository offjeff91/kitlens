# Carrega o CLIP original (Xenova/clip-vit-base-patch32, ONNX) e o usa como EMBEDDER: a foto vira um vetor de 512 números
# (a identificação do time é a busca de vizinhos, em Vizinhos); os nomes do catálogo viram vetores de texto uma vez só.
class Classificador
  # Data (camisas/, camisas_recortadas/, conhecimento/, clubes.json) lives outside the code; Python servers live in tools/
  RAIZ = Pathname(ENV.fetch("KITLENS_DATA") { Rails.root.join("../data").to_s }).expand_path
  FERRAMENTAS = Rails.root.join("../tools").expand_path
  PYTHON = Pathname(ENV.fetch("KITLENS_PYTHON") { Rails.root.join("../.venv/bin/python").to_s }).expand_path
  CAMISAS = RAIZ.join("camisas")
  # Cópia da coleção só com a camisa (sem fundo), gerada por recortar.py; é ela que entra nas referências (Vizinhos)
  RECORTADAS = RAIZ.join("camisas_recortadas")
  # CLIP_MODELO troca o embedder (ex.: Xenova/clip-vit-base-patch16) junto com CLIP_VERSAO, PG_URL e PROJECAO_ARQUIVO
  MODELO_BASE = ENV.fetch("CLIP_MODELO", "Xenova/clip-vit-base-patch32").freeze
  PREPARO = ENV.fetch("CLIP_PREPARO") { MODELO_BASE.include?("patch16") ? "transformers" : "informers" }.freeze
  EXTENSOES = %w[jpg jpeg png webp].freeze
  ERA = /\A\d{4}(-\d{4})?\z/

  # O pipeline do Informers aplica um template por cima do rótulo; "{}" usa a frase exatamente como foi escrita.
  SEM_TEMPLATE = "{}".freeze

  class << self
    def prompt(nome) = "a photo of a #{nome} football shirt"


    # { "folder" => "Name" }; empty while there is no clubes.json yet
    def clubes
      arq = RAIZ.join("clubes.json")
      arq.file? ? JSON.parse(arq.read) : {}
    end

    # --- épocas (subpastas camisas/<time>/<AAAA ou AAAA-AAAA>/) ---
    def epocas(pasta)
      dir = CAMISAS.join(pasta)
      return [] unless dir.directory?
      dir.children.select { _1.directory? && _1.basename.to_s.match?(ERA) }.map { _1.basename.to_s }.sort
    end

    # O que a lista de patrocínios diz sobre os anos de uma época: { camisa: [...], material: [...] }
    def pistas_lista(pasta, era)
      lista = Conhecimento.patrocinios[pasta] or return nil
      ini, fim = era.split("-").map(&:to_i)
      anos = (ini..(fim || ini)).map { lista[_1] }.compact
      return nil if anos.empty?
      { camisa: anos.flat_map { Array(_1[:camisa]) }.uniq, material: anos.flat_map { Array(_1[:material_esportivo]) }.uniq }
    end

    # Cria a pasta e registra o time em clubes.json. Devolve [pasta, nil] ou [nil, erro].
    def criar_clube(nome)
      nome = nome.to_s.strip
      pasta = I18n.transliterate(nome).downcase.gsub(/[^a-z0-9]+/, "")
      return [nil, "Type the club name."] if pasta.empty?
      return [nil, "The club #{nome} already exists."] if clubes.key?(pasta)

      FileUtils.mkdir_p(CAMISAS.join(pasta))
      File.write(RAIZ.join("clubes.json"), JSON.pretty_generate(clubes.merge(pasta => nome)))
      [pasta, nil]
    end

    def pre_carregar
      lock.synchronize { base }
    rescue => e
      Rails.logger.error("Falha ao pré-carregar modelos: #{e.message}")
    end

    # Prepara a foto para o CLIP. "informers": o processador do informers (Vips#affine, sem antialias), com que foi calculada a base B/32.
    # "transformers": reduz antes com antialias, como o PyTorch que calculou a base B/16 (cosseno ONNX x PyTorch 0,9999). O padrão depende do modelo, então o B/32 continua exatamente como era.
    def imagem_para_clip(caminho)
      return Informers::Utils::RawImage.read(caminho.to_s) unless PREPARO == "transformers"
      img = Vips::Image.new_from_file(caminho.to_s)
      img = img.flatten(background: [255, 255, 255]) if img.has_alpha?
      w, h = img.width, img.height
      nw, nh = w <= h ? [224, (224.0 * h / w).to_i] : [(224.0 * w / h).to_i, 224]
      img = nw <= w && nh <= h ? img.reduce(w.to_f / nw, h.to_f / nh, kernel: :cubic) : img.resize(nw.to_f / w, vscale: nh.to_f / h, kernel: :cubic)
      Informers::Utils::RawImage.new(img.crop(((img.width - 224) / 2.0).to_i, ((img.height - 224) / 2.0).to_i, 224, 224))
    end

    # Vetor de imagem (512 números, normalizado) do CLIP original: é o que entra nas referências (Vizinhos), na busca
    # e no cache semântico. Devolve [vetor, nome do modelo, versão]; a versão é Vizinhos::VERSAO (0 = B/32, 16 = B/16).
    def vetor_imagem(caminho)
      lock.synchronize do
        model = base.instance_variable_get(:@model)
        proc_ = base.instance_variable_get(:@processor)
        tok = base.instance_variable_get(:@tokenizer)
        texto = tok.(["a photo"], padding: true, truncation: true) # o ONNX exige texto junto da imagem; a saída de texto é ignorada
        px = proc_.([imagem_para_clip(caminho)])[:pixel_values]
        v = model.(texto.merge(pixel_values: px))[3].flatten # saídas: logits_per_image, logits_per_text, text_embeds, image_embeds
        n = Math.sqrt(v.sum { _1 * _1 })
        [v.map { _1 / n }, "CLIP original", Vizinhos::VERSAO]
      end
    end

    # Vetores de texto (512, normalizados) do CLIP ORIGINAL, no mesmo espaço do vetor de imagem do original:
    # [[...], ...] na ordem das frases. O modelo exige uma imagem junto com o texto; vai uma imagem em branco.
    def vetores_texto(frases)
      lock.synchronize do
        pipe = base
        model = pipe.instance_variable_get(:@model)
        proc_ = pipe.instance_variable_get(:@processor)
        tok = pipe.instance_variable_get(:@tokenizer)
        Tempfile.create(["branco", ".jpg"]) do |f|
          f.binmode
          f.write(Vips::Image.black(32, 32, bands: 3).cast(:uchar).jpegsave_buffer)
          f.flush
          px = proc_.([Informers::Utils::RawImage.read(f.path)])[:pixel_values]
          frases.each_slice(64).flat_map do |lote|
            model.(tok.(lote, padding: true, truncation: true).merge(pixel_values: px))[2].map do |v|
              n = Math.sqrt(v.sum { _1 * _1 })
              v.map { _1 / n }
            end
          end
        end
      end
    end

    # Rótulos livres escritos pelo usuário (frases completas)
    def prever_livre(caminho, frases)
      lock.synchronize do
        com_tempos(
          base: -> { pontuar(base, caminho, frases) }
        )
      end
    end

    # Executa cada lambda medindo o tempo; o tempo inclui carregar o modelo se for a primeira vez
    def com_tempos(chamadas)
      tempos = {}
      saida = chamadas.to_h do |nome, fn|
        t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        r = fn.call
        tempos[nome] = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0).round(2) if r
        [nome, r]
      end
      saida.merge(tempos: tempos)
    end

    # { pasta => ["foto.jpg", "1986/foto.jpg", ...] }, caminhos relativos à pasta do time
    def fotos
      clubes.keys.to_h do |pasta|
        dir = CAMISAS.join(pasta)
        arquivos = dir.directory? ? Dir.glob("**/*.{#{EXTENSOES.join(',')}}", base: dir.to_s).sort : []
        [pasta, arquivos]
      end
    end

    private

    def lock = (@lock ||= Mutex.new)

    def base = (@base ||= Informers.pipeline("zero-shot-image-classification", MODELO_BASE))

    def pontuar(pipe, caminho, frases)
      pipe.(caminho.to_s, frases, hypothesis_template: SEM_TEMPLATE)
          .map { { frase: _1[:label], score: _1[:score] } }
          .sort_by { -_1[:score] }
    end

  end
end
