import { Controller } from "@hotwired/stimulus"

// El formulario de búsqueda: cambia los placeholders con la pestaña, y con ?go=1 (el Atajo de
// iOS) busca solo al cargar.
export default class extends Controller {
  static targets = ["tab", "word", "context"]
  static values = { go: Boolean }

  connect() {
    if (this.goValue) this.element.requestSubmit()
  }

  pick(event) {
    const radio = event.currentTarget
    this.tabTargets.forEach((tab) => tab.classList.toggle("aidict-tab--active", tab.contains(radio)))
    this.wordTarget.placeholder = radio.dataset.word
    this.contextTarget.placeholder = radio.dataset.context
  }
}
