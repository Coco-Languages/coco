# La bienvenida (OnboardingController, Onboarding).
module OnboardingHelper
  # Un pedazo de la historia en cada idioma que se puede aprender; solo se ve el del idioma elegido
  # (data-learn en .ob, onboarding_controller.js). El bloque recibe la palabra de ese idioma.
  def ob_word(tag: :span, css: nil, &block)
    safe_join(Onboarding::LEARNS.map do |code|
      content_tag(tag, capture(Onboarding::WORDS[code], code, &block), class: css, data: { learn_only: code })
    end)
  end

  # El nombre del idioma en el idioma de la interfaz: "inglés" (en minúscula en español y francés)
  def ob_language(code)
    name = t("languages.#{code}")
    I18n.locale == :en ? name : name.downcase
  end

  # Lo que está en tu idioma (una traducción de la historia), o el primero que haya
  def ob_native(values, native)
    values[native] || values.values.first
  end
end
