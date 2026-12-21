import { Controller } from "@hotwired/stimulus"

// «Tu mapa del idioma» (searches/_language_map): el selector de nivel muestra esa banda y cambia el
// texto del chip. Sin JS, el formulario manda ?mapa=N y el servidor pinta la banda.
export default class extends Controller {
  static targets = ["select", "chip", "band"]

  show() {
    const option = this.selectTarget.selectedOptions[0]
    if (!option) return
    this.bandTargets.forEach((band) => { band.hidden = band.dataset.level !== option.value })
    this.chipTarget.textContent = option.dataset.short
  }
}
