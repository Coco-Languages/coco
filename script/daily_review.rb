# La revisión diaria de calidad (coco-hq/decisions.md › Proceso, pieza 5): lo pendiente de
# "¿Algo raro?" y las búsquedas de las últimas HOURS horas con marcas de SearchTrace#flags (las mismas
# reglas que /admin/busquedas), leído de producción con bin/prod-sql (solo lectura). No escribe nada.
# Lo corre la rutina de la mañana; también a mano:
#   READONLY_SQL_TOKEN=... bin/rails runner script/daily_review.rb      (HOURS=72 para el lunes)
require "open3"

HOURS = ENV.fetch("HOURS", "24").to_i

def prod_sql(sql)
  out, err, status = Open3.capture3(Rails.root.join("bin/prod-sql").to_s, "--json", sql)
  abort "bin/prod-sql falló: #{err.presence || out}" unless status.success?
  body = JSON.parse(out)
  body["rows"].map { |row| body["columns"].zip(row).to_h }
end

def json(value)
  value.is_a?(String) ? JSON.parse(value) : value.to_h
end

# lo justo que SearchTrace lee, sin tocar la base local
Term = Struct.new(:id, :user_id, :sense_id, :form, :term)
Response = Struct.new(:id, :meta, :response_json, :captured_term, :created_at)

reports = prod_sql(<<~SQL)
  SELECT id, user_id, source, note, snapshot, captured_term_id, flashcard_id, created_at
  FROM reports WHERE resolved_at IS NULL ORDER BY id
SQL

rows = prod_sql(<<~SQL)
  SELECT r.id, r.meta, r.response_json, r.created_at, t.id AS term_id, t.user_id, t.sense_id, t.form, t.term
  FROM ai_responses r LEFT JOIN captured_terms t ON t.id = r.captured_term_id
  WHERE r.question IS NULL AND r.rejected_at IS NULL AND r.created_at > now() - interval '#{HOURS} hours'
  ORDER BY r.id
SQL

duplicates = prod_sql(<<~SQL).map { |row| row["id"] }.to_set
  SELECT t.id FROM captured_terms t
  WHERE t.state <> 3 AND EXISTS (
    SELECT 1 FROM captured_terms o WHERE o.id <> t.id AND o.state <> 3 AND o.user_id = t.user_id
      AND o.language_id = t.language_id
      AND (o.sense_id = t.sense_id OR (o.sense_id IS NULL AND t.sense_id IS NULL AND o.kind = t.kind AND lower(o.term) = lower(t.term))))
SQL

flagged = rows.filter_map do |row|
  # sin entrada: solo una consulta (DictionaryLookup sin capturar)
  term = Term.new(row["term_id"], row["user_id"], row["sense_id"], row["form"], row["term"]) if row["term_id"]
  response = Response.new(row["id"], json(row["meta"]), json(row["response_json"]), term, Time.zone.parse(row["created_at"]))
  flags = SearchTrace.new(response).flags(duplicate: term.present? && duplicates.include?(term.id))
  [ response, flags ] if flags.any?
end

puts "# Revisión de calidad — últimas #{HOURS} h (#{Time.current.utc.strftime('%Y-%m-%d %H:%M')} UTC)\n\n"
# Solo los reportes nuevos van con detalle: los viejos sin revisar ya los vio una corrida anterior
# (y tienen su PR o línea en BACKLOG); se listan aparte para que Michael los marque "Revisado".
since = HOURS.hours.ago
fresh, old = reports.partition { |r| Time.zone.parse(r["created_at"]) > since }
puts "#{rows.size} búsquedas, #{flagged.size} con marcas; #{fresh.size} reportes nuevos, #{old.size} viejos sin revisar.\n\n"
puts "## Reportes nuevos\n\n"
puts "(ninguno)\n\n" if fresh.empty?
fresh.each do |r|
  snap = json(r["snapshot"])
  card = snap["front"] ? " · carta #{snap['card_type']}: #{snap['front']} → #{snap['back']}#{" (#{snap.dig('extra', 'hint')})" if snap.dig('extra', 'hint')}" : ""
  puts "- ##{r['id']} #{r['created_at'][0, 16]} user #{r['user_id']} (#{r['source']}): **#{r['note'] || 'sin nota'}** — " \
       "#{snap['term']}#{" (#{snap['form']})" if snap['form']} · #{[ snap['disambiguator'], snap['gloss'] ].compact.join(' · ')}" \
       "#{" · “#{snap['context']}”" if snap['context'].present?}#{card} · entrada #{r['captured_term_id']}"
end
if old.any?
  puts "\n## Ya vistos, todavía sin \"Revisado\" (no volver a tratarlos)\n\n"
  puts old.map { |r| "##{r['id']} (#{r['created_at'][0, 10]})" }.join(", ")
end
puts "\n## Búsquedas con marcas\n\n"
puts "(ninguna)\n" if flagged.empty?
flagged.each do |response, flags|
  meta, answer = response.meta, response.response_json
  gloss = answer["short_gloss"].to_h
  puts "- ai_response #{response.id} · **#{meta['searched_term']}** → #{response.captured_term&.term || "(solo consulta)"} · #{flags.join(', ')} · " \
       "#{[ gloss['disambiguator'], gloss['translation'] ].compact.join(' · ')}" \
       "#{" · “#{meta['context_sentence']}”" if meta['context_sentence'].present?}" \
       "#{" · picker_error: #{meta['picker_error']}" if meta['picker_error']}" \
       "#{" · gloss en #{meta['head_seconds']} s" if flags.include?(:slow_head)}" \
       "#{" · opciones loose (⚠️): #{Array(meta['loose_options'] || meta['dropped_options']).join(' / ')}" if flags.include?(:loose_options)}"
end
