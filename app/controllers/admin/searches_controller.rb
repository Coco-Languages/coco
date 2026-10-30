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
  end

  private

  def require_admin
    admins = ENV["ADMIN_EMAILS"].to_s.split(",").map { |email| email.strip.downcase }
    raise ActionController::RoutingError, "Not Found" unless current_user && admins.include?(current_user.email.downcase)
  end
end
