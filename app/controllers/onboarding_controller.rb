# La bienvenida v4 de Paco (Onboarding): la portada sin cuenta, la historia que configura tu idioma,
# el que aprendes, tu nivel, tu meta diaria y el idioma de la app, y al final tu primera carta.
#
# Una sola página (onboarding_controller.js muestra un paso a la vez). Elegir tu idioma recarga la
# página en ese idioma (?locale=, que UiLocale guarda en una cookie): "Te contamos todo en tu idioma".
# Lo demás se manda junto al final (POST /bienvenida).
class OnboardingController < ApplicationController
  skip_before_action :require_login, only: :welcome
  skip_before_action :require_onboarding

  # GET /hola: la portada (Crear cuenta / Ya tengo cuenta)
  def welcome
    return redirect_to root_path if current_user

    @learn = I18n.locale.to_s == "en" ? "es" : "en"
  end

  # GET /bienvenida(?native=es&learn=en)
  def show
    return redirect_to root_path if current_language

    @native = Onboarding::NATIVES.include?(params[:native]) ? params[:native] : nil
    # el que aprendes: el de la definición compartida de donde llegaste (?learn=, RegistrationsController);
    # si no, preelegido si tu idioma lo deja claro (español → inglés); si no, lo eliges tú
    learn = params[:learn] if Onboarding::LEARNS.include?(params[:learn]) && params[:learn] != @native
    @learn_selected = learn || Onboarding.default_learn(@native)
    @learn = @learn_selected || "en"
  end

  # POST /bienvenida: native, learn, level, daily_new_words_goal, app_in_target
  def create
    return redirect_to root_path if current_language

    native = params[:native].to_s
    learn = params[:learn].to_s
    unless Onboarding::NATIVES.include?(native) && Onboarding::LEARNS.include?(learn) && native != learn
      return redirect_to onboarding_path(native: native.presence), alert: t(".check")
    end

    level = params[:level].to_i.clamp(1, 10)
    goal = params[:daily_new_words_goal].to_i.clamp(Onboarding::GOAL_RANGE.min, Onboarding::GOAL_RANGE.max)
    User.transaction do
      current_user.update!(daily_new_words_goal: goal)
      current_user.user_languages.create!(language: Language.for_code!(native), native: true)
      current_user.user_languages.create!(language: Language.for_code!(learn), active: true, fluency_level: level)
    end
    cookies.permanent[:locale] = params[:app_in_target] == "1" ? learn : native
    redirect_to onboarding_first_card_path
  end

  # GET /bienvenida/primera-carta
  def first_card
    return redirect_to onboarding_path unless current_language

    @word = Onboarding::WORDS[current_language.language.code]
    return redirect_to root_path unless @word

    @native = current_user.native_language&.code
    @after = after_onboarding_path
  end

  # POST /bienvenida/primera-carta: "Añadir mi primera carta"
  def create_first_card
    return redirect_to onboarding_path unless current_language

    Onboarding.create_first_card!(current_language, current_user.native_language&.code) if Onboarding::WORDS.key?(current_language.language.code)
    redirect_to after_onboarding_path, notice: t(".added"), flash: { study_link: true }
  end

  private

  # La página que pidió antes de crear la cuenta (RegistrationsController), o el inicio
  def after_onboarding_path
    path = session[:after_onboarding].to_s
    path.start_with?("/") && !path.start_with?("//") ? path : root_path
  end
end
