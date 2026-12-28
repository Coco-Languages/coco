import { Controller } from "@hotwired/stimulus"

// Cambiar el idioma de la interfaz no debe borrar lo que estabas escribiendo: lo de un formulario
// marcado con data-locale-carry (hoy, "Compartir una definición con un amigo") viaja en el link del
// pie, con los mismos nombres que su página ya lee de la URL (shared_definitions#new).
export default class extends Controller {
  carry(event) {
    const form = document.querySelector("form[data-locale-carry]")
    if (!form) return

    const url = new URL(event.currentTarget.href)
    for (const [name, value] of new FormData(form)) {
      if (name === "authenticity_token" || typeof value !== "string") continue
      // un campo vaciado también cuenta: si no, volvería lo que traía la URL (p. ej. la oración que borraste)
      if (value.trim()) {
        url.searchParams.set(name, value)
      } else {
        url.searchParams.delete(name)
      }
    }
    event.currentTarget.href = url.toString()
  }
}
