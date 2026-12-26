# Un «¿No es este sentido?» que se corta a la mitad (un reinicio del servidor mientras contesta la IA) no
# esconde la búsqueda: el turno caduca solo (SenseRejection).
class AddRejectionStartedAtToAiResponses < ActiveRecord::Migration[8.1]
  def change
    add_column :ai_responses, :rejection_started_at, :datetime,
               comment: "Cuándo empezó un «¿No es este sentido?» que espera a la IA, para que un segundo toque no haga otro. Caduca (SenseRejection::CLAIM); la búsqueda sigue contando hasta que termina (rejected_at). nil = ninguno en curso"
  end
end
