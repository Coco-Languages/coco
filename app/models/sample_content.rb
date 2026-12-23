# El ejemplo de «Sigue explorando» (searches/_explore) para quien todavía no agregó nada en Consumir: uno
# por idioma meta, original de Coco (config/sample_contents.yml). Tocarlo lo agrega a tu biblioteca como
# si lo hubieras pegado (Michael, 23/12/2026: que al abrir Coco ya haya algo esperándote).
class SampleContent
  Sample = Data.define(:title, :body, :source)

  def self.for(language)
    data = all[language&.code.to_s] or return nil
    Sample.new(title: data["title"], body: data["body"].strip, source: data["source"])
  end

  def self.all
    @all ||= YAML.load_file(Rails.root.join("config/sample_contents.yml"))
  end
end
