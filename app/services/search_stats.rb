# Cifras de /admin/busquedas: cuántas búsquedas hubo y cuántas se sirvieron de lo ya guardado
# (respuesta reciclada o acepción reusada) en vez de una llamada completa a la IA. Mismo criterio
# que SearchTrace#path, en SQL. Un re-clic en la misma oración no deja AiResponse: no cuenta.
class SearchStats
  PERIODS = { week: 7.days, month: 30.days, all: nil }.freeze

  PATH_SQL = <<~SQL.squish.freeze
    CASE WHEN meta ? 'recycled_from' THEN 'recycled'
         WHEN meta ? 'reused_sense' THEN 'reused'
         ELSE 'full' END
  SQL

  # { week: { total:, full:, reused:, recycled:, users: }, month: ..., all: ... }
  def self.searches(now: Time.current)
    PERIODS.transform_values do |span|
      scope = AiResponse.where(question: nil)
      scope = scope.where(created_at: (now - span)..) if span
      counts = scope.group(Arel.sql(PATH_SQL)).count
      { total: counts.values.sum, full: counts["full"].to_i, reused: counts["reused"].to_i,
        recycled: counts["recycled"].to_i,
        users: scope.joins(:captured_term).distinct.count("captured_terms.user_id") }
    end
  end

  # Cuánto se reúsa cada acepción viva: búsquedas y usuarios que llegaron a ella.
  def self.senses
    by_searches = AiResponse.where(question: nil).where("meta ? 'sense_id'")
                            .group(Arel.sql("meta->>'sense_id'")).count.values
    by_users = CapturedTerm.where.not(sense_id: nil).group(:sense_id).distinct.count(:user_id).values
    { live: Sense.live.count, searched_twice: by_searches.count { |n| n > 1 }, shared: by_users.count { |n| n > 1 } }
  end
end
