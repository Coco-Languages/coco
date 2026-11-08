import { Controller } from "@hotwired/stimulus"

// El toggle Meta / Nativo / Ambos: la respuesta trae los dos idiomas y aquí solo se elige cuál
// se ve (data-lang-view en el contenedor, lo resuelve el CSS). Se recuerda entre páginas.
export default class extends Controller {
  static targets = ["button"]

  connect() {
    this.apply(this.saved() || "both") // sin elección guardada, Ambos (Michael, 2026-11-08)
  }

  show(event) {
    const view = event.currentTarget.dataset.view
    try { localStorage.setItem("langView", view) } catch (_) {}
    this.apply(view)
  }

  apply(view) {
    this.element.dataset.langView = view
    this.buttonTargets.forEach((b) =>
      b.classList.toggle("aidict-langtoggle-btn--active", b.dataset.view === view))
  }

  saved() {
    try { return localStorage.getItem("langView") } catch (_) { return null }
  }
}
