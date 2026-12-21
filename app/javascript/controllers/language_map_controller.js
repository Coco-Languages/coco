import { Controller } from "@hotwired/stimulus"

// «Tu mapa del idioma» (searches/_language_map): el selector de nivel muestra esa banda y cambia el
// texto del chip. Sin datos, la rejilla es una sola para las bandas 1-9 y se esconde en la 10.
// Sin JS, el formulario manda ?mapa=N y el servidor pinta la banda.
export default class extends Controller {
  static targets = ["select", "chip", "band", "grid"]

  show() {
    const option = this.selectTarget.selectedOptions[0]
    if (!option) return
    this.bandTargets.forEach((band) => {
      band.hidden = band.dataset.level !== option.value
      // sin datos hay una sola rejilla compartida; la banda 10 no tiene puntos
      if (!band.hidden && this.hasGridTarget) this.gridTarget.hidden = band.dataset.dots !== "true"
    })
    this.chipTarget.textContent = option.dataset.short
  }
}
