require "rails_helper"

RSpec.describe "POST /api/v1/client_errors", type: :request do
  let!(:user) { create(:user) }

  let(:stack) do
    "TypeError: Cannot read properties of undefined (reading 'gloss')\n" \
    "    at renderResult (chrome-extension://abcdef/render.js:120:15)\n" \
    "    at chrome-extension://abcdef/content.js:126:7"
  end

  it "reenvía el error de la extensión con source: extension y el stack traducido" do
    reported = nil
    allow(Rails.error).to receive(:report) { |error, **opts| reported = [ error, opts ] }

    post "/api/v1/client_errors", headers: valid_headers,
         params: { message: "Cannot read properties of undefined (reading 'gloss')", stack: stack,
                   context: "popover", version: "0.3.4" }

    expect(response).to have_http_status(:no_content)
    error, opts = reported
    expect(error).to be_a(ExtensionError)
    expect(error.message).to eq("Cannot read properties of undefined (reading 'gloss')")
    expect(error.backtrace).to eq([ "render.js:120:in `renderResult'", "content.js:126:in `<anónima>'" ])
    expect(opts).to eq(handled: false, source: "extension")
  end

  it "llega a Sentry con el usuario y las etiquetas de la extensión" do
    Sentry.init { |c| c.dsn = "https://abc@o0.ingest.sentry.io/1"; c.transport.transport_class = Sentry::DummyTransport }
    require "sentry/rails/error_subscriber"
    subscriber = Sentry::Rails::ErrorSubscriber.new
    Rails.error.subscribe(subscriber)
    post "/api/v1/client_errors", headers: valid_headers,
         params: { message: "boom", stack: stack, context: "popover", version: "0.3.4" }

    event = Sentry.get_current_client.transport.events.last
    expect(event.exception.values.first.type).to eq("ExtensionError")
    expect(event.user).to eq(id: user.id)
    expect(event.tags).to include(source: "extension", extension_context: "popover", extension_version: "0.3.4")
  ensure
    Rails.error.unsubscribe(subscriber) if subscriber
    Sentry.close
  end

  it "sin sesión también se acepta, y un contexto desconocido queda como unknown" do
    allow(Rails.error).to receive(:report)
    post "/api/v1/client_errors", params: { message: "boom", context: "otra-cosa" }
    expect(response).to have_http_status(:no_content)
    expect(Rails.error).to have_received(:report).with(an_instance_of(ExtensionError), handled: false, source: "extension")
  end
end
