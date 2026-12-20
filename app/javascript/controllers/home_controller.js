import { Controller } from "@hotwired/stimulus"

// El inicio: la búsqueda empieza en un solo campo y se abre (pestañas, contexto, botón) en cuanto
// escribes algo (idea de Paco; Michael, revisión de coco#89). Con la palabra ya puesta (?word=, el
// Atajo de iOS) llega abierta. Sin JS se ve todo abierto. La puerta "Entender" pone el cursor ahí.
export default class extends Controller {
  static targets = ["search"]

  connect() {
    if (!this.hasSearchTarget) return
    const word = this.searchTarget.querySelector("#word")
    const open = this.searchTarget.dataset.homeExpandedValue === "true" || (word && word.value.trim() !== "")
    this.searchTarget.classList.toggle("home-search--compact", !open)
  }

  expand() {
    if (this.hasSearchTarget) this.searchTarget.classList.remove("home-search--compact")
  }

  // el enlace a Leer dentro de la puerta: que navegue y no ponga el cursor en la búsqueda
  stop(event) {
    event.stopPropagation()
  }

  focusSearch(event) {
    const input = document.getElementById("word")
    if (!input) return
    event.preventDefault()
    input.scrollIntoView({ behavior: "smooth", block: "center" })
    input.focus({ preventScroll: true })
  }
}
