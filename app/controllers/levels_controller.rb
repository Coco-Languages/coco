class LevelsController < ApplicationController
  # PATCH /nivel: fluency_level 1-10 del idioma activo. Recalcula los veredictos sin llamar a la IA.
  def update
    level = params[:fluency_level].to_i
    current_language.update!(fluency_level: level) if (1..10).cover?(level)
    redirect_to url_from(params[:back]) || terms_path
  end
end
