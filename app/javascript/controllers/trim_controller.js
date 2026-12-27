import { Controller } from "@hotwired/stimulus"

// Quita los espacios de sobra antes de que el navegador valide: con puros espacios, el `required` del campo
// avisa como si estuviera vacío («¿Algo raro?»; la extensión hace lo mismo en render.js). Va en el click del
// botón porque el evento submit llega después de validar.
export default class extends Controller {
  static targets = ["field"]

  trim() {
    this.fieldTarget.value = this.fieldTarget.value.trim()
  }
}
