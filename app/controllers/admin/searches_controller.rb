# /admin/busquedas: las búsquedas de todos, la más nueva primero, con lo que pasó en cada una
# (SearchTrace). Solo para los correos de ADMIN_EMAILS (separados por comas); sin ella, nadie.
class Admin::SearchesController < ApplicationController
  PER_PAGE = 50

  before_action :require_admin

  def index
    @page = [ params[:pagina].to_i, 1 ].max
    responses = AiResponse.where(question: nil).order(created_at: :desc, id: :desc)
                          .includes(captured_term: %i[user language])
                          .offset((@page - 1) * PER_PAGE).limit(PER_PAGE + 1).to_a
    @next_page = responses.size > PER_PAGE
    responses = responses.first(PER_PAGE)
    senses = Sense.includes(:lemma).where(id: responses.map { |r| r.meta.to_h["sense_id"] }.compact).index_by(&:id)
    @languages = Language.all.index_by(&:id)
    @traces = responses.map { |r| SearchTrace.new(r, sense: senses[r.meta.to_h["sense_id"]]) }
    @users_without_zone = User.where(time_zone: nil).order(:id).pluck(:email)
    @duplicates = duplicate_term_ids(responses.map(&:captured_term))
    @reports = Report.pending.includes(:user).order(created_at: :desc).limit(50)
  end

  # GET /admin/busquedas/:id: la entrada como la vio su dueño al buscar (la página del término, sin
  # botones): la respuesta de ESA búsqueda, con el resumen y el nivel de su idioma.
  def show
    @trace_response = AiResponse.where(question: nil).includes(captured_term: %i[user language ai_responses]).find(params[:id])
    @term = @trace_response.captured_term
    @owner_language = @term.user.user_languages.find_by(language_id: @term.language_id)
    @summary = TermSummary.for(@term, @owner_language || UserLanguage.new(language: @term.language))
    @response = @trace_response.response_json
    @searched = @trace_response.meta.to_h["searched_term"].presence || @term.term
    @sense = Sense.summary_for(@term, @term.user)
  end

  private

  # Entradas de la página que comparten acepción con otra entrada viva del mismo usuario e idioma,
  # o que, sin acepción, comparten texto con otra sin acepción (ver SearchTrace#flags).
  def duplicate_term_ids(terms)
    live = CapturedTerm.where.not(state: :discarded).where(user_id: terms.map(&:user_id).uniq)
    sensed = live.where.not(sense_id: nil).group(:user_id, :language_id, :sense_id).having("count(*) > 1")
                 .pluck(:user_id, :language_id, :sense_id).to_set
    senseless = live.where(sense_id: nil).group(:user_id, :language_id, Arel.sql("lower(term)")).having("count(*) > 1")
                    .pluck(:user_id, :language_id, Arel.sql("lower(term)")).to_set
    terms.select do |t|
      t.sense_id ? sensed.include?([ t.user_id, t.language_id, t.sense_id ]) : senseless.include?([ t.user_id, t.language_id, t.term.downcase ])
    end.map(&:id).to_set
  end

  def require_admin
    admins = ENV["ADMIN_EMAILS"].to_s.split(",").map { |email| email.strip.downcase }
    raise ActionController::RoutingError, "Not Found" unless current_user && admins.include?(current_user.email.downcase)
  end
end
