import { Controller } from "@hotwired/stimulus"

// Ver respuesta: voltea la carta, pone en el dorso lo que escribiste (si escribiste algo) y saca las
// notas debajo. La cara escondida queda `inert`: sin foco (se va el teclado del teléfono) ni lector.
export default class extends Controller {
  static targets = ["card", "front", "back", "answer", "yours", "typed", "grades"]

  show(event) {
    event.preventDefault()
    const typed = this.answerTarget.value.trim()
    if (typed) {
      this.typedTarget.textContent = typed
      this.yoursTarget.hidden = false
    }
    this.frontTarget.inert = true
    this.backTarget.inert = false
    this.cardTarget.classList.add("is-flipped")
    this.gradesTarget.hidden = false
    this.backTarget.focus({ preventScroll: true }) // el lector de pantalla sigue en la respuesta
    // carta larga: si su tope quedó arriba de lo que se ve, la respuesta también. Con el teclado del
    // iPhone abierto lo visible empieza en visualViewport, no en 0
    if (this.cardTarget.getBoundingClientRect().top < (window.visualViewport?.offsetTop ?? 0)) {
      this.cardTarget.scrollIntoView({ block: "start" })
    }
  }
}
