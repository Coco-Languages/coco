import { Controller } from "@hotwired/stimulus"

// Respuesta que llegó entera (de_una, acepción reusada): la cabeza se ve ya y el resto entra un
// momento DESPUÉS de que la página se pintó. Con una animación CSS el reloj corría desde que se
// insertaba el HTML, y en el iPhone la primera pintura llegaba tarde y se veía todo de golpe.
// Sin JS no se esconde nada.
export default class extends Controller {
  static targets = ["wait"]

  connect() {
    // de vuelta con Atrás (la copia en caché ya se había mostrado): sin pausa otra vez
    if (this.element.classList.contains("aidict-result--shown")) {
      if (this.hasWaitTarget) this.waitTarget.hidden = true
      return
    }
    if (this.hasWaitTarget) this.waitTarget.hidden = false // "Llega el matiz…" mientras dura la pausa
    this.element.classList.add("aidict-result--layered")
    // dos frames: el primero se pinta con la cabeza sola; desde ahí, 1 s (+ 0,4 s de fundido = 1,4 s;
    // Michael, 2026-11-04: que se sienta la anticipación)
    this.frame = requestAnimationFrame(() => {
      this.frame = requestAnimationFrame(() => {
        this.timer = setTimeout(() => {
          if (this.hasWaitTarget) this.waitTarget.hidden = true
          this.element.classList.add("aidict-result--shown")
        }, 1000)
      })
    })
  }

  disconnect() {
    cancelAnimationFrame(this.frame)
    clearTimeout(this.timer)
  }
}
