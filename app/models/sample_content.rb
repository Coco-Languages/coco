# Las lecturas de Coco (config/sample_contents.yml): unas por idioma meta, para quien todavía no agregó
# nada en Consumir («Sigue explorando» en el inicio y la biblioteca de Consumir). Tocar una la agrega a tu
# biblioteca como si la hubieras pegado (Michael, 23/12/2026: que al abrir Coco ya haya algo esperándote;
# 24/12: que sean de verdad interesantes, con foto de portada).
#
# Responde lo mismo que un Content en una tarjeta (contents/_card): display_title, excerpt, source,
# reading_minutes, cover. Una lectura agregada guarda su clave (contents.sample_key): así sigue con su
# portada y deja de salir en «Descubre» aunque se corrija su título o su texto.
class SampleContent
  Sample = Data.define(:key, :title, :body, :source, :photo) do
    def display_title = title
    def excerpt(length = 160) = body.squish.truncate(length, separator: " ", omission: "…")
    def reading_minutes = Content.reading_minutes(body.split.size)
    def cover = SampleContent.cover_path(key)
  end

  COVERS = Rails.root.join("app/assets/images/samples")

  # las de un idioma, en orden
  def self.for(language)
    all.fetch(language&.code.to_s, [])
  end

  # las de ese idioma que `user` todavía no agregó a su biblioteca (al tocar una, se vuelve suya)
  def self.not_added_by(user, language)
    samples = self.for(language)
    return samples if samples.empty?

    added = Content.inputs_of(user, language.id).where(sample_key: samples.map(&:key)).pluck(:sample_key)
    samples.reject { |s| added.include?(s.key) }
  end

  def self.find(key)
    return if key.blank?

    all.each_value { |samples| samples.each { |s| return s if s.key == key } }
    nil
  end

  # la foto de portada, si está (samples/<key>.webp); sin ella, la tarjeta usa la portada tipográfica
  def self.cover_path(key)
    "samples/#{key}.webp" if COVERS.join("#{key}.webp").exist?
  end

  def self.all
    @all ||= YAML.load_file(Rails.root.join("config/sample_contents.yml")).transform_values do |samples|
      samples.map { |s| Sample.new(key: s["key"], title: s["title"], body: s["body"].strip, source: s["source"], photo: s["photo"]) }
    end
  end
end
