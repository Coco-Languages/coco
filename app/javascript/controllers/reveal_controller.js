import { Controller } from "@hotwired/stimulus"

// Ver respuesta: muestra el dorso y, al lado, lo que escribiste (si escribiste algo).
export default class extends Controller {
  static targets = ["question", "answer", "answerSide", "yours"]

  show(event) {
    event.preventDefault()
    const typed = this.answerTarget.value.trim()
    if (typed) {
      this.yoursTarget.textContent = typed
      this.yoursTarget.hidden = false
    }
    this.questionTarget.hidden = true
    this.answerSideTarget.hidden = false
  }
}
