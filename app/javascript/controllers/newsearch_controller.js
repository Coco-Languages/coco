import { Controller } from "@hotwired/stimulus"

// La barra "Buscar otra palabra…" de la página del término: al abrirse, el cursor ya está en la palabra.
export default class extends Controller {
  focus() {
    if (this.element.open) this.element.querySelector(".aidict-input--word")?.focus()
  }
}
