# De la página donde se capturó una palabra se guarda solo el dominio, como dice la página de
# privacidad (Michael, 2026-12-24). La extensión mandaba la dirección completa y quedaba en la
# entrada y en la traza de la búsqueda. Limpia lo ya guardado: dominio, o nada si el sitio es privado.
# La regla va copiada (la de Sense.public_origin de hoy), para que la migración no cambie con el código.
# Era 20261224000005, el mismo número que una migración de coco#99: con la hora real ya no chocan.
# Correrla otra vez no cambia nada (lo que ya es solo un dominio se queda igual).
class KeepOnlyPageOrigin < ActiveRecord::Migration[8.1]
  PRIVATE_HOSTS = /(\A|\.)((mail|webmail|accounts?|login|app|platform|admin|dashboard|intranet)\.|
                    (docs|drive|calendar|chat|keep|meet|gemini)\.google|outlook\.(live|office)|office|
                    teams\.microsoft|copilot\.microsoft|icloud|proton|whatsapp|messenger|facebook|instagram|
                    discord|slack|telegram|signal|linkedin|notion|chatgpt|claude|perplexity|excalidraw|codeshare|
                    fiverr|upwork|mycoco|localhost|vercel\.app|railway\.app)\b/x

  def up
    %w[captured_terms sense_examples].each do |table|
      select_rows("SELECT id, context_url FROM #{table} WHERE context_url IS NOT NULL").each do |id, url|
        origin = origin_of(url)
        execute "UPDATE #{table} SET context_url = #{quote(origin)} WHERE id = #{id.to_i}" if origin != url
      end
    end

    select_rows("SELECT id, meta->>'context_url' FROM ai_responses WHERE meta ? 'context_url'").each do |id, url|
      origin = origin_of(url)
      next if origin == url && url

      execute(if origin
                "UPDATE ai_responses SET meta = jsonb_set(meta, '{context_url}', to_jsonb(#{quote(origin)}::text)) WHERE id = #{id.to_i}"
      else
                "UPDATE ai_responses SET meta = meta - 'context_url' WHERE id = #{id.to_i}"
      end)
    end

    change_column_comment :captured_terms, :context_url, "Solo el origen http(s) de la página (Sense.public_origin); nil en sitios privados"
  end

  # Las direcciones completas ya no existen; volver atrás no pierde nada más.
  def down
  end

  private

  def origin_of(url)
    uri = URI.parse(url.to_s.strip[%r{\A[^/]+//[^/?#]+}].to_s) # sin la ruta: un "|" en ella no es error
    return nil unless uri.is_a?(URI::HTTP) && uri.host.present?

    host = uri.host.downcase
    return nil if host.match?(PRIVATE_HOSTS) || host.exclude?(".") || host.match?(/\A[\d.]+\z/)

    "#{uri.scheme}://#{host}"
  rescue URI::InvalidURIError
    nil
  end
end
