import { Controller } from "@hotwired/stimulus"

// Respuesta que llegó entera (de_una, acepción reusada): la cabeza se ve ya y el resto entra un
// momento DESPUÉS de que la página se pintó. Con una animación CSS el reloj corría desde que se
// insertaba el HTML, y en el iPhone la primera pintura llegaba tarde y se veía todo de golpe.
// Sin JS no se esconde nada.
export default class extends Controller {
  connect() {
    this.element.classList.remove("aidict-result--shown")
    this.element.classList.add("aidict-result--layered")
    // dos frames: el primero se pinta con la cabeza sola; desde ahí, 1 s (+ 0,4 s de fundido = 1,4 s;
    // Michael, 2026-11-04: que se sienta la anticipación)
    this.frame = requestAnimationFrame(() => {
      this.frame = requestAnimationFrame(() => {
        this.timer = setTimeout(() => this.element.classList.add("aidict-result--shown"), 1000)
      })
    })
  }

  disconnect() {
    cancelAnimationFrame(this.frame)
    clearTimeout(this.timer)
  }
}
