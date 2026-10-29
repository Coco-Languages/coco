# Páginas públicas (sin login). La política de privacidad la pide la Chrome Web Store.
class PagesController < ApplicationController
  skip_before_action :require_login

  def privacy
  end
end
