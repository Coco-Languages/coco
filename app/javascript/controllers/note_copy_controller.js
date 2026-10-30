import { Controller } from "@hotwired/stimulus"

// "Añadir al mazo": la nota es una sola para todas las candidatas. Al enviar una, viaja con ella.
export default class extends Controller {
  static targets = ["source"]

  copy(event) {
    event.target.querySelector("input[name=note]").value = this.sourceTarget.value
  }
}
