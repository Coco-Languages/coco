import { Controller } from "@hotwired/stimulus"

// El toggle Meta / Bilingüe: la respuesta trae los dos idiomas y aquí solo se elige cuál
// se ve (data-lang-view en el contenedor, lo resuelve el CSS). Se recuerda entre páginas, aparte
// para la definición (key langView) y para "¿cómo digo?" (langViewOptions): cada una tiene su
// propio idioma por defecto (default, lo decide terms/show).
export default class extends Controller {
  static targets = ["button"]
  static values = { default: { type: String, default: "both" }, key: { type: String, default: "langView" } }

  connect() {
    // sin elección guardada, la de la vista (Michael, 2026-11-08 y 09). Una elección que ya no tiene
    // botón ("native", quitado el 2026-12-17) vuelve al defecto.
    // Un defecto sin botón tampoco vale: queda el meta, nunca solo el idioma nativo (Michael, 2026-12-27).
    const valid = (view) => this.buttonTargets.some((b) => b.dataset.view === view)
    const saved = this.saved()
    this.apply(valid(saved) ? saved : valid(this.defaultValue) ? this.defaultValue : "target")
  }

  show(event) {
    const view = event.currentTarget.dataset.view
    try { localStorage.setItem(this.keyValue, view) } catch (_) {}
    this.apply(view)
  }

  apply(view) {
    this.element.dataset.langView = view
    this.buttonTargets.forEach((b) =>
      b.classList.toggle("aidict-langtoggle-btn--active", b.dataset.view === view))
  }

  saved() {
    try { return localStorage.getItem(this.keyValue) } catch (_) { return null }
  }
}
