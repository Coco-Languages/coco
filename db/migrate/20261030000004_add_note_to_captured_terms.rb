class AddNoteToCapturedTerms < ActiveRecord::Migration[8.1]
  def change
    add_column :captured_terms, :note, :text,
               comment: "Nota libre del usuario sobre esta entrada (una acepción de una palabra). " \
                        "Sale en el dorso de todas sus cartas, nunca en el frente"
  end
end
