module ApplicationHelper
  ICONS_DIR = Rails.root.join("app/assets/images/icons")

  # Un icono del sistema de diseño de Paco, en línea para que tome el color del texto (currentColor).
  # Los SVG vienen de su exportación del 19/12/2026 (coco-hq/design), con el color cambiado a currentColor.
  def icon(name)
    @@icons ||= {}
    @@icons[name.to_s] ||= File.read(ICONS_DIR.join("#{File.basename(name.to_s)}.svg")).html_safe
  end
end
