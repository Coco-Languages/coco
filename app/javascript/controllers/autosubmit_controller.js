import { Controller } from "@hotwired/stimulus"

// Manda el formulario en cuanto cambia el select (el selector de nivel).
export default class extends Controller {
  submit() {
    this.element.requestSubmit()
  }
}
