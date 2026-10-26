# El rol sobre el que opera la zona V1 (AI Dictionary, lista, mazo).
#
# Por defecto es el rol activo de la cuenta. La extensión puede mandar `language_role_id` para
# capturar en otro idioma sin cambiar el rol activo.
module V1Role
  extend ActiveSupport::Concern

  included do
    before_action :set_v1_role
  end

  private

  def set_v1_role
    roles = current_user.language_roles.includes(:language).to_a
    @native_lang = roles.find(&:is_native)&.language
    @v1_role = if params[:language_role_id].present?
                 roles.find { |role| role.id == params[:language_role_id].to_i }
               else
                 roles.find(&:is_active)
               end

    render json: { error: "No tienes ese idioma" }, status: :not_found if @v1_role.nil?
  end
end
