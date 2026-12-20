require "rails_helper"

# La base de una vista previa tiene que ser suya: vacía o con su marca. Si no, no arranca.
RSpec.describe PreviewDatabase do
  def with_env(vars)
    old = vars.keys.to_h { |k| [ k, ENV[k] ] }
    vars.each { |k, v| ENV[k] = v }
    yield
  ensure
    old.each { |k, v| ENV[k] = v }
  end

  let(:metadata) { ActiveRecord::Base.connection_pool.internal_metadata }

  before { allow(PreviewDatabase).to receive(:puts) }
  after { ActiveRecord::Base.connection.execute("DELETE FROM ar_internal_metadata WHERE key = 'railway_environment'") }

  it "corta una vista previa sobre una base con tablas y sin su marca (producción, por ejemplo)" do
    metadata[PreviewDatabase::KEY] = "production"
    with_env("RAILWAY_ENVIRONMENT_NAME" => "coco-pr-89") do
      expect { PreviewDatabase.check! }.to raise_error(PreviewDatabase::NotThisPreviews)
    end
  end

  it "corta también si la base tiene tablas pero ninguna marca" do
    with_env("RAILWAY_ENVIRONMENT_NAME" => "coco-pr-89") do
      expect { PreviewDatabase.check! }.to raise_error(PreviewDatabase::NotThisPreviews)
    end
  end

  it "sigue si la base ya es de esta vista previa, y la marca después de db:prepare" do
    with_env("RAILWAY_ENVIRONMENT_NAME" => "coco-pr-89") do
      PreviewDatabase.mark!
      expect(metadata[PreviewDatabase::KEY]).to eq("coco-pr-89")
      expect { PreviewDatabase.check! }.not_to raise_error
    end
  end

  it "sigue si la base está vacía" do
    allow(ActiveRecord::Base.connection).to receive(:tables).and_return([])
    with_env("RAILWAY_ENVIRONMENT_NAME" => "coco-pr-89") do
      expect { PreviewDatabase.check! }.not_to raise_error
    end
  end

  it "en producción solo deja constancia: nunca corta el arranque" do
    with_env("RAILWAY_ENVIRONMENT_NAME" => "production") do
      expect { PreviewDatabase.check! }.not_to raise_error
      PreviewDatabase.mark!
      expect(metadata[PreviewDatabase::KEY]).to eq("production")
    end
  end
end
