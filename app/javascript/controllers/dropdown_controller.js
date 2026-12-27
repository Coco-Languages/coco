import { Controller } from "@hotwired/stimulus"

// Un <details> que se abre encima de la página (el desglose de Repasar): se cierra al tocar afuera o con Escape.
export default class extends Controller {
  connect() {
    this.close = (event) => {
      if (event.type === "keydown" ? event.key === "Escape" : !this.element.contains(event.target)) this.element.open = false
    }
    document.addEventListener("click", this.close)
    document.addEventListener("keydown", this.close)
  }

  disconnect() {
    document.removeEventListener("click", this.close)
    document.removeEventListener("keydown", this.close)
  }
}
