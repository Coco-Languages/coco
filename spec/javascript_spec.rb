require "open3"

# Las pruebas de JS (spec/javascript/*.test.mjs) corren con el `node --test` de siempre, sin
# dependencias: stubs para Stimulus y Turbo, y un fetch falso. Desde rspec (sin Rails ni base) para que CI las corra.
RSpec.describe "Controladores de JS" do
  it "pasan con node --test" do
    skip "sin node en este equipo" unless system("node --version", out: File::NULL, err: File::NULL)

    files = Dir[File.expand_path("javascript/*.test.mjs", __dir__)]
    out, status = Open3.capture2e("node", "--test", *files)
    expect(status).to be_success, out
  end
end
