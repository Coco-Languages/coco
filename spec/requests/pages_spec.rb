require "rails_helper"

RSpec.describe "Pages", type: :request do
  it "shows the privacy policy without logging in, in every UI language" do
    %w[es en fr].each do |locale|
      get privacy_path(locale:)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(I18n.t("pages.privacy.title", locale:))
    end
  end
end
