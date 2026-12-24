import { Controller } from "@hotwired/stimulus"

// Una fila de tarjetas que se desliza («Sigue explorando», contents/_card). Con el dedo o el trackpad se
// desliza sola (scroll-snap en el CSS); las flechas, solo en escritorio y si no cabe todo, avanzan una
// página y se apagan en las orillas.
export default class extends Controller {
  static targets = ["row", "arrows", "prev", "next"]

  connect() {
    this.update()
    this.observer = new ResizeObserver(() => this.update())
    this.observer.observe(this.rowTarget)
  }

  disconnect() {
    this.observer?.disconnect()
  }

  previous() { this.page(-1) }
  next() { this.page(1) }

  page(direction) {
    const row = this.rowTarget
    const reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches
    row.scrollBy({ left: direction * row.clientWidth * 0.9, behavior: reduce ? "auto" : "smooth" })
  }

  update() {
    const row = this.rowTarget
    const max = row.scrollWidth - row.clientWidth
    this.arrowsTarget.hidden = max <= 1
    this.prevTarget.disabled = row.scrollLeft <= 1
    this.nextTarget.disabled = row.scrollLeft >= max - 1
  }
}
