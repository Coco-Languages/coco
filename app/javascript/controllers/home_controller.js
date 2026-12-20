import { Controller } from "@hotwired/stimulus"

// La puerta "Entender" del inicio: lleva a la búsqueda y le pone el cursor (sin JS, el ancla sube igual).
export default class extends Controller {
  focusSearch(event) {
    const input = document.getElementById("word")
    if (!input) return
    event.preventDefault()
    input.scrollIntoView({ behavior: "smooth", block: "center" })
    input.focus({ preventScroll: true })
  }
}
